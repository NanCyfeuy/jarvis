"""Acceptance tests for Phase 4c User-Defined Routines & Trusted Automation (R48)."""

import os
import subprocess
import sys
from pathlib import Path

import pytest
from cryptography.fernet import Fernet
from httpx import ASGITransport, AsyncClient

from app.core.config import Settings
from app.main import create_app
from app.services.tools import dispatch_tool_call
from tests.conftest import copy_migrated_db

BACKEND_DIR = Path(__file__).resolve().parents[1]
ALEMBIC_INI = BACKEND_DIR / "alembic.ini"


def _run_alembic(db_path: Path, *args: str) -> subprocess.CompletedProcess[str]:
    env = os.environ.copy()
    env["DATABASE_URL"] = f"sqlite+aiosqlite:///{db_path.as_posix()}"
    return subprocess.run(
        [sys.executable, "-m", "alembic", "-c", str(ALEMBIC_INI), *args],
        cwd=str(BACKEND_DIR),
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )


async def _make_app_client(
    db_path: Path,
    *,
    allow_signup: bool = True,
):
    copy_migrated_db(db_path)
    cfg = Settings(
        jarvis_env="test",
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="routines-test-jwt-secret-minimum-32-chars!",
        jarvis_encryption_key=Fernet.generate_key().decode("utf-8"),
        allow_signup=allow_signup,
    )
    app = create_app(cfg)
    try:
        async with AsyncClient(
            transport=ASGITransport(app=app),
            base_url="http://testserver",
        ) as client:
            yield client, app, cfg
    finally:
        db_engine = getattr(app.state, "db_engine", None)
        if db_engine is not None:
            await db_engine.dispose()


async def _setup_owner(client: AsyncClient) -> tuple[dict[str, str], str]:
    res = await client.post(
        "/api/v1/auth/setup",
        json={
            "username": "owner",
            "email": "owner@example.com",
            "password": "OwnerPassword123!",
        },
    )
    assert res.status_code == 201, res.text
    token = res.json()["access_token"]
    headers = {"Authorization": f"Bearer {token}"}
    me = await client.get("/api/v1/auth/me", headers=headers)
    assert me.status_code == 200
    return headers, me.json()["id"]


@pytest.mark.anyio
async def test_alembic_0005_routines_upgrade_check_downgrade_reversible(tmp_path: Path) -> None:
    db_path = tmp_path / "alembic_0005.db"
    up1 = _run_alembic(db_path, "upgrade", "head")
    assert up1.returncode == 0, up1.stderr
    chk1 = _run_alembic(db_path, "check")
    assert chk1.returncode == 0, f"{chk1.stdout}\n{chk1.stderr}"
    down = _run_alembic(db_path, "downgrade", "0004")
    assert down.returncode == 0, down.stderr
    up2 = _run_alembic(db_path, "upgrade", "head")
    assert up2.returncode == 0, up2.stderr
    chk2 = _run_alembic(db_path, "check")
    assert chk2.returncode == 0, f"{chk2.stdout}\n{chk2.stderr}"


@pytest.mark.anyio
async def test_routine_presets_and_results_follow_the_language(tmp_path: Path) -> None:
    async for client, _app, _cfg in _make_app_client(tmp_path / "language.db"):
        headers, _uid = await _setup_owner(client)

        english = await client.get("/api/v1/routines/presets", headers=headers)
        assert "Evening Wrap-Up" in [preset["name"] for preset in english.json()["items"]]
        changed = await client.patch(
            "/api/v1/preferences", headers=headers, json={"language": "id"}
        )
        assert changed.status_code == 200, changed.text
        presets = await client.get("/api/v1/routines/presets", headers=headers)
        assert "Penutup hari" in [preset["name"] for preset in presets.json()["items"]]

        routine = (
            await client.post("/api/v1/routines/presets/evening_wrapup/install", headers=headers)
        ).json()
        assert routine["name"] == "Penutup hari"
        run = await client.post(
            f"/api/v1/routines/{routine['id']}/run", headers=headers, json={"dry_run": True}
        )
        summaries = [step["summary"] for step in run.json()["step_results"]]
        assert run.json()["summary_text"] == "\n".join(summaries)
        assert summaries[0] == "Tidak ada tugas yang belum selesai."
        assert summaries[1].startswith("Pengeluaran: 0.00 ")
        assert summaries[2] == (
            "[Uji coba] Akan mengusulkan tugas: Tinjau 3 prioritas utama besok"
        )


@pytest.mark.anyio
async def test_routines_presets_list_and_idempotent_install(tmp_path: Path) -> None:
    async for client, _app, _cfg in _make_app_client(tmp_path / "presets.db"):
        headers, _uid = await _setup_owner(client)

        presets_res = await client.get("/api/v1/routines/presets", headers=headers)
        assert presets_res.status_code == 200, presets_res.text
        presets = presets_res.json()["items"]
        slugs = {p["slug"] for p in presets}
        assert {"morning_kickoff", "evening_wrapup", "weekly_review"}.issubset(slugs)

        first = await client.post(
            "/api/v1/routines/presets/morning_kickoff/install",
            headers=headers,
        )
        assert first.status_code in (200, 201), first.text
        first_data = first.json()
        assert first_data["slug"] == "morning_kickoff"
        assert first_data["is_preset"] is True
        assert first_data["is_enabled"] is True

        # Installing same preset again is idempotent (same ID, no duplicate).
        second = await client.post(
            "/api/v1/routines/presets/morning_kickoff/install",
            headers=headers,
        )
        assert second.status_code == 200, second.text
        assert second.json()["id"] == first_data["id"]

        listed = (await client.get("/api/v1/routines", headers=headers)).json()
        assert listed["total"] == 1

        # Unknown preset returns 404.
        missing = await client.post(
            "/api/v1/routines/presets/nonexistent_preset/install",
            headers=headers,
        )
        assert missing.status_code == 404
        assert missing.json()["error"]["code"] == "PRESET_NOT_FOUND"


@pytest.mark.anyio
async def test_routines_crud_and_validation(tmp_path: Path) -> None:
    async for client, _app, _cfg in _make_app_client(tmp_path / "crud.db"):
        headers, _uid = await _setup_owner(client)

        create_res = await client.post(
            "/api/v1/routines",
            headers=headers,
            json={
                "name": "Daily Finance Pulse",
                "description": "Check tasks and monthly spending",
                "trigger_type": "schedule",
                "schedule_time": "09:30",
                "schedule_days": [0, 1, 2, 3, 4],
                "steps": [
                    {"step_type": "summarize_tasks", "config": {"limit": 5}},
                    {"step_type": "finance_check", "config": {}},
                ],
            },
        )
        assert create_res.status_code == 201, create_res.text
        routine = create_res.json()
        rid = routine["id"]
        assert routine["name"] == "Daily Finance Pulse"
        assert routine["schedule_time"] == "09:30"
        assert routine["schedule_days"] == [0, 1, 2, 3, 4]
        assert len(routine["steps"]) == 2

        # Patch name and disable routine.
        patch_res = await client.patch(
            f"/api/v1/routines/{rid}",
            headers=headers,
            json={"name": "Morning Pulse", "is_enabled": False},
        )
        assert patch_res.status_code == 200, patch_res.text
        assert patch_res.json()["name"] == "Morning Pulse"
        assert patch_res.json()["is_enabled"] is False

        # Validation rejects invalid schedule_time, bool schedule_days, unknown step_type,
        # and schedule trigger without schedule_time.
        bad_time = await client.post(
            "/api/v1/routines",
            headers=headers,
            json={
                "name": "Bad Time",
                "trigger_type": "schedule",
                "schedule_time": "25:99",
                "steps": [{"step_type": "summarize_tasks", "config": {}}],
            },
        )
        assert bad_time.status_code == 422

        bad_bool_day = await client.post(
            "/api/v1/routines",
            headers=headers,
            json={
                "name": "Bool Day",
                "trigger_type": "schedule",
                "schedule_time": "08:00",
                "schedule_days": [True],
                "steps": [{"step_type": "summarize_tasks", "config": {}}],
            },
        )
        assert bad_bool_day.status_code == 422

        bad_step = await client.post(
            "/api/v1/routines",
            headers=headers,
            json={
                "name": "Bad Step",
                "steps": [{"step_type": "rm_rf_everything", "config": {}}],
            },
        )
        assert bad_step.status_code == 422

        missing_sched_time = await client.post(
            "/api/v1/routines",
            headers=headers,
            json={
                "name": "No Time",
                "trigger_type": "schedule",
                "steps": [{"step_type": "summarize_tasks", "config": {}}],
            },
        )
        assert missing_sched_time.status_code == 422

        # Delete routine succeeds with 204 and subsequent GET returns 404.
        del_res = await client.delete(f"/api/v1/routines/{rid}", headers=headers)
        assert del_res.status_code == 204
        get_after = await client.get(f"/api/v1/routines/{rid}", headers=headers)
        assert get_after.status_code == 404


@pytest.mark.anyio
async def test_routine_run_executes_cross_domain_and_skips_unconnected_integrations(
    tmp_path: Path,
) -> None:
    async for client, _app, _cfg in _make_app_client(tmp_path / "run_cross.db"):
        headers, _uid = await _setup_owner(client)

        # Seed a task and a finance transaction.
        t_res = await client.post(
            "/api/v1/tasks",
            headers=headers,
            json={"title": "Finish Phase 4c", "priority": "high"},
        )
        assert t_res.status_code == 201
        f_res = await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 50000,
                "currency": "IDR",
                "description": "Lunch",
            },
        )
        assert f_res.status_code == 201

        install = await client.post(
            "/api/v1/routines/presets/morning_kickoff/install",
            headers=headers,
        )
        rid = install.json()["id"]

        run_res = await client.post(
            f"/api/v1/routines/{rid}/run",
            headers=headers,
            json={},
        )
        assert run_res.status_code == 200, run_res.text
        run = run_res.json()
        assert run["status"] == "completed"
        assert run["routine_id"] == rid
        assert run["triggered_by"] == "manual"
        assert run["summary_text"].strip() != ""

        by_step = {s["step_type"]: s for s in run["step_results"]}
        assert by_step["summarize_tasks"]["status"] == "completed"
        assert by_step["finance_check"]["status"] == "completed"
        # Calendar & Gmail are not connected, so they degrade cleanly to skipped.
        assert by_step["check_calendar"]["status"] == "skipped"
        assert by_step["summarize_unread_emails"]["status"] == "skipped"

        # last_run_at updated and run history persisted.
        routine_after = (await client.get(f"/api/v1/routines/{rid}", headers=headers)).json()
        assert routine_after["last_run_at"] is not None

        history = (await client.get(f"/api/v1/routines/{rid}/runs", headers=headers)).json()
        assert history["total"] == 1
        assert history["items"][0]["id"] == run["id"]


@pytest.mark.anyio
async def test_routine_proposal_steps_respect_approval_gate_and_trusted_automation(
    tmp_path: Path,
) -> None:
    async for client, _app, _cfg in _make_app_client(tmp_path / "run_proposals.db"):
        headers, _uid = await _setup_owner(client)

        # Default propose_task (auto_execute omitted/False) MUST stay pending.
        r_pending = await client.post(
            "/api/v1/routines",
            headers=headers,
            json={
                "name": "Approval Routine",
                "steps": [
                    {
                        "step_type": "propose_task",
                        "config": {"title": "Review weekly plan", "priority": "medium"},
                    },
                    {
                        "step_type": "propose_reminder",
                        "config": {"title": "Drink water", "in_minutes": 60},
                    },
                ],
            },
        )
        assert r_pending.status_code == 201, r_pending.text
        rid1 = r_pending.json()["id"]

        run1 = (
            await client.post(f"/api/v1/routines/{rid1}/run", headers=headers, json={})
        ).json()
        assert run1["proposals_created"] == 2
        assert len(run1["proposals"]) == 2
        assert all(p["status"] == "pending" for p in run1["proposals"])
        assert (await client.get("/api/v1/tasks", headers=headers)).json()["total"] == 0

        # Trusted Automation: auto_execute=True executes immediately when autonomy_rules >= 4.
        r_auto = await client.post(
            "/api/v1/routines",
            headers=headers,
            json={
                "name": "Trusted Auto Routine",
                "steps": [
                    {
                        "step_type": "propose_task",
                        "config": {
                            "title": "Daily standup prep",
                            "priority": "low",
                            "auto_execute": True,
                        },
                    }
                ],
            },
        )
        assert r_auto.status_code == 201, r_auto.text
        rid2 = r_auto.json()["id"]

        run2 = (
            await client.post(f"/api/v1/routines/{rid2}/run", headers=headers, json={})
        ).json()
        assert run2["proposals_created"] == 1
        assert run2["proposals"][0]["status"] == "executed"
        assert run2["proposals"][0]["can_undo"] is True

        tasks = (await client.get("/api/v1/tasks", headers=headers)).json()
        assert tasks["total"] == 1
        assert tasks["items"][0]["title"] == "Daily standup prep"


@pytest.mark.anyio
async def test_routine_dry_run_and_disabled_guard(tmp_path: Path) -> None:
    async for client, _app, _cfg in _make_app_client(tmp_path / "dry_disabled.db"):
        headers, _uid = await _setup_owner(client)

        create = await client.post(
            "/api/v1/routines",
            headers=headers,
            json={
                "name": "Evening Check",
                "steps": [
                    {"step_type": "summarize_tasks", "config": {}},
                    {
                        "step_type": "propose_task",
                        "config": {"title": "Plan tomorrow", "auto_execute": True},
                    },
                ],
            },
        )
        rid = create.json()["id"]

        # Dry run produces preview without creating proposals, tasks, runs, or updating last_run_at.
        dry = await client.post(
            f"/api/v1/routines/{rid}/run",
            headers=headers,
            json={"dry_run": True},
        )
        assert dry.status_code == 200, dry.text
        dry_data = dry.json()
        assert dry_data["status"] == "completed"
        assert dry_data["proposals_created"] == 0
        assert dry_data["proposals"] == []
        assert (await client.get("/api/v1/tasks", headers=headers)).json()["total"] == 0
        assert (await client.get(f"/api/v1/routines/{rid}/runs", headers=headers)).json()[
            "total"
        ] == 0
        assert (await client.get(f"/api/v1/routines/{rid}", headers=headers)).json()[
            "last_run_at"
        ] is None

        # Disabled routine rejects /run with 400 ROUTINE_DISABLED.
        await client.patch(
            f"/api/v1/routines/{rid}",
            headers=headers,
            json={"is_enabled": False},
        )
        blocked = await client.post(
            f"/api/v1/routines/{rid}/run",
            headers=headers,
            json={},
        )
        assert blocked.status_code == 400
        assert blocked.json()["error"]["code"] == "ROUTINE_DISABLED"


@pytest.mark.anyio
async def test_routines_strict_user_isolation(tmp_path: Path) -> None:
    async for client, _app, _cfg in _make_app_client(tmp_path / "iso.db", allow_signup=True):
        headers_a, _uid_a = await _setup_owner(client)
        r_a = (
            await client.post(
                "/api/v1/routines/presets/evening_wrapup/install",
                headers=headers_a,
            )
        ).json()
        rid_a = r_a["id"]

        reg_b = await client.post(
            "/api/v1/auth/register",
            json={
                "username": "userb",
                "email": "userb@example.com",
                "password": "UserBPass123!",
            },
        )
        assert reg_b.status_code == 201
        headers_b = {"Authorization": f"Bearer {reg_b.json()['access_token']}"}

        assert (await client.get("/api/v1/routines", headers=headers_b)).json()["total"] == 0
        assert (await client.get(f"/api/v1/routines/{rid_a}", headers=headers_b)).status_code == 404
        assert (
            await client.patch(
                f"/api/v1/routines/{rid_a}",
                headers=headers_b,
                json={"name": "Hijacked"},
            )
        ).status_code == 404
        assert (
            await client.post(f"/api/v1/routines/{rid_a}/run", headers=headers_b, json={})
        ).status_code == 404
        assert (
            await client.get(f"/api/v1/routines/{rid_a}/runs", headers=headers_b)
        ).status_code == 404
        assert (
            await client.delete(f"/api/v1/routines/{rid_a}", headers=headers_b)
        ).status_code == 404


@pytest.mark.anyio
async def test_routines_assistant_tools_list_and_run_by_name_or_slug(tmp_path: Path) -> None:
    async for client, app, cfg in _make_app_client(tmp_path / "tools.db"):
        headers, uid = await _setup_owner(client)
        install = await client.post(
            "/api/v1/routines/presets/evening_wrapup/install",
            headers=headers,
        )
        assert install.status_code in (200, 201)

        session_factory = app.state.db_session_factory
        async with session_factory() as db:
            list_res = await dispatch_tool_call(
                db,
                uid,
                tool_name="list_routines",
                arguments={},
                settings=cfg,
            )
            assert list_res.state == "completed"
            assert list_res.proposal is None
            assert list_res.output["total"] == 1
            assert list_res.output["items"][0]["slug"] == "evening_wrapup"

            run_res = await dispatch_tool_call(
                db,
                uid,
                tool_name="run_routine",
                arguments={"routine": "evening_wrapup"},
                settings=cfg,
            )
            assert run_res.state == "completed"
            assert run_res.output["status"] == "completed"
            assert run_res.output["proposals_created"] >= 1
            assert run_res.output["requires_user_approval"] is True


@pytest.mark.anyio
async def test_routine_weekly_review_preset_runs_daily_briefing_and_records_audit(
    tmp_path: Path,
) -> None:
    async for client, _app, _cfg in _make_app_client(tmp_path / "weekly.db"):
        headers, _uid = await _setup_owner(client)
        install = await client.post(
            "/api/v1/routines/presets/weekly_review/install",
            headers=headers,
        )
        rid = install.json()["id"]

        run_res = await client.post(f"/api/v1/routines/{rid}/run", headers=headers, json={})
        assert run_res.status_code == 200, run_res.text
        run_data = run_res.json()
        assert run_data["status"] == "completed"
        step_types = [s["step_type"] for s in run_data["step_results"]]
        assert "daily_briefing" in step_types
        assert "finance_check" in step_types

        logs = (await client.get("/api/v1/audit-logs", headers=headers)).json()["items"]
        assert any(
            log["action_type"] == "run_routine" and log["target_id"] == rid for log in logs
        )


@pytest.mark.anyio
async def test_routine_enforces_conversation_isolation_on_run(tmp_path: Path) -> None:
    async for client, _app, _cfg in _make_app_client(tmp_path / "conv_iso.db", allow_signup=True):
        headers_a, _uid_a = await _setup_owner(client)
        conv_a = (await client.post("/api/v1/conversations", headers=headers_a, json={})).json()

        reg_b = await client.post(
            "/api/v1/auth/register",
            json={
                "username": "userb",
                "email": "userb@example.com",
                "password": "UserBPass123!",
            },
        )
        headers_b = {"Authorization": f"Bearer {reg_b.json()['access_token']}"}
        r_b = (
            await client.post(
                "/api/v1/routines/presets/evening_wrapup/install",
                headers=headers_b,
            )
        ).json()

        bad_run = await client.post(
            f"/api/v1/routines/{r_b['id']}/run",
            headers=headers_b,
            json={"conversation_id": conv_a["id"]},
        )
        assert bad_run.status_code == 404
        assert bad_run.json()["error"]["code"] == "CONVERSATION_NOT_FOUND"


@pytest.mark.anyio
async def test_routine_holdout_connected_gmail_and_calendar_steps_succeed(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    from datetime import UTC, datetime, timedelta

    from app.schemas.calendar import CalendarEventListResponse, CalendarEventOut
    from app.schemas.gmail import EmailSummaryResponse
    from app.services import routine as routine_svc

    now = datetime.now(UTC)
    ev1 = CalendarEventOut(
        id="e1",
        summary="Design Sync",
        start=now + timedelta(hours=1),
        end=now + timedelta(hours=2),
    )
    ev2 = CalendarEventOut(
        id="e2",
        summary="Overlapping Call",
        start=now + timedelta(hours=1, minutes=30),
        end=now + timedelta(hours=2, minutes=30),
    )

    async def _fake_calendar(*_args, **_kwargs) -> CalendarEventListResponse:
        return CalendarEventListResponse(connected=True, items=[ev1, ev2], total=2)

    async def _fake_gmail(*_args, **_kwargs) -> EmailSummaryResponse:
        return EmailSummaryResponse(
            connected=True,
            query="is:unread",
            message_count=2,
            summary_text="2 unread emails: Invoice due Friday and Team sync notes.",
            generated_by="deterministic",
            items=[],
        )

    monkeypatch.setattr(routine_svc, "list_calendar_events", _fake_calendar)
    monkeypatch.setattr(routine_svc, "summarize_gmail_messages", _fake_gmail)

    async for client, _app, _cfg in _make_app_client(tmp_path / "connected_steps.db"):
        headers, _uid = await _setup_owner(client)
        rid = (
            await client.post(
                "/api/v1/routines/presets/morning_kickoff/install",
                headers=headers,
            )
        ).json()["id"]

        run_res = await client.post(f"/api/v1/routines/{rid}/run", headers=headers, json={})
        assert run_res.status_code == 200, run_res.text
        data = run_res.json()
        assert data["status"] == "completed"
        by_step = {s["step_type"]: s for s in data["step_results"]}
        assert by_step["check_calendar"]["status"] == "completed"
        assert by_step["check_calendar"]["data"]["conflict_count"] == 1
        assert by_step["summarize_unread_emails"]["status"] == "completed"
        assert "Invoice due Friday" in by_step["summarize_unread_emails"]["summary"]


@pytest.mark.anyio
async def test_routine_holdout_patch_invalid_schedule_and_partial_run_on_level1(
    tmp_path: Path,
) -> None:
    async for client, _app, _cfg in _make_app_client(tmp_path / "partial_sched.db"):
        headers, _uid = await _setup_owner(client)
        rid = (
            await client.post(
                "/api/v1/routines/presets/evening_wrapup/install",
                headers=headers,
            )
        ).json()["id"]

        # Clearing schedule_time on a scheduled routine must be rejected with 422.
        bad_patch = await client.patch(
            f"/api/v1/routines/{rid}",
            headers=headers,
            json={"schedule_time": None},
        )
        assert bad_patch.status_code == 422

        # Disabling create_task via autonomy level 1 causes partial run (not 500).
        pref_res = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"autonomy_rules": {"create_task": 1}},
        )
        assert pref_res.status_code == 200

        run_res = await client.post(f"/api/v1/routines/{rid}/run", headers=headers, json={})
        assert run_res.status_code == 200, run_res.text
        data = run_res.json()
        assert data["status"] == "partial"
        by_step = {s["step_type"]: s for s in data["step_results"]}
        assert by_step["summarize_tasks"]["status"] == "completed"
        assert by_step["propose_task"]["status"] == "failed"


@pytest.mark.anyio
async def test_routine_holdout_assistant_tool_case_insensitive_name_dry_run_and_missing(
    tmp_path: Path,
) -> None:
    async for client, app, cfg in _make_app_client(tmp_path / "tools_holdout.db"):
        headers, uid = await _setup_owner(client)
        await client.post(
            "/api/v1/routines/presets/evening_wrapup/install",
            headers=headers,
        )

        async with app.state.db_session_factory() as db:
            dry_res = await dispatch_tool_call(
                db,
                uid,
                tool_name="run_routine",
                arguments={"routine": "EVENING WRAP-UP", "dry_run": True},
                settings=cfg,
            )
            assert dry_res.state == "completed"
            assert dry_res.output["proposals_created"] == 0
            assert dry_res.output["requires_user_approval"] is False

            missing_res = await dispatch_tool_call(
                db,
                uid,
                tool_name="run_routine",
                arguments={"routine": "does-not-exist"},
                settings=cfg,
            )
            assert missing_res.state == "failed"
