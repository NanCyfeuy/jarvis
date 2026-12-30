import asyncio
import os
import sqlite3
import subprocess
import sys
from collections.abc import AsyncGenerator
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

import pytest
from cryptography.fernet import Fernet
from httpx import ASGITransport, AsyncClient

from app.core.config import Settings
from app.main import create_app
from app.services.llm_adapter import LLMError, LLMResponse, LLMUsage
from tests.conftest import copy_migrated_db

BACKEND_DIR = Path(__file__).resolve().parents[1]
ALEMBIC_INI = BACKEND_DIR / "alembic.ini"


def _run_alembic_upgrade(db_path: Path) -> None:
    env = os.environ.copy()
    env["DATABASE_URL"] = f"sqlite+aiosqlite:///{db_path.as_posix()}"
    result = subprocess.run(
        [sys.executable, "-m", "alembic", "-c", str(ALEMBIC_INI), "upgrade", "head"],
        cwd=str(BACKEND_DIR),
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )
    assert result.returncode == 0, f"alembic upgrade failed:\n{result.stdout}\n{result.stderr}"


async def _make_client(
    db_path: Path,
    *,
    allow_signup: bool = False,
) -> AsyncGenerator[tuple[AsyncClient, Settings], None]:
    copy_migrated_db(db_path)
    cfg = Settings(
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="unit-test-signing-material-minimum-32-chars",
        jarvis_encryption_key=Fernet.generate_key().decode("utf-8"),
        allow_signup=allow_signup,
    )
    application = create_app(settings=cfg)
    try:
        async with AsyncClient(
            transport=ASGITransport(app=application),
            base_url="http://testserver",
        ) as client:
            yield client, cfg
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


async def _register_user(
    client: AsyncClient, email: str, username: str
) -> tuple[dict[str, str], str]:
    resp = await client.post(
        "/api/v1/auth/register",
        json={
            "email": email,
            "username": username,
            "password": "OtherPassword123!",
        },
    )
    assert resp.status_code == 201
    data = resp.json()
    return {"Authorization": f"Bearer {data['access_token']}"}, data["user"]["id"]


def test_alembic_creates_daily_briefings_table(tmp_path: Path) -> None:
    db_path = tmp_path / "briefings_schema.db"
    _run_alembic_upgrade(db_path)
    with sqlite3.connect(db_path) as conn:
        tables = {
            row[0]
            for row in conn.execute(
                "SELECT name FROM sqlite_master WHERE type='table'"
            ).fetchall()
        }
    assert "daily_briefings" in tables


@pytest.mark.anyio
async def test_briefing_today_deterministic_fallback_and_cache_refresh(tmp_path: Path) -> None:
    db_path = tmp_path / "briefing_cache.db"
    async for client, _cfg in _make_client(db_path):
        headers, _uid = await _setup_owner(client)

        pref_resp = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"timezone": "Asia/Jakarta", "language": "id"},
        )
        assert pref_resp.status_code == 200

        overdue_due = (datetime.now(UTC) - timedelta(hours=3)).isoformat()
        task_resp = await client.post(
            "/api/v1/tasks",
            headers=headers,
            json={"title": "Bayar listrik rumah", "due_at": overdue_due, "priority": "high"},
        )
        assert task_resp.status_code == 201

        first = await client.get("/api/v1/briefings/today", headers=headers)
        assert first.status_code == 200, first.text
        body1 = first.json()
        assert body1["generated_by"] == "deterministic"
        assert body1["cached"] is False
        assert body1["timezone"] == "Asia/Jakarta"
        assert body1["language"] == "id"
        assert len(body1["summary_text"].strip()) > 10
        assert isinstance(body1["highlights"], list)
        assert any(i["code"] == "overdue_backlog" for i in body1["insights"])

        second = await client.get("/api/v1/briefings/today", headers=headers)
        assert second.status_code == 200
        body2 = second.json()
        assert body2["cached"] is True
        assert body2["id"] == body1["id"]

        remind_at = (datetime.now(UTC) + timedelta(hours=2)).isoformat()
        rem_resp = await client.post(
            "/api/v1/reminders",
            headers=headers,
            json={"title": "Minum vitamin", "remind_at": remind_at},
        )
        assert rem_resp.status_code == 201

        refreshed = await client.post("/api/v1/briefings/today/refresh", headers=headers)
        assert refreshed.status_code == 200
        body3 = refreshed.json()
        assert body3["cached"] is False
        assert any(i["code"] == "upcoming_reminders" for i in body3["insights"])


@pytest.mark.anyio
async def test_briefing_uses_llm_when_configured_and_falls_back_on_error(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    from app.services import briefing as briefing_service

    db_path = tmp_path / "briefing_llm.db"
    async for client, _cfg in _make_client(db_path):
        headers, _uid = await _setup_owner(client)

        cfg_resp = await client.put(
            "/api/v1/llm-configs/fast",
            headers=headers,
            json={
                "provider": "openai",
                "model_name": "gpt-4o-mini",
                "api_key": "test-dummy-key-for-mock",
            },
        )
        assert cfg_resp.status_code == 200

        async def _fake_llm_ok(*_args: Any, **_kwargs: Any) -> LLMResponse:
            return LLMResponse(
                content="Good morning! Focus on your 1 priority task today.",
                tool_calls=[],
                usage=LLMUsage(model="gpt-4o-mini", prompt_tokens=20, completion_tokens=12),
            )

        monkeypatch.setattr(briefing_service, "call_llm", _fake_llm_ok)
        resp_ok = await client.post("/api/v1/briefings/today/refresh", headers=headers)
        assert resp_ok.status_code == 200, resp_ok.text
        data_ok = resp_ok.json()
        assert data_ok["generated_by"] == "llm"
        assert "Good morning!" in data_ok["summary_text"]

        async def _fake_llm_fail(*_args: Any, **_kwargs: Any) -> LLMResponse:
            raise LLMError("LLM_PROVIDER_ERROR", "upstream timeout")

        monkeypatch.setattr(briefing_service, "call_llm", _fake_llm_fail)
        resp_fb = await client.post("/api/v1/briefings/today/refresh", headers=headers)
        assert resp_fb.status_code == 200, resp_fb.text
        data_fb = resp_fb.json()
        assert data_fb["generated_by"] == "deterministic"
        assert len(data_fb["summary_text"].strip()) > 10


@pytest.mark.anyio
async def test_proactive_insights_respects_proactivity_level_and_quiet_hours(
    tmp_path: Path,
) -> None:
    from app.services.briefing import is_quiet_hours_active

    assert is_quiet_hours_active(
        {"start": "22:00", "end": "07:00"}, datetime(2026, 12, 8, 23, 30)
    ) is True
    assert is_quiet_hours_active(
        {"start": "22:00", "end": "07:00"}, datetime(2026, 12, 8, 6, 45)
    ) is True
    assert is_quiet_hours_active(
        {"start": "22:00", "end": "07:00"}, datetime(2026, 12, 8, 12, 0)
    ) is False
    assert is_quiet_hours_active(
        {"enabled": False, "start": "22:00", "end": "07:00"}, datetime(2026, 12, 8, 23, 30)
    ) is False
    assert is_quiet_hours_active(
        {"enabled": True, "start": "13:00", "end": "15:00"}, datetime(2026, 12, 8, 14, 0)
    ) is True

    db_path = tmp_path / "briefing_insights.db"
    async for client, _cfg in _make_client(db_path):
        headers, _uid = await _setup_owner(client)

        for idx in range(3):
            res = await client.post(
                "/api/v1/tasks",
                headers=headers,
                json={"title": f"Backlog tanpa jadwal {idx + 1}"},
            )
            assert res.status_code == 201

        overdue_due = (datetime.now(UTC) - timedelta(hours=5)).isoformat()
        res_od = await client.post(
            "/api/v1/tasks",
            headers=headers,
            json={"title": "Tugas terlambat 1", "due_at": overdue_due},
        )
        assert res_od.status_code == 201

        await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"proactivity_level": "proactive", "quiet_hours": None},
        )
        pro_resp = await client.get("/api/v1/briefings/insights", headers=headers)
        assert pro_resp.status_code == 200
        pro_codes = {item["code"] for item in pro_resp.json()["insights"]}
        assert "unscheduled_tasks" in pro_codes
        assert "overdue_backlog" in pro_codes

        await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"proactivity_level": "balanced"},
        )
        bal_resp = await client.get("/api/v1/briefings/insights", headers=headers)
        assert bal_resp.status_code == 200
        bal_codes = {item["code"] for item in bal_resp.json()["insights"]}
        assert "unscheduled_tasks" not in bal_codes
        assert "overdue_backlog" in bal_codes

        await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"proactivity_level": "quiet"},
        )
        quiet_resp = await client.get("/api/v1/briefings/insights", headers=headers)
        assert quiet_resp.status_code == 200
        assert all(item["severity"] == "high" for item in quiet_resp.json()["insights"])

        now_utc = datetime.now(UTC)
        qh_start = (now_utc - timedelta(hours=1)).strftime("%H:%M")
        qh_end = (now_utc + timedelta(hours=1)).strftime("%H:%M")
        await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={
                "timezone": "UTC",
                "proactivity_level": "proactive",
                "quiet_hours": {"enabled": True, "start": qh_start, "end": qh_end},
            },
        )
        qh_resp = await client.get("/api/v1/briefings/insights", headers=headers)
        assert qh_resp.status_code == 200
        qh_data = qh_resp.json()
        assert qh_data["quiet_hours_active"] is True
        assert all(item["severity"] == "high" for item in qh_data["insights"])


@pytest.mark.anyio
async def test_preferences_validation_quiet_hours_and_trimming(tmp_path: Path) -> None:
    db_path = tmp_path / "pref_validation.db"
    async for client, _cfg in _make_client(db_path):
        headers, _uid = await _setup_owner(client)

        bad_time = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"quiet_hours": {"start": "25:99", "end": "07:00"}},
        )
        assert bad_time.status_code == 422

        bad_enabled = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"quiet_hours": {"enabled": "yes", "start": "22:00", "end": "07:00"}},
        )
        assert bad_enabled.status_code == 422

        blank_tz = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"timezone": "   "},
        )
        assert blank_tz.status_code == 422

        ok_resp = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={
                "timezone": "  Asia/Makassar  ",
                "language": " id ",
                "quiet_hours": {"start": "22:00", "end": "07:00"},
            },
        )
        assert ok_resp.status_code == 200
        ok_data = ok_resp.json()
        assert ok_data["timezone"] == "Asia/Makassar"
        assert ok_data["language"] == "id"
        assert ok_data["quiet_hours"] == {"start": "22:00", "end": "07:00"}


@pytest.mark.anyio
async def test_briefings_and_insights_cross_user_isolation(tmp_path: Path) -> None:
    db_path = tmp_path / "briefing_isolation.db"
    async for client, _cfg in _make_client(db_path, allow_signup=True):
        headers_a, _uid_a = await _setup_owner(client)
        headers_b, _uid_b = await _register_user(client, "bob@example.com", "bob")

        overdue_due = (datetime.now(UTC) - timedelta(hours=4)).isoformat()
        for idx in range(3):
            resp = await client.post(
                "/api/v1/tasks",
                headers=headers_a,
                json={"title": f"Rahasia A {idx + 1}", "due_at": overdue_due},
            )
            assert resp.status_code == 201

        brief_a = await client.get("/api/v1/briefings/today", headers=headers_a)
        brief_b = await client.get("/api/v1/briefings/today", headers=headers_b)
        assert brief_a.status_code == 200
        assert brief_b.status_code == 200
        assert brief_a.json()["id"] != brief_b.json()["id"]
        assert any(i["code"] == "overdue_backlog" for i in brief_a.json()["insights"])
        assert not any(i["code"] == "overdue_backlog" for i in brief_b.json()["insights"])
        assert "Rahasia A" not in brief_b.json()["summary_text"]


@pytest.mark.anyio
async def test_concurrent_get_today_briefing_returns_200_without_integrity_error(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "briefing_concurrent.db"
    async for client, _cfg in _make_client(db_path):
        headers, _uid = await _setup_owner(client)

        res_a, res_b = await asyncio.gather(
            client.get("/api/v1/briefings/today", headers=headers),
            client.get("/api/v1/briefings/today", headers=headers),
        )
        assert res_a.status_code == 200, res_a.text
        assert res_b.status_code == 200, res_b.text
        assert res_a.json()["id"] == res_b.json()["id"]


@pytest.mark.anyio
async def test_changing_language_or_timezone_invalidates_cached_briefing(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "briefing_lang_invalidate.db"
    async for client, _cfg in _make_client(db_path):
        headers, _uid = await _setup_owner(client)

        first = await client.get("/api/v1/briefings/today", headers=headers)
        assert first.status_code == 200
        body_en = first.json()
        assert body_en["language"] == "en"
        assert "Daily briefing" in body_en["summary_text"]

        patch_resp = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"language": "id"},
        )
        assert patch_resp.status_code == 200

        second = await client.get("/api/v1/briefings/today", headers=headers)
        assert second.status_code == 200
        body_id = second.json()
        assert body_id["language"] == "id"
        assert body_id["cached"] is False
        assert "Ringkasan" in body_id["summary_text"]


@pytest.mark.anyio
async def test_preferences_rejects_incomplete_or_noop_active_quiet_hours(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "pref_qh_strict.db"
    async for client, _cfg in _make_client(db_path):
        headers, _uid = await _setup_owner(client)

        missing_times = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"quiet_hours": {"enabled": True}},
        )
        assert missing_times.status_code == 422

        same_times = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"quiet_hours": {"enabled": True, "start": "22:00", "end": "22:00"}},
        )
        assert same_times.status_code == 422

        disabled_ok = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"quiet_hours": {"enabled": False, "start": "22:00", "end": "07:00"}},
        )
        assert disabled_ok.status_code == 200


def test_briefing_prompt_includes_local_weekday_and_time() -> None:
    from app.schemas.preference import UserPreferenceOut
    from app.services.briefing import _BriefingContext, _build_briefing_llm_messages

    ctx = _BriefingContext(
        briefing_date="2026-12-22",
        local_weekday="Tuesday",
        local_time="16:45",
        timezone="Asia/Makassar",
        language="id",
        proactivity_level="balanced",
        quiet_hours_active=False,
        overdue_tasks=[],
        today_tasks=[],
        unscheduled_tasks=[],
        upcoming_reminders=[],
        pending_approvals_count=0,
        insights=[],
    )
    preferences = UserPreferenceOut(
        timezone="Asia/Makassar",
        language="id",
        autonomy_rules={},
        quiet_hours=None,
        proactivity_level="balanced",
        updated_at=datetime.now(UTC),
    )
    messages = _build_briefing_llm_messages(ctx, [], preferences)
    assert "Tuesday, 2026-12-22 16:45 (Asia/Makassar)" in messages[1]["content"]
    assert "Match your greeting and weekday strictly" in messages[0]["content"]


