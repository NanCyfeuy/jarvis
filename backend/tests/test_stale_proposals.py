"""A proposal that no longer matters is closed with its reason, and nothing is carried out."""

from datetime import UTC, date, datetime, timedelta
from pathlib import Path
from typing import Any

import pytest
from httpx import AsyncClient

from app.core.database import build_engine, build_session_factory
from app.models.autonomy import ActionProposal
from app.services.context_builder import build_chat_messages
from tests.test_memory_retrieval import _make_client, _register_user, _setup_owner


def _at(**delta: float) -> str:
    return (datetime.now(UTC) + timedelta(**delta)).isoformat()


async def _add(
    cfg: Any,
    uid: str,
    action_type: str,
    payload: dict[str, Any],
    *,
    age: timedelta = timedelta(minutes=5),
    status: str = "pending",
    conversation_id: str | None = None,
) -> str:
    """A stored proposal, written directly so that it can be old or about what is not there."""
    engine = build_engine(cfg, create_dir=False)
    try:
        async with build_session_factory(engine)() as db:
            row = ActionProposal(
                user_id=uid,
                conversation_id=conversation_id,
                action_type=action_type,
                risk_level="low",
                payload_json=payload,
                status=status,
                created_at=datetime.now(UTC) - age,
            )
            db.add(row)
            await db.commit()
            return row.id
    finally:
        await engine.dispose()


async def _all(client: AsyncClient, headers: dict[str, str]) -> dict[str, Any]:
    reply = await client.get("/api/v1/actions", headers=headers)
    assert reply.status_code == 200
    return {item["id"]: item for item in reply.json()["items"]}


def _reason(item: dict[str, Any]) -> str | None:
    return None if item["status"] == "pending" else item["result"]["reason"]


async def _made(client: AsyncClient, headers: dict[str, str], path: str, body: Any) -> str:
    reply = await client.post(f"/api/v1/{path}", headers=headers, json=body)
    assert reply.status_code in (200, 201), reply.text
    return reply.json()["id"]


@pytest.mark.anyio
async def test_old_and_past_ones_expire(tmp_path: Path) -> None:
    async for client, cfg in _make_client(tmp_path / "expired.db"):
        headers, uid = await _setup_owner(client)
        yesterday = date.today() - timedelta(days=1)
        waited = timedelta(days=2)
        over = [
            await _add(cfg, uid, "create_task", {"title": "Old"}, age=timedelta(days=4)),
            await _add(
                cfg,
                uid,
                "create_reminder",
                {"title": "A", "remind_at": _at(hours=-2)},
                age=waited,
            ),
            await _add(
                cfg,
                uid,
                "create_calendar_event",
                {"summary": "B", "start": _at(hours=-3), "end": _at(hours=-2)},
                age=waited,
            ),
            await _add(
                cfg,
                uid,
                "add_events",
                {"events": [{"title": "C", "day": str(yesterday)}]},
                age=timedelta(days=2, hours=23),
            ),
        ]
        stays = [
            # Past already when it was asked for.
            await _add(cfg, uid, "create_reminder", {"title": "G", "remind_at": _at(days=-9)}),
            await _add(cfg, uid, "create_task", {"title": "Recent"}, age=timedelta(days=2)),
            await _add(cfg, uid, "create_task", {"title": "Late", "due_at": _at(days=-9)}),
            await _add(cfg, uid, "create_reminder", {"title": "D", "remind_at": _at(minutes=-30)}),
            await _add(
                cfg,
                uid,
                "create_reminder",
                {"title": "E", "remind_at": _at(hours=-2), "recurrence_rule": "FREQ=DAILY"},
            ),
            await _add(
                cfg,
                uid,
                "record_transaction",
                {"amount": 5, "type": "expense", "occurred_at": _at(days=-30)},
            ),
            await _add(
                cfg,
                uid,
                "add_events",
                {"events": [{"title": "F", "day": str(yesterday), "repeat": "weekly"}]},
            ),
        ]
        listed = await _all(client, headers)
        assert [_reason(listed[i]) for i in over] == ["expired"] * len(over)
        assert [_reason(listed[i]) for i in stays] == [None] * len(stays)
        logs = (await client.get("/api/v1/audit-logs", headers=headers)).json()["items"]
        assert [log["status"] for log in logs].count("rejected") == len(over)
        # Nothing was carried out.
        assert (await client.get("/api/v1/tasks", headers=headers)).json()["items"] == []


@pytest.mark.anyio
async def test_newer_wish_replaces_the_older(tmp_path: Path) -> None:
    async for client, cfg in _make_client(tmp_path / "replaced.db"):
        headers, uid = await _setup_owner(client)
        task = await _made(client, headers, "tasks", {"title": "Essay"})
        other = await _made(client, headers, "tasks", {"title": "Lab"})
        hour = timedelta(hours=1)
        replaced = [
            await _add(
                cfg, uid, "update_task", {"task_id": task, "priority": "high"}, age=3 * hour
            ),
            await _add(cfg, uid, "create_task", {"title": "Twice"}, age=3 * hour),
            await _add(cfg, uid, "create_note", {"title": "Rejected after"}, age=3 * hour),
        ]
        await _add(cfg, uid, "create_note", {"title": "Rejected after"}, status="rejected")
        stays = [
            await _add(cfg, uid, "update_task", {"task_id": task, "priority": "low"}, age=hour),
            await _add(cfg, uid, "update_task", {"task_id": other, "priority": "high"}),
            await _add(cfg, uid, "create_task", {"title": "Twice"}),
            await _add(cfg, uid, "create_task", {"title": "Once"}),
            await _add(cfg, uid, "delete_task", {"task_id": task}),
        ]
        listed = await _all(client, headers)
        assert [_reason(listed[i]) for i in replaced] == ["replaced"] * len(replaced)
        assert [_reason(listed[i]) for i in stays] == [None] * len(stays)


@pytest.mark.anyio
async def test_gone_and_done_targets(tmp_path: Path) -> None:
    async for client, cfg in _make_client(tmp_path / "targets.db"):
        headers, uid = await _setup_owner(client)
        task = await _made(client, headers, "tasks", {"title": "Essay", "priority": "high"})
        finished = await _made(client, headers, "tasks", {"title": "Lab", "status": "done"})
        gone = [
            await _add(cfg, uid, "delete_task", {"task_id": "nothing"}),
            await _add(cfg, uid, "update_reminder", {"reminder_id": "nothing", "before": {}}),
            await _add(cfg, uid, "delete_journal", {"day": "2020-01-01"}),
        ]
        done = [
            await _add(cfg, uid, "update_task", {"task_id": finished, "status": "done"}),
        ]
        stays = [
            await _add(cfg, uid, "update_task", {"task_id": task, "status": "done"}),
            await _add(cfg, uid, "delete_task", {"task_id": finished}),
        ]
        listed = await _all(client, headers)
        assert [_reason(listed[i]) for i in gone] == ["gone"] * len(gone)
        assert [_reason(listed[i]) for i in done] == ["done"]
        assert [_reason(listed[i]) for i in stays] == [None] * len(stays)

        same = await _add(cfg, uid, "update_task", {"task_id": task, "priority": "high"})
        assert _reason((await _all(client, headers))[same]) == "done"


@pytest.mark.anyio
async def test_counts_agree_and_other_users_are_left_alone(tmp_path: Path) -> None:
    async for client, cfg in _make_client(tmp_path / "counts.db", allow_signup=True):
        headers, uid = await _setup_owner(client)
        theirs, their_uid = await _register_user(client, "b@example.com", "second")
        old = timedelta(days=4)
        await _add(cfg, uid, "create_task", {"title": "Old"}, age=old)
        await _add(cfg, uid, "create_task", {"title": "New"})
        kept = await _add(cfg, their_uid, "create_task", {"title": "Old"}, age=old)

        # Each place closes what is stale before it counts.
        dashboard = await client.get("/api/v1/dashboard/summary", headers=headers)
        assert dashboard.json()["pending_approvals_count"] == 1
        briefing = await client.get("/api/v1/briefings/today", headers=headers)
        assert briefing.status_code == 200
        pending = await client.get("/api/v1/actions?status=pending", headers=headers)
        assert pending.json()["total"] == 1

        engine = build_engine(cfg, create_dir=False)
        try:
            async with build_session_factory(engine)() as db:
                row = await db.get(ActionProposal, kept)
                assert row is not None and row.status == "pending"
        finally:
            await engine.dispose()
        assert _reason((await _all(client, theirs))[kept]) == "expired"


@pytest.mark.anyio
async def test_approving_a_closed_one_and_what_the_model_is_told(tmp_path: Path) -> None:
    async for client, cfg in _make_client(tmp_path / "approve.db"):
        headers, uid = await _setup_owner(client)
        conv = await _made(client, headers, "conversations", {})
        stale = await _add(
            cfg,
            uid,
            "create_task",
            {"title": "Old"},
            age=timedelta(days=4),
            conversation_id=conv,
        )
        # The first request that meets it is the approval itself, as by voice.
        reply = await client.post(f"/api/v1/actions/{stale}/approve", headers=headers)
        assert reply.status_code == 409
        assert "expired" in reply.text
        assert (await client.get("/api/v1/tasks", headers=headers)).json()["items"] == []

        engine = build_engine(cfg, create_dir=False)
        try:
            async with build_session_factory(engine)() as db:
                messages = await build_chat_messages(db, uid, conv, user_message="?")
        finally:
            await engine.dispose()
        assert "expired, not refused by the user" in messages[0]["content"]
        assert "(refused by the user)" not in messages[0]["content"]
