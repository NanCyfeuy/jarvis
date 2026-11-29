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
from app.models.autonomy import ActionProposal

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
async def test_core_crud_endpoints_require_auth(tmp_path: Path) -> None:
    db_path = tmp_path / "crud_auth.db"
    async for client, _ in _make_client(db_path):
        for path in (
            "/api/v1/tasks",
            "/api/v1/reminders",
            "/api/v1/memories",
            "/api/v1/preferences",
            "/api/v1/dashboard/summary",
        ):
            resp = await client.get(path)
            assert resp.status_code == 401, f"Expected 401 on {path}, got {resp.status_code}"


@pytest.mark.asyncio
async def test_tasks_crud_filters_subtasks_and_delete(tmp_path: Path) -> None:
    db_path = tmp_path / "tasks_crud.db"
    now = datetime.now(UTC)
    overdue_time = (now - timedelta(hours=4)).isoformat()
    soon_time = (now + timedelta(hours=6)).isoformat()
    later_time = (now + timedelta(days=5)).isoformat()

    async for client, _ in _make_client(db_path):
        headers, _ = await _setup_owner(client)

        parent_resp = await client.post(
            "/api/v1/tasks",
            headers=headers,
            json={
                "title": "Submit quarterly report",
                "description": "Finalize numbers",
                "priority": "urgent",
                "due_at": overdue_time,
                "project_tag": "work",
            },
        )
        assert parent_resp.status_code == 201
        parent = parent_resp.json()
        assert parent["status"] == "todo"
        assert parent["priority"] == "urgent"
        assert parent["project_tag"] == "work"

        sub_resp = await client.post(
            "/api/v1/tasks",
            headers=headers,
            json={
                "title": "Verify charts",
                "priority": "high",
                "due_at": soon_time,
                "project_tag": "work",
                "parent_task_id": parent["id"],
            },
        )
        assert sub_resp.status_code == 201
        subtask = sub_resp.json()
        assert subtask["parent_task_id"] == parent["id"]

        done_overdue_resp = await client.post(
            "/api/v1/tasks",
            headers=headers,
            json={
                "title": "Already finished task",
                "status": "done",
                "due_at": overdue_time,
                "project_tag": "personal",
            },
        )
        assert done_overdue_resp.status_code == 201

        later_resp = await client.post(
            "/api/v1/tasks",
            headers=headers,
            json={
                "title": "Future roadmap review",
                "priority": "low",
                "due_at": later_time,
                "project_tag": "jarvis",
            },
        )
        assert later_resp.status_code == 201

        rem_resp = await client.post(
            "/api/v1/reminders",
            headers=headers,
            json={
                "title": "Ping before submitting",
                "remind_at": soon_time,
                "task_id": parent["id"],
            },
        )
        assert rem_resp.status_code == 201
        linked_rem = rem_resp.json()

        overdue_list = await client.get("/api/v1/tasks?overdue_only=true", headers=headers)
        assert overdue_list.status_code == 200
        overdue_ids = [item["id"] for item in overdue_list.json()["items"]]
        assert overdue_ids == [parent["id"]]
        assert overdue_list.json()["total"] == 1

        filtered = await client.get(
            "/api/v1/tasks",
            headers=headers,
            params={
                "priority": "high",
                "project_tag": "work",
                "due_before": (now + timedelta(days=1)).isoformat(),
            },
        )
        assert filtered.status_code == 200
        assert [item["id"] for item in filtered.json()["items"]] == [subtask["id"]]

        detail_resp = await client.get(f"/api/v1/tasks/{parent['id']}", headers=headers)
        assert detail_resp.status_code == 200
        detail = detail_resp.json()
        assert detail["id"] == parent["id"]
        assert [s["id"] for s in detail["subtasks"]] == [subtask["id"]]
        assert [r["id"] for r in detail["reminders"]] == [linked_rem["id"]]

        self_parent = await client.patch(
            f"/api/v1/tasks/{parent['id']}",
            headers=headers,
            json={"parent_task_id": parent["id"]},
        )
        assert self_parent.status_code == 400

        patch_resp = await client.patch(
            f"/api/v1/tasks/{subtask['id']}",
            headers=headers,
            json={"status": "in_progress", "due_at": None},
        )
        assert patch_resp.status_code == 200
        patched = patch_resp.json()
        assert patched["status"] == "in_progress"
        assert patched["due_at"] is None

        del_resp = await client.delete(f"/api/v1/tasks/{parent['id']}", headers=headers)
        assert del_resp.status_code == 204

        missing_resp = await client.get(f"/api/v1/tasks/{parent['id']}", headers=headers)
        assert missing_resp.status_code == 404

        sub_after_del = await client.get(f"/api/v1/tasks/{subtask['id']}", headers=headers)
        assert sub_after_del.status_code == 200
        assert sub_after_del.json()["parent_task_id"] is None


@pytest.mark.asyncio
async def test_reminders_crud_and_upcoming_filter(tmp_path: Path) -> None:
    db_path = tmp_path / "reminders_crud.db"
    now = datetime.now(UTC)

    async for client, _ in _make_client(db_path):
        headers, _ = await _setup_owner(client)

        r1 = await client.post(
            "/api/v1/reminders",
            headers=headers,
            json={
                "title": "Drink water",
                "remind_at": (now + timedelta(hours=2)).isoformat(),
            },
        )
        assert r1.status_code == 201

        r2 = await client.post(
            "/api/v1/reminders",
            headers=headers,
            json={
                "title": "Team standup",
                "remind_at": (now + timedelta(hours=24)).isoformat(),
                "recurrence_rule": "FREQ=DAILY",
            },
        )
        assert r2.status_code == 201

        r3 = await client.post(
            "/api/v1/reminders",
            headers=headers,
            json={
                "title": "Renew domain",
                "remind_at": (now + timedelta(hours=72)).isoformat(),
            },
        )
        assert r3.status_code == 201

        upcoming = await client.get("/api/v1/reminders?upcoming_hours=48", headers=headers)
        assert upcoming.status_code == 200
        upcoming_ids = [item["id"] for item in upcoming.json()["items"]]
        assert upcoming_ids == [r1.json()["id"], r2.json()["id"]]
        assert upcoming.json()["total"] == 2

        patch_resp = await client.patch(
            f"/api/v1/reminders/{r1.json()['id']}",
            headers=headers,
            json={"title": "Drink 500ml water", "status": "dismissed"},
        )
        assert patch_resp.status_code == 200
        assert patch_resp.json()["title"] == "Drink 500ml water"
        assert patch_resp.json()["status"] == "dismissed"

        dismissed = await client.get("/api/v1/reminders?status=dismissed", headers=headers)
        assert dismissed.status_code == 200
        assert [item["id"] for item in dismissed.json()["items"]] == [r1.json()["id"]]

        del_resp = await client.delete(f"/api/v1/reminders/{r3.json()['id']}", headers=headers)
        assert del_resp.status_code == 204
        del_again = await client.delete(f"/api/v1/reminders/{r3.json()['id']}", headers=headers)
        assert del_again.status_code == 404


@pytest.mark.asyncio
async def test_memories_crud_active_toggle_and_keyword_search(tmp_path: Path) -> None:
    db_path = tmp_path / "memories_crud.db"

    async for client, _ in _make_client(db_path):
        headers, _ = await _setup_owner(client)

        m_profile = await client.post(
            "/api/v1/memories",
            headers=headers,
            json={
                "category": "profile",
                "content": "Prefers concise bullet points in Indonesian",
                "tags": ["communication", "style"],
            },
        )
        assert m_profile.status_code == 201
        assert m_profile.json()["is_active"] is True
        assert m_profile.json()["tags"] == ["communication", "style"]

        m_persist = await client.post(
            "/api/v1/memories",
            headers=headers,
            json={
                "category": "persistent",
                "content": "Drinks double Espresso every morning",
                "tags": ["coffee", "routine"],
            },
        )
        assert m_persist.status_code == 201

        m_ctx = await client.post(
            "/api/v1/memories",
            headers=headers,
            json={
                "category": "contextual",
                "content": "Preparing for Phase 1 launch this week",
                "tags": ["launch"],
            },
        )
        assert m_ctx.status_code == 201

        by_cat = await client.get("/api/v1/memories?category=persistent", headers=headers)
        assert by_cat.status_code == 200
        assert [item["id"] for item in by_cat.json()["items"]] == [m_persist.json()["id"]]

        by_content = await client.get("/api/v1/memories?q=espresso", headers=headers)
        assert by_content.status_code == 200
        assert [item["id"] for item in by_content.json()["items"]] == [m_persist.json()["id"]]

        by_tag = await client.get("/api/v1/memories?q=COFFEE", headers=headers)
        assert by_tag.status_code == 200
        assert [item["id"] for item in by_tag.json()["items"]] == [m_persist.json()["id"]]

        toggle = await client.patch(
            f"/api/v1/memories/{m_persist.json()['id']}",
            headers=headers,
            json={"is_active": False, "tags": ["coffee"]},
        )
        assert toggle.status_code == 200
        assert toggle.json()["is_active"] is False
        assert toggle.json()["tags"] == ["coffee"]

        active_only = await client.get("/api/v1/memories?is_active=true", headers=headers)
        assert active_only.status_code == 200
        active_ids = {item["id"] for item in active_only.json()["items"]}
        assert m_persist.json()["id"] not in active_ids
        assert active_ids == {m_profile.json()["id"], m_ctx.json()["id"]}

        del_resp = await client.delete(f"/api/v1/memories/{m_ctx.json()['id']}", headers=headers)
        assert del_resp.status_code == 204
        all_after = await client.get("/api/v1/memories", headers=headers)
        assert all_after.json()["total"] == 2


@pytest.mark.asyncio
async def test_preferences_default_and_partial_merge(tmp_path: Path) -> None:
    db_path = tmp_path / "preferences.db"

    async for client, _ in _make_client(db_path):
        headers, _ = await _setup_owner(client)

        get_resp = await client.get("/api/v1/preferences", headers=headers)
        assert get_resp.status_code == 200
        pref = get_resp.json()
        assert pref["timezone"] == "UTC"
        assert pref["language"] == "en"
        assert pref["proactivity_level"] == "balanced"
        assert pref["autonomy_rules"]["create_task"] == 4
        assert pref["autonomy_rules"]["delete_task"] == 3

        bad_level = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"autonomy_rules": {"create_task": 9}},
        )
        assert bad_level.status_code == 422

        patch_resp = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={
                "timezone": "Asia/Makassar",
                "language": "id",
                "proactivity_level": "quiet",
                "autonomy_rules": {"create_task": 3},
                "quiet_hours": {"start": "22:00", "end": "07:00"},
            },
        )
        assert patch_resp.status_code == 200
        updated = patch_resp.json()
        assert updated["timezone"] == "Asia/Makassar"
        assert updated["language"] == "id"
        assert updated["proactivity_level"] == "quiet"
        assert updated["autonomy_rules"]["create_task"] == 3
        assert updated["autonomy_rules"]["delete_task"] == 3
        assert updated["quiet_hours"] == {"start": "22:00", "end": "07:00"}

        second_get = await client.get("/api/v1/preferences", headers=headers)
        assert second_get.status_code == 200
        assert second_get.json()["autonomy_rules"]["create_task"] == 3


@pytest.mark.asyncio
async def test_dashboard_summary_and_user_isolation(tmp_path: Path) -> None:
    db_path = tmp_path / "dashboard_isolation.db"
    now = datetime.now(UTC)
    start_of_today = now.replace(hour=0, minute=0, second=0, microsecond=0)
    due_overdue = (start_of_today - timedelta(hours=2)).isoformat()
    due_today = (start_of_today + timedelta(hours=23, minutes=59, seconds=30)).isoformat()

    async for client, cfg in _make_client(db_path, allow_signup=True):
        owner_headers, owner_id = await _setup_owner(client)
        user2_headers, user2_id = await _register_user(client, "user2@example.com", "user2")

        overdue_task = (
            await client.post(
                "/api/v1/tasks",
                headers=owner_headers,
                json={"title": "Overdue invoice", "due_at": due_overdue},
            )
        ).json()
        today_task = (
            await client.post(
                "/api/v1/tasks",
                headers=owner_headers,
                json={"title": "Ship core CRUD", "due_at": due_today},
            )
        ).json()
        await client.post(
            "/api/v1/tasks",
            headers=owner_headers,
            json={"title": "Completed today", "status": "done", "due_at": due_today},
        )

        rem_soon = (
            await client.post(
                "/api/v1/reminders",
                headers=owner_headers,
                json={
                    "title": "Check build in 6h",
                    "remind_at": (now + timedelta(hours=6)).isoformat(),
                },
            )
        ).json()
        await client.post(
            "/api/v1/reminders",
            headers=owner_headers,
            json={
                "title": "Far future reminder",
                "remind_at": (now + timedelta(hours=72)).isoformat(),
            },
        )
        rem_dismissed = (
            await client.post(
                "/api/v1/reminders",
                headers=owner_headers,
                json={
                    "title": "Dismissed reminder",
                    "remind_at": (now + timedelta(hours=3)).isoformat(),
                },
            )
        ).json()
        await client.patch(
            f"/api/v1/reminders/{rem_dismissed['id']}",
            headers=owner_headers,
            json={"status": "dismissed"},
        )

        mem_active = (
            await client.post(
                "/api/v1/memories",
                headers=owner_headers,
                json={"category": "profile", "content": "Active memory 1"},
            )
        ).json()
        await client.post(
            "/api/v1/memories",
            headers=owner_headers,
            json={"category": "persistent", "content": "Active memory 2"},
        )
        await client.post(
            "/api/v1/memories",
            headers=owner_headers,
            json={"category": "contextual", "content": "Inactive memory", "is_active": False},
        )

        engine = build_engine(cfg)
        try:
            session_factory = build_session_factory(engine)
            async with session_factory() as session:
                session.add_all(
                    [
                        ActionProposal(
                            user_id=owner_id,
                            action_type="delete_task",
                            risk_level="high",
                            status="pending",
                            payload_json={"task_id": overdue_task["id"]},
                        ),
                        ActionProposal(
                            user_id=owner_id,
                            action_type="create_task",
                            risk_level="low",
                            status="executed",
                            payload_json={"title": "Done action"},
                        ),
                        ActionProposal(
                            user_id=user2_id,
                            action_type="delete_memory",
                            risk_level="high",
                            status="pending",
                            payload_json={},
                        ),
                    ]
                )
                await session.commit()
        finally:
            await engine.dispose()

        owner_dash = await client.get("/api/v1/dashboard/summary", headers=owner_headers)
        assert owner_dash.status_code == 200
        dash = owner_dash.json()
        assert [t["id"] for t in dash["today_tasks"]] == [today_task["id"]]
        assert dash["overdue_count"] == 1
        assert [r["id"] for r in dash["upcoming_reminders"]] == [rem_soon["id"]]
        assert dash["pending_approvals_count"] == 1
        assert dash["active_memories_count"] == 2

        assert (
            await client.get(f"/api/v1/tasks/{today_task['id']}", headers=user2_headers)
        ).status_code == 404
        assert (
            await client.patch(
                f"/api/v1/tasks/{today_task['id']}",
                headers=user2_headers,
                json={"title": "Hijacked"},
            )
        ).status_code == 404
        assert (
            await client.delete(f"/api/v1/tasks/{today_task['id']}", headers=user2_headers)
        ).status_code == 404
        assert (
            await client.post(
                "/api/v1/reminders",
                headers=user2_headers,
                json={
                    "title": "Cross-user link",
                    "remind_at": (now + timedelta(hours=4)).isoformat(),
                    "task_id": today_task["id"],
                },
            )
        ).status_code == 404
        assert (
            await client.patch(
                f"/api/v1/reminders/{rem_soon['id']}",
                headers=user2_headers,
                json={"status": "dismissed"},
            )
        ).status_code == 404
        assert (
            await client.delete(f"/api/v1/reminders/{rem_soon['id']}", headers=user2_headers)
        ).status_code == 404
        assert (
            await client.patch(
                f"/api/v1/memories/{mem_active['id']}",
                headers=user2_headers,
                json={"is_active": False},
            )
        ).status_code == 404
        assert (
            await client.delete(f"/api/v1/memories/{mem_active['id']}", headers=user2_headers)
        ).status_code == 404

        user2_dash = await client.get("/api/v1/dashboard/summary", headers=user2_headers)
        assert user2_dash.status_code == 200
        u2 = user2_dash.json()
        assert u2["today_tasks"] == []
        assert u2["overdue_count"] == 0
        assert u2["upcoming_reminders"] == []
        assert u2["pending_approvals_count"] == 1
        assert u2["active_memories_count"] == 0
