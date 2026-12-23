"""Acceptance tests for Server-Side Routine Scheduler (R50)."""

import asyncio
from datetime import UTC, datetime, timedelta
from pathlib import Path

import pytest

from app.core.config import Settings
from app.main import create_app
from app.services.routine_scheduler import (
    is_routine_due,
    routine_scheduler_loop,
    run_due_scheduled_routines,
)
from tests.test_routines import _make_app_client, _run_alembic, _setup_owner


@pytest.mark.anyio
async def test_scheduler_runs_due_routine_in_user_timezone_and_is_idempotent(
    tmp_path: Path,
) -> None:
    async for client, app, cfg in _make_app_client(tmp_path / "sched_tz.db"):
        headers, _uid = await _setup_owner(client)
        # Set user timezone to Asia/Jakarta (UTC+7) and quiet hours 22:00-07:00.
        pref = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={
                "timezone": "Asia/Jakarta",
                "quiet_hours": {"enabled": True, "start": "22:00", "end": "07:00"},
            },
        )
        assert pref.status_code == 200

        # Morning Kickoff is 08:00 Mon-Fri (days 0..4).
        installed = (
            await client.post(
                "/api/v1/routines/presets/morning_kickoff/install",
                headers=headers,
            )
        ).json()
        rid = installed["id"]

        # Wednesday 2026-12-23 08:05 WIB = 01:05 UTC (weekday=2, inside 15-min window).
        wed_0805_wib = datetime(2026, 12, 23, 1, 5, tzinfo=UTC)
        async with app.state.db_session_factory() as db:
            runs_1 = await run_due_scheduled_routines(db, cfg, now_utc=wed_0805_wib)
            assert len(runs_1) == 1
            assert runs_1[0].routine_id == rid
            assert runs_1[0].triggered_by == "schedule"
            assert runs_1[0].status == "completed"

            # Second tick 3 minutes later MUST NOT double-fire (same-day idempotency).
            runs_2 = await run_due_scheduled_routines(
                db, cfg, now_utc=wed_0805_wib + timedelta(minutes=3)
            )
            assert runs_2 == []

        # Verify audit log recorded triggered_by="schedule".
        logs = (await client.get("/api/v1/audit-logs", headers=headers)).json()["items"]
        assert any(
            log["action_type"] == "run_routine"
            and log["target_id"] == rid
            and log["details"].get("triggered_by") == "schedule"
            for log in logs
        )


@pytest.mark.anyio
async def test_scheduler_respects_weekday_window_and_earlier_manual_run(
    tmp_path: Path,
) -> None:
    async for client, app, cfg in _make_app_client(tmp_path / "sched_days.db"):
        headers, _uid = await _setup_owner(client)
        await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={
                "timezone": "UTC",
                "quiet_hours": {"enabled": False, "start": "22:00", "end": "07:00"},
            },
        )
        # Morning Kickoff is 08:00 Mon-Fri.
        rid = (
            await client.post(
                "/api/v1/routines/presets/morning_kickoff/install",
                headers=headers,
            )
        ).json()["id"]

        async with app.state.db_session_factory() as db:
            # 1) Before schedule (07:59 UTC Wed) -> not due.
            assert (
                await run_due_scheduled_routines(
                    db, cfg, now_utc=datetime(2026, 12, 23, 7, 59, tzinfo=UTC)
                )
                == []
            )
            # 2) Past window (08:20 UTC Wed, >15 min late) -> not due.
            assert (
                await run_due_scheduled_routines(
                    db, cfg, now_utc=datetime(2026, 12, 23, 8, 20, tzinfo=UTC)
                )
                == []
            )
            # 3) Saturday 2026-12-26 08:02 UTC (weekday=5 not in [0..4]) -> not due.
            assert (
                await run_due_scheduled_routines(
                    db, cfg, now_utc=datetime(2026, 12, 26, 8, 2, tzinfo=UTC)
                )
                == []
            )

        # 4) Manual run at 06:00 UTC does NOT block scheduled 08:00 UTC run later that day.
        from app.services.routine import execute_routine

        async with app.state.db_session_factory() as db:
            await execute_routine(
                db,
                _uid,
                rid,
                cfg,
                triggered_by="manual",
                run_at_utc=datetime(2026, 12, 23, 6, 0, tzinfo=UTC),
            )
            due_runs = await run_due_scheduled_routines(
                db, cfg, now_utc=datetime(2026, 12, 23, 8, 1, tzinfo=UTC)
            )
            assert len(due_runs) == 1
            assert due_runs[0].triggered_by == "schedule"


@pytest.mark.anyio
async def test_scheduler_respects_quiet_hours_disabled_and_manual_routines(
    tmp_path: Path,
) -> None:
    async for client, app, cfg in _make_app_client(tmp_path / "sched_guards.db"):
        headers, _uid = await _setup_owner(client)
        await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={
                "timezone": "UTC",
                "quiet_hours": {"enabled": True, "start": "22:00", "end": "07:00"},
            },
        )

        # 1) Routine scheduled at 23:00 (inside quiet hours) -> suppressed.
        r_quiet = (
            await client.post(
                "/api/v1/routines",
                headers=headers,
                json={
                    "name": "Late Night Routine",
                    "trigger_type": "schedule",
                    "schedule_time": "23:00",
                    "steps": [{"step_type": "summarize_tasks", "config": {}}],
                },
            )
        ).json()
        # 2) Disabled routine at 10:00 -> skipped.
        await client.post(
            "/api/v1/routines",
            headers=headers,
            json={
                "name": "Disabled Routine",
                "trigger_type": "schedule",
                "schedule_time": "10:00",
                "is_enabled": False,
                "steps": [{"step_type": "summarize_tasks", "config": {}}],
            },
        )
        # 3) Manual routine -> never auto-triggered.
        await client.post(
            "/api/v1/routines",
            headers=headers,
            json={
                "name": "Manual Routine",
                "trigger_type": "manual",
                "steps": [{"step_type": "summarize_tasks", "config": {}}],
            },
        )

        async with app.state.db_session_factory() as db:
            assert (
                await run_due_scheduled_routines(
                    db, cfg, now_utc=datetime(2026, 12, 23, 23, 2, tzinfo=UTC)
                )
                == []
            )
            assert (
                await run_due_scheduled_routines(
                    db, cfg, now_utc=datetime(2026, 12, 23, 10, 2, tzinfo=UTC)
                )
                == []
            )

        # Turning quiet_hours off allows the 23:00 routine to fire.
        await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"quiet_hours": {"enabled": False, "start": "22:00", "end": "07:00"}},
        )
        async with app.state.db_session_factory() as db:
            runs = await run_due_scheduled_routines(
                db, cfg, now_utc=datetime(2026, 12, 23, 23, 2, tzinfo=UTC)
            )
            assert len(runs) == 1
            assert runs[0].routine_id == r_quiet["id"]


@pytest.mark.anyio
async def test_scheduler_multi_user_isolation_and_run_due_http_endpoint(
    tmp_path: Path,
) -> None:
    async for client, _app, _cfg in _make_app_client(
        tmp_path / "sched_iso.db", allow_signup=True
    ):
        headers_a, _uid_a = await _setup_owner(client)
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

        # Disable quiet hours for both users and schedule both at current UTC HH:MM.
        now_utc = datetime.now(UTC)
        hhmm = now_utc.strftime("%H:%M")
        for h in (headers_a, headers_b):
            await client.patch(
                "/api/v1/preferences",
                headers=h,
                json={
                    "timezone": "UTC",
                    "quiet_hours": {"enabled": False, "start": "22:00", "end": "07:00"},
                },
            )
            created = await client.post(
                "/api/v1/routines",
                headers=h,
                json={
                    "name": "Now Routine",
                    "trigger_type": "schedule",
                    "schedule_time": hhmm,
                    "steps": [{"step_type": "summarize_tasks", "config": {}}],
                },
            )
            assert created.status_code == 201

        # User A calls POST /api/v1/routines/run-due -> runs ONLY User A's routine.
        resp_a = await client.post("/api/v1/routines/run-due", headers=headers_a)
        assert resp_a.status_code == 200, resp_a.text
        data_a = resp_a.json()
        assert data_a["total"] == 1
        assert data_a["items"][0]["triggered_by"] == "schedule"

        # User B's routine has NOT run yet; User B can trigger their own.
        routines_b = (await client.get("/api/v1/routines", headers=headers_b)).json()
        assert routines_b["items"][0]["last_run_at"] is None

        resp_b = await client.post("/api/v1/routines/run-due", headers=headers_b)
        assert resp_b.status_code == 200, resp_b.text
        assert resp_b.json()["total"] == 1


@pytest.mark.anyio
async def test_scheduler_loop_starts_and_shuts_down_cleanly_in_lifespan(
    tmp_path: Path,
) -> None:
    from cryptography.fernet import Fernet

    db_path = tmp_path / "sched_lifespan.db"
    up = _run_alembic(db_path, "upgrade", "head")
    assert up.returncode == 0, up.stderr

    cfg = Settings(
        jarvis_env="development",
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="sched-lifespan-jwt-secret-min-32-chars!",
        jarvis_encryption_key=Fernet.generate_key().decode("utf-8"),
        jarvis_routine_scheduler_enabled=True,
        jarvis_routine_scheduler_poll_seconds=5,
    )
    app = create_app(cfg)
    async with app.router.lifespan_context(app):
        task = getattr(app.state, "routine_scheduler_task", None)
        assert task is not None
        assert not task.done()
        await asyncio.sleep(0.05)
    # After lifespan exit, scheduler task must be stopped/done cleanly.
    assert task.done()


@pytest.mark.anyio
async def test_scheduler_loop_handles_stop_event_immediately() -> None:
    stop_event = asyncio.Event()
    stop_event.set()
    cfg = Settings(
        jarvis_env="test",
        jarvis_routine_scheduler_poll_seconds=60,
    )
    # Passing None session_factory proves loop exits cleanly without polling when stop_event set.
    await asyncio.wait_for(
        routine_scheduler_loop(None, cfg, stop_event),  # type: ignore[arg-type]
        timeout=2.0,
    )
    assert is_routine_due is not None


@pytest.mark.anyio
async def test_scheduler_holdout_next_day_fires_again_and_error_isolation_continues(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    from app.services import routine_scheduler as sched_mod

    async for client, app, cfg in _make_app_client(tmp_path / "sched_holdout.db"):
        headers, _uid = await _setup_owner(client)
        await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={
                "timezone": "UTC",
                "quiet_hours": {"enabled": False, "start": "22:00", "end": "07:00"},
            },
        )
        r1 = (
            await client.post(
                "/api/v1/routines",
                headers=headers,
                json={
                    "name": "Routine One",
                    "trigger_type": "schedule",
                    "schedule_time": "08:00",
                    "steps": [{"step_type": "summarize_tasks", "config": {}}],
                },
            )
        ).json()
        r2 = (
            await client.post(
                "/api/v1/routines",
                headers=headers,
                json={
                    "name": "Routine Two",
                    "trigger_type": "schedule",
                    "schedule_time": "08:00",
                    "steps": [{"step_type": "summarize_tasks", "config": {}}],
                },
            )
        ).json()

        day1 = datetime(2026, 12, 23, 8, 2, tzinfo=UTC)
        day2 = datetime(2026, 12, 24, 8, 2, tzinfo=UTC)

        # Day 1: both fire once, then next day both fire again.
        async with app.state.db_session_factory() as db:
            runs_d1 = await run_due_scheduled_routines(db, cfg, now_utc=day1)
            assert {r.routine_id for r in runs_d1} == {r1["id"], r2["id"]}

            # Simulate Routine One throwing unexpected error on Day 2: Routine Two must still run.
            real_execute = sched_mod.execute_routine
            failing_id = r1["id"]

            async def _flaky_execute(
                db_s,
                uid_s,
                rid_s,
                s_cfg,
                *,
                _fail_id=failing_id,
                _orig=real_execute,
                **kwargs,
            ):
                if rid_s == _fail_id:
                    raise RuntimeError("Simulated crash on r1")
                return await _orig(db_s, uid_s, rid_s, s_cfg, **kwargs)

            monkeypatch.setattr(sched_mod, "execute_routine", _flaky_execute)
            runs_d2 = await run_due_scheduled_routines(db, cfg, now_utc=day2)
            assert [r.routine_id for r in runs_d2] == [r2["id"]]


@pytest.mark.anyio
async def test_scheduler_holdout_disabled_in_settings_does_not_start_task(
    tmp_path: Path,
) -> None:
    from cryptography.fernet import Fernet

    db_path = tmp_path / "sched_disabled_cfg.db"
    up = _run_alembic(db_path, "upgrade", "head")
    assert up.returncode == 0, up.stderr

    cfg = Settings(
        jarvis_env="development",
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="sched-disabled-jwt-secret-min-32-chars!",
        jarvis_encryption_key=Fernet.generate_key().decode("utf-8"),
        jarvis_routine_scheduler_enabled=False,
    )
    app = create_app(cfg)
    async with app.router.lifespan_context(app):
        assert getattr(app.state, "routine_scheduler_task", None) is None
