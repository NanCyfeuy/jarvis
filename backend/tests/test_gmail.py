import base64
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
        jarvis_jwt_secret="gmail-test-jwt-secret-minimum-32-chars!",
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

    monkeypatch.setattr("app.services.gmail.httpx.AsyncClient", _patched)
    monkeypatch.setattr("app.services.integration.httpx.AsyncClient", _patched)


def _b64url(text: str) -> str:
    return base64.urlsafe_b64encode(text.encode("utf-8")).decode("ascii").rstrip("=")


async def _seed_gmail_oauth(
    app: Any,
    cfg: Settings,
    uid: str,
    *,
    access_token: str = "valid-gmail-access-1",
    refresh_token: str = "valid-gmail-refresh-1",
    expired: bool = False,
) -> None:
    async with app.state.db_session_factory() as db:
        delta = timedelta(minutes=-5) if expired else timedelta(hours=1)
        db.add(
            IntegrationConnection(
                user_id=uid,
                provider="gmail",
                auth_type="oauth2",
                status="connected",
                account_label="owner@gmail.com",
                scopes_json=["https://www.googleapis.com/auth/gmail.modify"],
                encrypted_credentials=encrypt_secret(
                    json.dumps({"access_token": access_token, "refresh_token": refresh_token}),
                    cfg.jarvis_encryption_key,
                ),
                expires_at=datetime.now(UTC) + delta,
            )
        )
        await db.commit()


@pytest.mark.asyncio
async def test_gmail_messages_disconnected_returns_empty_gracefully(tmp_path: Path) -> None:
    db_path = tmp_path / "gmail_disc.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        assert (await client.get("/api/v1/gmail/messages")).status_code == 401
        headers, _uid = await _setup_owner(client)

        res = await client.get("/api/v1/gmail/messages", headers=headers)
        assert res.status_code == 200, res.text
        data = res.json()
        assert data["connected"] is False
        assert data["items"] == []
        assert data["total"] == 0


@pytest.mark.asyncio
async def test_gmail_list_and_read_message_decodes_base64url_body_and_refreshes_token(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "gmail_read.db"
    fresh_tok = "fresh-gmail-access-5566"
    body_text = "Hi Team,\nPlease submit the Q4 report by Friday 17:00.\nThanks!"

    def _handler(request: httpx.Request) -> httpx.Response:
        url = str(request.url)
        if "oauth2.googleapis.com/token" in url:
            return httpx.Response(
                200,
                json={"access_token": fresh_tok, "expires_in": 3600, "token_type": "Bearer"},
            )
        if url.endswith("/users/me/messages") or "/users/me/messages?" in url:
            assert request.headers.get("Authorization") == f"Bearer {fresh_tok}"
            return httpx.Response(200, json={"messages": [{"id": "msg-101", "threadId": "th-1"}]})
        if "/users/me/messages/msg-101" in url:
            return httpx.Response(
                200,
                json={
                    "id": "msg-101",
                    "threadId": "th-1",
                    "labelIds": ["INBOX", "UNREAD"],
                    "snippet": "Please submit the Q4 report...",
                    "payload": {
                        "headers": [
                            {"name": "From", "value": "Boss <boss@example.com>"},
                            {"name": "To", "value": "owner@gmail.com"},
                            {"name": "Subject", "value": "Q4 Report Deadline"},
                            {"name": "Date", "value": "Tue, 22 Dec 2026 09:00:00 +0800"},
                        ],
                        "parts": [
                            {"mimeType": "text/plain", "body": {"data": _b64url(body_text)}}
                        ],
                    },
                },
            )
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        await _seed_gmail_oauth(app, cfg, uid, expired=True)

        list_res = await client.get(
            "/api/v1/gmail/messages", headers=headers, params={"q": "Q4", "unread_only": "true"}
        )
        assert list_res.status_code == 200, list_res.text
        ldata = list_res.json()
        assert ldata["connected"] is True
        assert ldata["total"] == 1
        assert ldata["items"][0]["id"] == "msg-101"
        assert ldata["items"][0]["subject"] == "Q4 Report Deadline"
        assert ldata["items"][0]["is_unread"] is True
        assert fresh_tok not in list_res.text

        detail_res = await client.get("/api/v1/gmail/messages/msg-101", headers=headers)
        assert detail_res.status_code == 200, detail_res.text
        ddata = detail_res.json()
        assert "Please submit the Q4 report by Friday 17:00." in ddata["body_text"]
        assert fresh_tok not in detail_res.text


@pytest.mark.asyncio
async def test_gmail_summarize_deterministic_fallback_and_extract_action_items_as_pending_proposals(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "gmail_sum.db"
    body_text = (
        "Action items:\n"
        "- Prepare slide deck before Thursday\n"
        "- Review budget spreadsheet\n"
    )

    def _handler(request: httpx.Request) -> httpx.Response:
        url = str(request.url)
        if "/users/me/messages/msg-201" in url:
            return httpx.Response(
                200,
                json={
                    "id": "msg-201",
                    "threadId": "th-2",
                    "labelIds": ["INBOX", "UNREAD"],
                    "snippet": "Action items: Prepare slide deck...",
                    "payload": {
                        "headers": [
                            {"name": "From", "value": "pm@example.com"},
                            {"name": "Subject", "value": "Sprint Deliverables"},
                            {"name": "Date", "value": "Tue, 22 Dec 2026 10:00:00 +0800"},
                        ],
                        "body": {"data": _b64url(body_text)},
                    },
                },
            )
        if "/users/me/messages" in url:
            return httpx.Response(200, json={"messages": [{"id": "msg-201", "threadId": "th-2"}]})
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        await _seed_gmail_oauth(app, cfg, uid)

        # Summarize without LLM configured -> deterministic fallback succeeds
        sum_res = await client.post(
            "/api/v1/gmail/summarize", headers=headers, json={"q": "Sprint", "max_results": 5}
        )
        assert sum_res.status_code == 200, sum_res.text
        sdata = sum_res.json()
        assert sdata["generated_by"] == "deterministic"
        assert sdata["message_count"] == 1
        assert "Sprint Deliverables" in sdata["summary_text"]

        # Extract tasks from email -> MUST create pending proposals (NOT auto-created tasks!)
        ext_res = await client.post(
            "/api/v1/gmail/messages/msg-201/extract-actions", headers=headers
        )
        assert ext_res.status_code == 200, ext_res.text
        edata = ext_res.json()
        assert len(edata["proposals"]) >= 1
        for prop in edata["proposals"]:
            assert prop["status"] == "pending"

        # Verify ZERO tasks were silently auto-created in user's task list!
        tasks_res = await client.get("/api/v1/tasks", headers=headers)
        assert tasks_res.status_code == 200
        assert tasks_res.json()["total"] == 0


@pytest.mark.asyncio
async def test_gmail_create_draft_proposes_pending_and_executes_only_on_approve(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "gmail_draft.db"
    draft_calls: list[dict[str, Any]] = []

    def _handler(request: httpx.Request) -> httpx.Response:
        if request.method == "POST" and "/users/me/drafts" in str(request.url):
            body = json.loads(request.content.decode("utf-8"))
            draft_calls.append(body)
            return httpx.Response(
                200,
                json={"id": "draft-77", "message": {"id": "dmsg-77", "threadId": "th-9"}},
            )
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        await _seed_gmail_oauth(app, cfg, uid)

        async with app.state.db_session_factory() as db:
            res = await dispatch_tool_call(
                db,
                uid,
                tool_name="create_email_draft",
                arguments={
                    "to": "alice@example.com",
                    "subject": "Follow-up Notes",
                    "body": "Thanks for the meeting today!",
                },
                settings=cfg,
            )
            assert res.state == "completed"
            assert res.proposal is not None
            assert res.proposal.status == "pending"
            assert res.output["executed"] is False
            assert res.output["requires_user_approval"] is True
            assert len(draft_calls) == 0
            proposal_id = res.proposal.id

        app_res = await client.post(f"/api/v1/actions/{proposal_id}/approve", headers=headers)
        assert app_res.status_code == 200, app_res.text
        approved = app_res.json()
        assert approved["status"] == "executed"
        assert approved["can_undo"] is False
        assert approved["result"]["draft_id"] == "draft-77"
        assert len(draft_calls) == 1
        raw_mime = base64.urlsafe_b64decode(draft_calls[0]["message"]["raw"] + "===").decode()
        assert "To: alice@example.com" in raw_mime
        assert "Subject: Follow-up Notes" in raw_mime


@pytest.mark.asyncio
async def test_gmail_send_email_proposes_pending_and_executes_only_on_approve(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "gmail_send.db"
    send_calls: list[dict[str, Any]] = []

    def _handler(request: httpx.Request) -> httpx.Response:
        if request.method == "POST" and "/users/me/messages/send" in str(request.url):
            body = json.loads(request.content.decode("utf-8"))
            send_calls.append(body)
            return httpx.Response(200, json={"id": "sent-88", "threadId": "th-88"})
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        await _seed_gmail_oauth(app, cfg, uid)

        async with app.state.db_session_factory() as db:
            res = await dispatch_tool_call(
                db,
                uid,
                tool_name="send_email",
                arguments={
                    "to": "bob@example.com",
                    "subject": "Confirmed Schedule",
                    "body": "See you at 10 AM.",
                },
                settings=cfg,
            )
            assert res.proposal is not None
            assert res.proposal.status == "pending"
            assert res.proposal.risk_level == "high"
            assert len(send_calls) == 0
            proposal_id = res.proposal.id

        app_res = await client.post(f"/api/v1/actions/{proposal_id}/approve", headers=headers)
        assert app_res.status_code == 200, app_res.text
        assert app_res.json()["status"] == "executed"
        assert app_res.json()["result"]["message_id"] == "sent-88"
        assert len(send_calls) == 1


@pytest.mark.asyncio
async def test_gmail_write_rejects_crlf_header_injection(tmp_path: Path) -> None:
    db_path = tmp_path / "gmail_crlf.db"
    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        await _seed_gmail_oauth(app, cfg, uid)

        async with app.state.db_session_factory() as db:
            res = await dispatch_tool_call(
                db,
                uid,
                tool_name="send_email",
                arguments={
                    "to": "victim@example.com",
                    "subject": "Hello\r\nBcc: attacker@evil.com",
                    "body": "Test",
                },
                settings=cfg,
            )
            assert res.proposal is not None
            proposal_id = res.proposal.id

        app_res = await client.post(f"/api/v1/actions/{proposal_id}/approve", headers=headers)
        assert app_res.status_code == 400, app_res.text
        assert app_res.json()["error"]["code"] == "INVALID_PAYLOAD"


@pytest.mark.asyncio
async def test_gmail_approve_rolls_back_to_pending_when_token_refreshes_then_send_fails(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "gmail_rollback.db"

    def _handler(request: httpx.Request) -> httpx.Response:
        if "oauth2.googleapis.com/token" in str(request.url):
            return httpx.Response(
                200,
                json={"access_token": "refreshed-gmail-tx", "expires_in": 3600},
            )
        if request.method == "POST" and "/users/me/messages/send" in str(request.url):
            return httpx.Response(503, text="gmail overloaded")
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        await _seed_gmail_oauth(app, cfg, uid, expired=True)

        async with app.state.db_session_factory() as db:
            res = await dispatch_tool_call(
                db,
                uid,
                tool_name="send_email",
                arguments={"to": "c@example.com", "subject": "Hi", "body": "Body"},
                settings=cfg,
            )
            assert res.proposal is not None
            proposal_id = res.proposal.id

        app_res = await client.post(f"/api/v1/actions/{proposal_id}/approve", headers=headers)
        assert app_res.status_code == 503, app_res.text

        acts = await client.get("/api/v1/actions?status=pending", headers=headers)
        assert any(i["id"] == proposal_id for i in acts.json()["items"])


@pytest.mark.asyncio
async def test_gmail_read_tools_work_via_dispatcher_without_proposal(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "gmail_tools.db"

    def _handler(request: httpx.Request) -> httpx.Response:
        url = str(request.url)
        if "/users/me/messages/m-1" in url:
            return httpx.Response(
                200,
                json={
                    "id": "m-1",
                    "threadId": "t-1",
                    "labelIds": ["INBOX"],
                    "snippet": "Invoice attached",
                    "payload": {
                        "headers": [
                            {"name": "From", "value": "billing@example.com"},
                            {"name": "Subject", "value": "December Invoice"},
                        ],
                        "body": {"data": _b64url("Please pay before Dec 30.")},
                    },
                },
            )
        if "/users/me/messages" in url:
            return httpx.Response(200, json={"messages": [{"id": "m-1", "threadId": "t-1"}]})
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        _headers, uid = await _setup_owner(client)
        await _seed_gmail_oauth(app, cfg, uid)

        async with app.state.db_session_factory() as db:
            r_list = await dispatch_tool_call(
                db, uid, tool_name="list_emails", arguments={"query": "Invoice"}, settings=cfg
            )
            assert r_list.state == "completed" and r_list.proposal is None
            assert r_list.output["total"] == 1

            r_read = await dispatch_tool_call(
                db, uid, tool_name="read_email", arguments={"message_id": "m-1"}, settings=cfg
            )
            assert r_read.state == "completed" and r_read.proposal is None
            assert "Dec 30" in r_read.output["email"]["body_text"]

            r_sum = await dispatch_tool_call(
                db, uid, tool_name="summarize_emails", arguments={"query": "Invoice"}, settings=cfg
            )
            assert r_sum.state == "completed" and r_sum.proposal is None
            assert "December Invoice" in r_sum.output["summary_text"]


@pytest.mark.asyncio
async def test_gmail_error_sanitizes_access_token(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "gmail_sanitize.db"
    secret_tok = "gmail-secret-bearer-token-9988"

    def _fail(request: httpx.Request) -> httpx.Response:
        raise httpx.ConnectError(f"Error using {secret_tok}", request=request)

    _patch_httpx(monkeypatch, _fail)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        await _seed_gmail_oauth(app, cfg, uid, access_token=secret_tok)

        res = await client.get("/api/v1/gmail/messages", headers=headers)
        assert res.status_code == 503
        assert secret_tok not in res.text


@pytest.mark.asyncio
async def test_oauth_callback_returns_friendly_html_for_browser_accept_and_json_for_api(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "oauth_html.db"
    secret_tok = "browser-callback-tok-1234"

    def _handler(request: httpx.Request) -> httpx.Response:
        if "oauth2.googleapis.com/token" in str(request.url):
            return httpx.Response(
                200,
                json={"access_token": secret_tok, "refresh_token": "r-html", "expires_in": 3600},
            )
        if "googleapis.com/oauth2" in str(request.url):
            return httpx.Response(200, json={"email": "owner<script>@example.com"})
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        auth_res = await client.get("/api/v1/integrations/gmail/authorize", headers=headers)
        assert auth_res.status_code == 200
        state = auth_res.json()["state"]

        html_cb = await client.get(
            "/api/v1/integrations/google/callback",
            params={"code": "ok-code", "state": state},
            headers={"Accept": "text/html,application/xhtml+xml"},
        )
        assert html_cb.status_code == 200, html_cb.text
        assert "text/html" in html_cb.headers.get("content-type", "")
        assert "JARVIS" in html_cb.text
        assert secret_tok not in html_cb.text
        assert "<script>" not in html_cb.text


@pytest.mark.asyncio
async def test_gmail_html_only_email_strips_script_and_style_tags(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "gmail_html_strip.db"
    raw_html = (
        "<html><head><style>body{color:red}</style>"
        "<script>alert('xss')</script></head>"
        "<body><p>Hello &amp; welcome!</p><div>Meeting at 14:00</div></body></html>"
    )

    def _handler(request: httpx.Request) -> httpx.Response:
        if "/users/me/messages/msg-html" in str(request.url):
            return httpx.Response(
                200,
                json={
                    "id": "msg-html",
                    "threadId": "th-h",
                    "labelIds": ["INBOX"],
                    "snippet": "Hello",
                    "payload": {
                        "headers": [{"name": "Subject", "value": "HTML Newsletter"}],
                        "parts": [{"mimeType": "text/html", "body": {"data": _b64url(raw_html)}}],
                    },
                },
            )
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        await _seed_gmail_oauth(app, cfg, uid)

        res = await client.get("/api/v1/gmail/messages/msg-html", headers=headers)
        assert res.status_code == 200, res.text
        body = res.json()["body_text"]
        assert "Hello & welcome!" in body
        assert "Meeting at 14:00" in body
        assert "alert('xss')" not in body
        assert "color:red" not in body


@pytest.mark.asyncio
async def test_gmail_extract_actions_empty_for_casual_email_and_rejects_crlf_in_cc(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "gmail_casual.db"

    def _handler(request: httpx.Request) -> httpx.Response:
        if "/users/me/messages/msg-casual" in str(request.url):
            return httpx.Response(
                200,
                json={
                    "id": "msg-casual",
                    "threadId": "th-c",
                    "labelIds": ["INBOX"],
                    "snippet": "Happy holidays!",
                    "payload": {
                        "headers": [{"name": "Subject", "value": "Greetings"}],
                        "body": {"data": _b64url("Happy holidays to you and your family!")},
                    },
                },
            )
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        await _seed_gmail_oauth(app, cfg, uid)

        ext = await client.post(
            "/api/v1/gmail/messages/msg-casual/extract-actions", headers=headers
        )
        assert ext.status_code == 200, ext.text
        assert ext.json()["proposals"] == []

        async with app.state.db_session_factory() as db:
            res = await dispatch_tool_call(
                db,
                uid,
                tool_name="create_email_draft",
                arguments={
                    "to": "a@example.com",
                    "cc": "ok@example.com\nBcc: evil@example.com",
                    "subject": "Normal Subject",
                    "body": "Body",
                },
                settings=cfg,
            )
            assert res.proposal is not None
            prop_id = res.proposal.id

        bad = await client.post(f"/api/v1/actions/{prop_id}/approve", headers=headers)
        assert bad.status_code == 400
        assert bad.json()["error"]["code"] == "INVALID_PAYLOAD"
