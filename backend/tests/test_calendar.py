import json
import os
import subprocess
import sys
from collections.abc import AsyncGenerator
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

import httpx
import pytest
from cryptography.fernet import Fernet
from httpx import ASGITransport, AsyncClient

from app.core.config import Settings
from app.core.security import encrypt_secret
from app.main import create_app
from app.models.integration import IntegrationConnection
from app.services.context_builder import build_chat_messages
from app.services.tools import dispatch_tool_call

BACKEND_DIR = Path(__file__).resolve().parents[1]
ALEMBIC_INI = BACKEND_DIR / "alembic.ini"


def _run_alembic_upgrade(db_path: Path) -> None:
    env = os.environ.copy()
    env["DATABASE_URL"] = f"sqlite+aiosqlite:///{db_path.as_posix()}"
    res = subprocess.run(
        [sys.executable, "-m", "alembic", "-c", str(ALEMBIC_INI), "upgrade", "head"],
        cwd=str(BACKEND_DIR),
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )
    assert res.returncode == 0, f"alembic upgrade failed:\n{res.stdout}\n{res.stderr}"


async def _make_app_client(
    db_path: Path,
    *,
    google_client_id: str = "google-test-client-id",
    google_client_secret: str = "google-test-client-secret",
) -> AsyncGenerator[tuple[AsyncClient, Any, Settings], None]:
    _run_alembic_upgrade(db_path)
    cfg = Settings(
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="calendar-test-jwt-secret-minimum-32-chars",
        jarvis_encryption_key=Fernet.generate_key().decode("utf-8"),
        google_oauth_client_id=google_client_id,
        google_oauth_client_secret=google_client_secret,
    )
    application = create_app(settings=cfg)
    try:
        async with AsyncClient(
            transport=ASGITransport(app=application),
            base_url="http://testserver",
        ) as client:
            yield client, application, cfg
    finally:
        db_engine = getattr(application.state, "db_engine", None)
        if db_engine is not None:
            await db_engine.dispose()


async def _setup_owner(client: AsyncClient) -> tuple[dict[str, str], str]:
    resp = await client.post(
        "/api/v1/auth/setup",
        json={
            "email": "owner@example.com",
            "username": "owner",
            "password": "OwnerPassword123!",
        },
    )
    assert resp.status_code == 201
    data = resp.json()
    return {"Authorization": f"Bearer {data['access_token']}"}, data["user"]["id"]


def _patch_httpx(monkeypatch: pytest.MonkeyPatch, handler: Any) -> None:
    transport = httpx.MockTransport(handler)
    orig_client = httpx.AsyncClient

    def _patched(*args: Any, **kwargs: Any) -> httpx.AsyncClient:
        kwargs.setdefault("transport", transport)
        return orig_client(*args, **kwargs)

    monkeypatch.setattr("app.services.calendar.httpx.AsyncClient", _patched)
    monkeypatch.setattr("app.services.integration.httpx.AsyncClient", _patched)


SAMPLE_ICS = """BEGIN:VCALENDAR\r
VERSION:2.0\r
PRODID:-//JARVIS Test//EN\r
BEGIN:VEVENT\r
UID:evt-1@example.com\r
DTSTART:20261223T010000Z\r
DTEND:20261223T020000Z\r
SUMMARY:Morning Standup\r
DESCRIPTION:Daily sync with\r
  engineering team\\, bring notes\r
LOCATION:Zoom Room A\r
END:VEVENT\r
BEGIN:VEVENT\r
UID:evt-2@example.com\r
DTSTART:20261223T013000Z\r
DTEND:20261223T023000Z\r
SUMMARY:Design Review\r
END:VEVENT\r
BEGIN:VEVENT\r
UID:evt-cancelled@example.com\r
DTSTART:20261223T030000Z\r
DTEND:20261223T040000Z\r
SUMMARY:Cancelled Sync\r
STATUS:CANCELLED\r
END:VEVENT\r
END:VCALENDAR\r
"""


@pytest.mark.asyncio
async def test_calendar_events_disconnected_returns_empty_gracefully(tmp_path: Path) -> None:
    db_path = tmp_path / "cal_disc.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        assert (await client.get("/api/v1/calendar/events")).status_code == 401
        headers, _uid = await _setup_owner(client)

        res = await client.get("/api/v1/calendar/events", headers=headers)
        assert res.status_code == 200, res.text
        data = res.json()
        assert data["connected"] is False
        assert data["items"] == []
        assert data["total"] == 0


@pytest.mark.asyncio
async def test_calendar_events_via_ics_url_parses_events_and_skips_cancelled(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "cal_ics.db"
    ics_url = "https://calendar.example.com/private-cal-token-123/basic.ics"

    def _handler(request: httpx.Request) -> httpx.Response:
        if str(request.url) == ics_url:
            return httpx.Response(200, text=SAMPLE_ICS)
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)
        c_res = await client.post(
            "/api/v1/integrations/google_calendar/connect",
            headers=headers,
            json={"auth_type": "ics_url", "credential": ics_url, "account_label": "Personal"},
        )
        assert c_res.status_code == 200, c_res.text

        res = await client.get(
            "/api/v1/calendar/events",
            headers=headers,
            params={
                "time_min": "2026-12-23T00:00:00Z",
                "time_max": "2026-12-23T23:59:59Z",
            },
        )
        assert res.status_code == 200, res.text
        data = res.json()
        assert data["connected"] is True
        assert data["auth_type"] == "ics_url"
        assert data["total"] == 2
        summaries = [item["summary"] for item in data["items"]]
        assert summaries == ["Morning Standup", "Design Review"]
        assert "engineering team, bring notes" in (data["items"][0]["description"] or "")
        assert data["items"][0]["location"] == "Zoom Room A"
        assert ics_url not in res.text


@pytest.mark.asyncio
async def test_calendar_events_via_oauth2_fetches_google_api_and_auto_refreshes(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "cal_oauth.db"
    refreshed_token = "fresh-cal-access-token-4455"

    def _handler(request: httpx.Request) -> httpx.Response:
        if "oauth2.googleapis.com/token" in str(request.url):
            return httpx.Response(
                200,
                json={"access_token": refreshed_token, "expires_in": 3600, "token_type": "Bearer"},
            )
        if "googleapis.com/calendar/v3/calendars/primary/events" in str(request.url):
            assert request.headers.get("Authorization") == f"Bearer {refreshed_token}"
            return httpx.Response(
                200,
                json={
                    "items": [
                        {
                            "id": "g-evt-1",
                            "summary": "Client Demo",
                            "description": "Show JARVIS v0.3",
                            "location": "Google Meet",
                            "htmlLink": "https://calendar.google.com/event?eid=1",
                            "start": {"dateTime": "2026-12-23T09:00:00+08:00"},
                            "end": {"dateTime": "2026-12-23T10:00:00+08:00"},
                        }
                    ]
                },
            )
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        async with app.state.db_session_factory() as db:
            db.add(
                IntegrationConnection(
                    user_id=uid,
                    provider="google_calendar",
                    auth_type="oauth2",
                    status="connected",
                    account_label="owner@example.com",
                    scopes_json=["https://www.googleapis.com/auth/calendar"],
                    encrypted_credentials=encrypt_secret(
                        json.dumps(
                            {"access_token": "expired-old", "refresh_token": "valid-refresh-1"}
                        ),
                        cfg.jarvis_encryption_key,
                    ),
                    expires_at=datetime.now(UTC) - timedelta(minutes=5),
                )
            )
            await db.commit()

        res = await client.get(
            "/api/v1/calendar/events",
            headers=headers,
            params={
                "time_min": "2026-12-23T00:00:00Z",
                "time_max": "2026-12-24T00:00:00Z",
            },
        )
        assert res.status_code == 200, res.text
        data = res.json()
        assert data["connected"] is True
        assert data["auth_type"] == "oauth2"
        assert data["total"] == 1
        assert data["items"][0]["id"] == "g-evt-1"
        assert data["items"][0]["summary"] == "Client Demo"
        assert data["items"][0]["source"] == "google_calendar"
        assert refreshed_token not in res.text


@pytest.mark.asyncio
async def test_calendar_conflicts_detects_existing_and_proposed_overlaps(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "cal_conflicts.db"
    ics_url = "https://calendar.example.com/conflicts/basic.ics"

    def _handler(request: httpx.Request) -> httpx.Response:
        if str(request.url) == ics_url:
            return httpx.Response(200, text=SAMPLE_ICS)
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)
        await client.post(
            "/api/v1/integrations/google_calendar/connect",
            headers=headers,
            json={"auth_type": "ics_url", "credential": ics_url},
        )

        # Pairwise conflict between Morning Standup (01:00-02:00) and Design Review (01:30-02:30)
        res = await client.get(
            "/api/v1/calendar/conflicts",
            headers=headers,
            params={
                "time_min": "2026-12-23T00:00:00Z",
                "time_max": "2026-12-23T23:59:59Z",
            },
        )
        assert res.status_code == 200, res.text
        data = res.json()
        assert data["has_conflicts"] is True
        assert len(data["conflicts"]) == 1
        assert data["conflicts"][0]["overlap_minutes"] == 30

        # Proposed slot check: 02:15-03:00 overlaps only Design Review by 15 minutes
        res_prop = await client.get(
            "/api/v1/calendar/conflicts",
            headers=headers,
            params={
                "time_min": "2026-12-23T00:00:00Z",
                "time_max": "2026-12-23T23:59:59Z",
                "proposed_start": "2026-12-23T02:15:00Z",
                "proposed_end": "2026-12-23T03:00:00Z",
            },
        )
        assert res_prop.status_code == 200, res_prop.text
        pdata = res_prop.json()
        assert pdata["has_conflicts"] is True
        assert len(pdata["conflicts"]) == 1
        assert pdata["conflicts"][0]["overlap_minutes"] == 15

        # Clear slot 04:00-05:00 -> no conflicts
        res_clear = await client.get(
            "/api/v1/calendar/conflicts",
            headers=headers,
            params={
                "time_min": "2026-12-23T00:00:00Z",
                "time_max": "2026-12-23T23:59:59Z",
                "proposed_start": "2026-12-23T04:00:00Z",
                "proposed_end": "2026-12-23T05:00:00Z",
            },
        )
        assert res_clear.status_code == 200
        assert res_clear.json()["has_conflicts"] is False


@pytest.mark.asyncio
async def test_calendar_write_tool_proposes_pending_and_executes_only_on_approve(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "cal_write.db"
    api_calls: list[dict[str, Any]] = []

    def _handler(request: httpx.Request) -> httpx.Response:
        if request.method == "POST" and "/calendar/v3/calendars/primary/events" in str(request.url):
            body = json.loads(request.content.decode("utf-8"))
            api_calls.append(body)
            return httpx.Response(
                200,
                json={
                    "id": "created-evt-99",
                    "summary": body["summary"],
                    "start": body["start"],
                    "end": body["end"],
                    "htmlLink": "https://calendar.google.com/event?eid=99",
                },
            )
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        async with app.state.db_session_factory() as db:
            db.add(
                IntegrationConnection(
                    user_id=uid,
                    provider="google_calendar",
                    auth_type="oauth2",
                    status="connected",
                    scopes_json=["https://www.googleapis.com/auth/calendar"],
                    encrypted_credentials=encrypt_secret(
                        json.dumps({"access_token": "valid-access-1", "refresh_token": "r-1"}),
                        cfg.jarvis_encryption_key,
                    ),
                    expires_at=datetime.now(UTC) + timedelta(hours=1),
                )
            )
            await db.commit()

            tool_res = await dispatch_tool_call(
                db,
                uid,
                tool_name="create_calendar_event",
                arguments={
                    "summary": "1-on-1 Mentoring",
                    "start": "2026-12-24T10:00:00+08:00",
                    "end": "2026-12-24T11:00:00+08:00",
                    "location": "Cafe",
                },
                settings=cfg,
            )
            assert tool_res.state == "completed"
            assert tool_res.proposal is not None
            assert tool_res.proposal.status == "pending"
            assert tool_res.output["executed"] is False
            assert tool_res.output["requires_user_approval"] is True
            # ZERO calls to Google API before approval!
            assert len(api_calls) == 0
            proposal_id = tool_res.proposal.id

        # Now user approves via REST endpoint -> executes Google Calendar API
        app_res = await client.post(
            f"/api/v1/actions/{proposal_id}/approve",
            headers=headers,
        )
        assert app_res.status_code == 200, app_res.text
        approved = app_res.json()
        assert approved["status"] == "executed"
        assert approved["can_undo"] is False
        assert approved["result"]["event_id"] == "created-evt-99"
        assert len(api_calls) == 1
        assert api_calls[0]["summary"] == "1-on-1 Mentoring"


@pytest.mark.asyncio
async def test_calendar_write_approve_rejects_read_only_ics_connection(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "cal_ro.db"
    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        await client.post(
            "/api/v1/integrations/google_calendar/connect",
            headers=headers,
            json={
                "auth_type": "ics_url",
                "credential": "https://calendar.example.com/ro/basic.ics",
            },
        )
        async with app.state.db_session_factory() as db:
            tool_res = await dispatch_tool_call(
                db,
                uid,
                tool_name="create_calendar_event",
                arguments={
                    "summary": "Blocked Write",
                    "start": "2026-12-24T10:00:00Z",
                    "end": "2026-12-24T11:00:00Z",
                },
                settings=cfg,
            )
            assert tool_res.proposal is not None
            proposal_id = tool_res.proposal.id

        app_res = await client.post(f"/api/v1/actions/{proposal_id}/approve", headers=headers)
        assert app_res.status_code == 400, app_res.text
        assert app_res.json()["error"]["code"] == "CALENDAR_READ_ONLY"


@pytest.mark.asyncio
async def test_calendar_update_and_delete_approve_execute_google_api(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "cal_upd_del.db"
    calls: list[tuple[str, str]] = []

    def _handler(request: httpx.Request) -> httpx.Response:
        calls.append((request.method, str(request.url)))
        if request.method == "PATCH" and "/events/evt-42" in str(request.url):
            body = json.loads(request.content.decode("utf-8"))
            return httpx.Response(
                200,
                json={
                    "id": "evt-42",
                    "summary": body.get("summary", "Updated"),
                    "start": {"dateTime": "2026-12-24T14:00:00Z"},
                    "end": {"dateTime": "2026-12-24T15:00:00Z"},
                },
            )
        if request.method == "DELETE" and "/events/evt-42" in str(request.url):
            return httpx.Response(204)
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        async with app.state.db_session_factory() as db:
            db.add(
                IntegrationConnection(
                    user_id=uid,
                    provider="google_calendar",
                    auth_type="oauth2",
                    status="connected",
                    scopes_json=["https://www.googleapis.com/auth/calendar"],
                    encrypted_credentials=encrypt_secret(
                        json.dumps({"access_token": "valid-access-2", "refresh_token": "r-2"}),
                        cfg.jarvis_encryption_key,
                    ),
                    expires_at=datetime.now(UTC) + timedelta(hours=1),
                )
            )
            await db.commit()

            upd = await dispatch_tool_call(
                db,
                uid,
                tool_name="update_calendar_event",
                arguments={"event_id": "evt-42", "summary": "Renamed Sync"},
                settings=cfg,
            )
            dl = await dispatch_tool_call(
                db,
                uid,
                tool_name="delete_calendar_event",
                arguments={"event_id": "evt-42"},
                settings=cfg,
            )
            assert upd.proposal and upd.proposal.status == "pending"
            assert dl.proposal and dl.proposal.status == "pending"
            upd_id, dl_id = upd.proposal.id, dl.proposal.id

        r1 = await client.post(f"/api/v1/actions/{upd_id}/approve", headers=headers)
        assert r1.status_code == 200, r1.text
        assert r1.json()["result"]["event_id"] == "evt-42"

        r2 = await client.post(f"/api/v1/actions/{dl_id}/approve", headers=headers)
        assert r2.status_code == 200, r2.text
        assert r2.json()["result"]["deleted"] is True
        assert any(m == "PATCH" for m, _ in calls)
        assert any(m == "DELETE" for m, _ in calls)


@pytest.mark.asyncio
async def test_calendar_read_tools_list_and_check_conflicts_via_dispatcher(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "cal_tools.db"
    ics_url = "https://calendar.example.com/tools/basic.ics"

    def _handler(request: httpx.Request) -> httpx.Response:
        if str(request.url) == ics_url:
            return httpx.Response(200, text=SAMPLE_ICS)
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        await client.post(
            "/api/v1/integrations/google_calendar/connect",
            headers=headers,
            json={"auth_type": "ics_url", "credential": ics_url},
        )
        async with app.state.db_session_factory() as db:
            r_list = await dispatch_tool_call(
                db,
                uid,
                tool_name="list_calendar_events",
                arguments={
                    "time_min": "2026-12-23T00:00:00Z",
                    "time_max": "2026-12-23T23:59:59Z",
                },
                settings=cfg,
            )
            assert r_list.state == "completed"
            assert r_list.proposal is None
            assert r_list.output["total"] == 2

            r_conf = await dispatch_tool_call(
                db,
                uid,
                tool_name="check_calendar_conflicts",
                arguments={
                    "time_min": "2026-12-23T00:00:00Z",
                    "time_max": "2026-12-23T23:59:59Z",
                },
                settings=cfg,
            )
            assert r_conf.state == "completed"
            assert r_conf.proposal is None
            assert r_conf.output["has_conflicts"] is True


@pytest.mark.asyncio
async def test_daily_briefing_and_context_builder_merge_calendar_events_and_conflict_insight(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "cal_briefing.db"
    ics_url = "https://calendar.example.com/today/basic.ics"
    now = datetime.now(UTC)
    safe_tz = "Pacific/Honolulu" if now.hour >= 22 else "UTC"
    ev1_start = (now + timedelta(minutes=5)).strftime("%Y%m%dT%H%M%SZ")
    ev1_end = (now + timedelta(minutes=35)).strftime("%Y%m%dT%H%M%SZ")
    ev2_start = (now + timedelta(minutes=15)).strftime("%Y%m%dT%H%M%SZ")
    ev2_end = (now + timedelta(minutes=45)).strftime("%Y%m%dT%H%M%SZ")
    today_ics = (
        "BEGIN:VCALENDAR\r\nVERSION:2.0\r\n"
        f"BEGIN:VEVENT\r\nUID:t1\r\nDTSTART:{ev1_start}\r\nDTEND:{ev1_end}\r\n"
        "SUMMARY:Board Prep\r\nEND:VEVENT\r\n"
        f"BEGIN:VEVENT\r\nUID:t2\r\nDTSTART:{ev2_start}\r\nDTEND:{ev2_end}\r\n"
        "SUMMARY:Investor Call\r\nEND:VEVENT\r\n"
        "END:VCALENDAR\r\n"
    )

    def _handler(request: httpx.Request) -> httpx.Response:
        if str(request.url) == ics_url:
            return httpx.Response(200, text=today_ics)
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        pref_res = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"timezone": safe_tz},
        )
        assert pref_res.status_code == 200, pref_res.text
        await client.post(
            "/api/v1/integrations/google_calendar/connect",
            headers=headers,
            json={"auth_type": "ics_url", "credential": ics_url},
        )

        # Daily Briefing merges calendar highlight and conflict insight
        b_res = await client.get("/api/v1/briefings/today", headers=headers)
        assert b_res.status_code == 200, b_res.text
        b_data = b_res.json()
        highlights_joined = " ".join(b_data["highlights"])
        assert "Board Prep" in highlights_joined or "Board Prep" in b_data["summary_text"]
        assert any(i["code"] == "calendar_conflicts" for i in b_data["insights"])

        # Context Assembly includes upcoming calendar events in system prompt
        conv_res = await client.post(
            "/api/v1/conversations", headers=headers, json={"title": "Calendar Check"}
        )
        conv_id = conv_res.json()["id"]
        async with app.state.db_session_factory() as db:
            msgs = await build_chat_messages(
                db, uid, conv_id, user_message="What is on my schedule?", settings=cfg
            )
            system_text = msgs[0]["content"]
            assert "Board Prep" in system_text
            assert "Investor Call" in system_text


@pytest.mark.asyncio
async def test_calendar_error_sanitizes_ics_url_and_token_and_briefing_survives_outage(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "cal_outage.db"
    secret_ics = "https://calendar.example.com/super-secret-path-9876/basic.ics"

    def _fail_handler(request: httpx.Request) -> httpx.Response:
        raise httpx.ConnectError(f"Failed fetching {secret_ics}", request=request)

    _patch_httpx(monkeypatch, _fail_handler)

    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)
        await client.post(
            "/api/v1/integrations/google_calendar/connect",
            headers=headers,
            json={"auth_type": "ics_url", "credential": secret_ics},
        )

        # Calendar endpoint handles upstream outage gracefully (503 or 200 warning) without leak
        c_res = await client.get("/api/v1/calendar/events", headers=headers)
        assert c_res.status_code in (200, 503)
        assert secret_ics not in c_res.text

        # Daily briefing STILL returns 200 even when calendar upstream is down!
        b_res = await client.get("/api/v1/briefings/today", headers=headers)
        assert b_res.status_code == 200, b_res.text
        assert secret_ics not in b_res.text


@pytest.mark.asyncio
async def test_approve_calendar_write_rolls_back_to_pending_when_token_refreshes_then_api_fails(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "cal_tx_rollback.db"

    def _handler(request: httpx.Request) -> httpx.Response:
        if "oauth2.googleapis.com/token" in str(request.url):
            return httpx.Response(
                200,
                json={
                    "access_token": "refreshed-tok-tx",
                    "expires_in": 3600,
                    "token_type": "Bearer",
                },
            )
        if request.method == "POST" and "/calendar/v3/calendars/primary/events" in str(request.url):
            return httpx.Response(503, text="upstream overloaded")
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        async with app.state.db_session_factory() as db:
            db.add(
                IntegrationConnection(
                    user_id=uid,
                    provider="google_calendar",
                    auth_type="oauth2",
                    status="connected",
                    scopes_json=["https://www.googleapis.com/auth/calendar"],
                    encrypted_credentials=encrypt_secret(
                        json.dumps({"access_token": "expired-tx", "refresh_token": "r-tx"}),
                        cfg.jarvis_encryption_key,
                    ),
                    expires_at=datetime.now(UTC) - timedelta(minutes=2),
                )
            )
            await db.commit()

            tool_res = await dispatch_tool_call(
                db,
                uid,
                tool_name="create_calendar_event",
                arguments={
                    "summary": "Rollback Check",
                    "start": "2026-12-24T10:00:00Z",
                    "end": "2026-12-24T11:00:00Z",
                },
                settings=cfg,
            )
            assert tool_res.proposal is not None
            proposal_id = tool_res.proposal.id

        app_res = await client.post(f"/api/v1/actions/{proposal_id}/approve", headers=headers)
        assert app_res.status_code == 503, app_res.text

        # Proposal MUST remain pending (not stuck in executed!)
        acts = await client.get("/api/v1/actions?status=pending", headers=headers)
        assert acts.status_code == 200
        assert any(item["id"] == proposal_id for item in acts.json()["items"])


def test_parse_ics_handles_all_day_and_tzid_events_without_false_conflicts() -> None:
    from app.services.calendar import detect_calendar_conflicts, parse_ics_events

    ics = (
        "BEGIN:VCALENDAR\r\nVERSION:2.0\r\n"
        "BEGIN:VEVENT\r\nUID:allday-1\r\n"
        "DTSTART;VALUE=DATE:20261223\r\nDTEND;VALUE=DATE:20261224\r\n"
        "SUMMARY:Company Holiday\r\nEND:VEVENT\r\n"
        "BEGIN:VEVENT\r\nUID:wita-1\r\n"
        "DTSTART;TZID=Asia/Makassar:20261223T090000\r\n"
        "DTEND;TZID=Asia/Makassar:20261223T100000\r\n"
        "SUMMARY:WITA Standup\r\nEND:VEVENT\r\n"
        "END:VCALENDAR\r\n"
    )
    events = parse_ics_events(
        ics,
        time_min=datetime(2026, 12, 23, 0, 0, tzinfo=UTC),
        time_max=datetime(2026, 12, 24, 0, 0, tzinfo=UTC),
    )
    assert len(events) == 2
    by_id = {e.id: e for e in events}
    assert by_id["allday-1"].all_day is True
    assert by_id["wita-1"].all_day is False
    assert by_id["wita-1"].start.astimezone(UTC).hour == 1  # 09:00 WITA = 01:00 UTC
    # All-day event should NOT trigger conflict with timed standup
    assert detect_calendar_conflicts(events) == []
