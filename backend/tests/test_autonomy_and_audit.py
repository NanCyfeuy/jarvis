import os
import subprocess
import sys
from collections.abc import AsyncGenerator
from datetime import UTC, datetime, timedelta
from pathlib import Path

import pytest
from cryptography.fernet import Fernet
from httpx import ASGITransport, AsyncClient

from app.core.config import Settings
from app.core.database import build_engine, build_session_factory
from app.main import create_app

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
    _run_alembic_upgrade(db_path)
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
            "password": "UserPassword123!",
        },
    )
    assert resp.status_code == 201
    data = resp.json()
    return {"Authorization": f"Bearer {data['access_token']}"}, data["user"]["id"]


@pytest.mark.asyncio
async def test_actions_and_audit_endpoints_require_auth(tmp_path: Path) -> None:
    db_path = tmp_path / "autonomy_auth.db"
    async for client, _ in _make_client(db_path):
        assert (await client.get("/api/v1/actions")).status_code == 401
        assert (await client.get("/api/v1/audit-logs")).status_code == 401
        assert (await client.post("/api/v1/actions/missing/approve")).status_code == 401
        assert (await client.post("/api/v1/actions/missing/reject")).status_code == 401
        assert (await client.post("/api/v1/actions/missing/undo")).status_code == 401


@pytest.mark.asyncio
async def test_level4_create_and_update_task_execute_and_undo_idempotently(
    tmp_path: Path,
) -> None:
    from app.services.autonomy import propose_or_execute_action

    db_path = tmp_path / "autonomy_l4.db"
    async for client, cfg in _make_client(db_path):
        headers, owner_id = await _setup_owner(client)

        engine = build_engine(cfg)
        try:
            session_factory = build_session_factory(engine)
            async with session_factory() as session:
                create_prop = await propose_or_execute_action(
                    session,
                    owner_id,
                    action_type="create_task",
                    payload={
                        "title": "Buy milk",
                        "priority": "high",
                        "user_id": "forged-attacker-id",
                    },
                )
        finally:
            await engine.dispose()

        assert create_prop.status == "executed"
        assert create_prop.can_undo is True
        assert create_prop.user_id == owner_id
        assert create_prop.result is not None
        task_id = create_prop.result["task_id"]

        fetched = await client.get(f"/api/v1/tasks/{task_id}", headers=headers)
        assert fetched.status_code == 200
        assert fetched.json()["title"] == "Buy milk"
        assert fetched.json()["user_id"] == owner_id

        engine = build_engine(cfg)
        try:
            session_factory = build_session_factory(engine)
            async with session_factory() as session:
                update_prop = await propose_or_execute_action(
                    session,
                    owner_id,
                    action_type="update_task",
                    payload={
                        "task_id": task_id,
                        "title": "Buy oat milk",
                        "status": "done",
                    },
                )
        finally:
            await engine.dispose()

        assert update_prop.status == "executed"
        assert update_prop.can_undo is True
        after_update = await client.get(f"/api/v1/tasks/{task_id}", headers=headers)
        assert after_update.json()["title"] == "Buy oat milk"
        assert after_update.json()["status"] == "done"

        undo_update = await client.post(
            f"/api/v1/actions/{update_prop.id}/undo",
            headers=headers,
        )
        assert undo_update.status_code == 200
        assert undo_update.json()["status"] == "undone"
        after_undo_update = await client.get(f"/api/v1/tasks/{task_id}", headers=headers)
        assert after_undo_update.json()["title"] == "Buy milk"
        assert after_undo_update.json()["status"] == "todo"

        undo_create = await client.post(
            f"/api/v1/actions/{create_prop.id}/undo",
            headers=headers,
        )
        assert undo_create.status_code == 200
        assert undo_create.json()["status"] == "undone"
        assert (await client.get(f"/api/v1/tasks/{task_id}", headers=headers)).status_code == 404

        undo_again = await client.post(
            f"/api/v1/actions/{create_prop.id}/undo",
            headers=headers,
        )
        assert undo_again.status_code == 200
        assert undo_again.json()["status"] == "undone"


@pytest.mark.asyncio
async def test_level3_delete_and_breakdown_require_approval_and_support_override(
    tmp_path: Path,
) -> None:
    from app.services.autonomy import propose_or_execute_action

    db_path = tmp_path / "autonomy_l3.db"
    async for client, cfg in _make_client(db_path):
        headers, owner_id = await _setup_owner(client)

        task = (
            await client.post(
                "/api/v1/tasks",
                headers=headers,
                json={"title": "Delete me carefully"},
            )
        ).json()

        engine = build_engine(cfg)
        try:
            session_factory = build_session_factory(engine)
            async with session_factory() as session:
                del_prop = await propose_or_execute_action(
                    session,
                    owner_id,
                    action_type="delete_task",
                    payload={"task_id": task["id"], "reason": "Duplicate item"},
                )
        finally:
            await engine.dispose()

        assert del_prop.status == "pending"
        assert del_prop.can_undo is False
        assert (await client.get(f"/api/v1/tasks/{task['id']}", headers=headers)).status_code == 200

        dash = await client.get("/api/v1/dashboard/summary", headers=headers)
        assert dash.json()["pending_approvals_count"] == 1

        pending_list = await client.get("/api/v1/actions?status=pending", headers=headers)
        assert pending_list.status_code == 200
        assert [p["id"] for p in pending_list.json()["items"]] == [del_prop.id]

        approve_del = await client.post(
            f"/api/v1/actions/{del_prop.id}/approve",
            headers=headers,
        )
        assert approve_del.status_code == 200
        assert approve_del.json()["status"] == "executed"
        assert (await client.get(f"/api/v1/tasks/{task['id']}", headers=headers)).status_code == 404

        approve_again = await client.post(
            f"/api/v1/actions/{del_prop.id}/approve",
            headers=headers,
        )
        assert approve_again.status_code == 409

        engine = build_engine(cfg)
        try:
            session_factory = build_session_factory(engine)
            async with session_factory() as session:
                breakdown_prop = await propose_or_execute_action(
                    session,
                    owner_id,
                    action_type="propose_task_breakdown",
                    payload={
                        "project_title": "launch",
                        "tasks": [{"title": "Draft 1"}, {"title": "Draft 2"}],
                    },
                )
        finally:
            await engine.dispose()

        assert breakdown_prop.status == "pending"
        approve_bd = await client.post(
            f"/api/v1/actions/{breakdown_prop.id}/approve",
            headers=headers,
            json={
                "payload_override": {
                    "tasks": [
                        {"title": "Milestone Alpha", "priority": "high"},
                        {"title": "Milestone Beta", "priority": "medium"},
                    ]
                }
            },
        )
        assert approve_bd.status_code == 200
        bd_body = approve_bd.json()
        assert bd_body["status"] == "executed"
        assert len(bd_body["result"]["created_task_ids"]) == 2

        tasks_after = await client.get("/api/v1/tasks", headers=headers)
        titles = {t["title"] for t in tasks_after.json()["items"]}
        assert titles == {"Milestone Alpha", "Milestone Beta"}

        undo_bd = await client.post(
            f"/api/v1/actions/{breakdown_prop.id}/undo",
            headers=headers,
        )
        assert undo_bd.status_code == 200
        tasks_after_undo = await client.get("/api/v1/tasks", headers=headers)
        assert tasks_after_undo.json()["total"] == 0


@pytest.mark.asyncio
async def test_reject_implicit_memory_and_preference_autonomy_override(
    tmp_path: Path,
) -> None:
    from app.services.autonomy import propose_or_execute_action

    db_path = tmp_path / "autonomy_reject_pref.db"
    async for client, cfg in _make_client(db_path):
        headers, owner_id = await _setup_owner(client)

        engine = build_engine(cfg)
        try:
            session_factory = build_session_factory(engine)
            async with session_factory() as session:
                implicit_mem = await propose_or_execute_action(
                    session,
                    owner_id,
                    action_type="save_memory",
                    payload={
                        "category": "persistent",
                        "content": "Dislikes morning calls",
                        "tags": ["schedule"],
                        "explicit": False,
                    },
                )
        finally:
            await engine.dispose()

        assert implicit_mem.status == "pending"
        rej = await client.post(
            f"/api/v1/actions/{implicit_mem.id}/reject",
            headers=headers,
            json={"reason": "Not always true"},
        )
        assert rej.status_code == 200
        assert rej.json()["status"] == "rejected"
        assert (
            await client.post(f"/api/v1/actions/{implicit_mem.id}/reject", headers=headers)
        ).status_code == 409
        assert (await client.get("/api/v1/memories", headers=headers)).json()["total"] == 0

        pref_resp = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"autonomy_rules": {"create_task": 3}},
        )
        assert pref_resp.status_code == 200

        engine = build_engine(cfg)
        try:
            session_factory = build_session_factory(engine)
            async with session_factory() as session:
                gated_create = await propose_or_execute_action(
                    session,
                    owner_id,
                    action_type="create_task",
                    payload={"title": "Must wait for approval"},
                )
        finally:
            await engine.dispose()

        assert gated_create.status == "pending"
        assert (await client.get("/api/v1/tasks", headers=headers)).json()["total"] == 0


@pytest.mark.asyncio
async def test_audit_logs_recorded_for_crud_and_autonomy_with_pagination(
    tmp_path: Path,
) -> None:
    from app.services.autonomy import propose_or_execute_action

    db_path = tmp_path / "autonomy_audit.db"
    now = datetime.now(UTC)

    async for client, cfg in _make_client(db_path):
        headers, owner_id = await _setup_owner(client)

        mem = (
            await client.post(
                "/api/v1/memories",
                headers=headers,
                json={"category": "profile", "content": "Timezone WITA"},
            )
        ).json()
        await client.patch(
            f"/api/v1/memories/{mem['id']}",
            headers=headers,
            json={"is_active": False},
        )
        await client.delete(f"/api/v1/memories/{mem['id']}", headers=headers)

        engine = build_engine(cfg)
        try:
            session_factory = build_session_factory(engine)
            async with session_factory() as session:
                rem_prop = await propose_or_execute_action(
                    session,
                    owner_id,
                    action_type="create_reminder",
                    payload={
                        "title": "Stretch break",
                        "remind_at": (now + timedelta(hours=1)).isoformat(),
                    },
                )
        finally:
            await engine.dispose()

        assert rem_prop.status == "executed"
        undo_rem = await client.post(
            f"/api/v1/actions/{rem_prop.id}/undo",
            headers=headers,
        )
        assert undo_rem.status_code == 200

        page1 = await client.get("/api/v1/audit-logs?limit=2&offset=0", headers=headers)
        assert page1.status_code == 200
        p1 = page1.json()
        assert len(p1["items"]) == 2
        assert p1["total"] >= 5
        assert p1["limit"] == 2
        assert p1["offset"] == 0

        all_logs = await client.get("/api/v1/audit-logs?limit=50&offset=0", headers=headers)
        action_types = {entry["action_type"] for entry in all_logs.json()["items"]}
        assert {
            "create_memory",
            "update_memory",
            "delete_memory",
            "create_reminder",
            "undo:create_reminder",
        }.issubset(action_types)


@pytest.mark.asyncio
async def test_actions_and_audit_logs_user_isolation(tmp_path: Path) -> None:
    from app.services.autonomy import propose_or_execute_action

    db_path = tmp_path / "autonomy_isolation.db"
    async for client, cfg in _make_client(db_path, allow_signup=True):
        owner_headers, owner_id = await _setup_owner(client)
        user2_headers, _ = await _register_user(client, "user2@example.com", "user2")

        task = (
            await client.post(
                "/api/v1/tasks",
                headers=owner_headers,
                json={"title": "Private owner task"},
            )
        ).json()

        engine = build_engine(cfg)
        try:
            session_factory = build_session_factory(engine)
            async with session_factory() as session:
                owner_prop = await propose_or_execute_action(
                    session,
                    owner_id,
                    action_type="delete_task",
                    payload={"task_id": task["id"], "reason": "Cleanup"},
                )
        finally:
            await engine.dispose()

        assert (await client.get("/api/v1/actions", headers=user2_headers)).json()["total"] == 0
        assert (await client.get("/api/v1/audit-logs", headers=user2_headers)).json()["total"] == 0
        assert (
            await client.post(f"/api/v1/actions/{owner_prop.id}/approve", headers=user2_headers)
        ).status_code == 404
        assert (
            await client.post(f"/api/v1/actions/{owner_prop.id}/reject", headers=user2_headers)
        ).status_code == 404
        assert (
            await client.post(f"/api/v1/actions/{owner_prop.id}/undo", headers=user2_headers)
        ).status_code == 404
