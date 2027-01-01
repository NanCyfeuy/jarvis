"""Times from the assistant follow the user's timezone; lists keep what is still ahead."""

from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any
from zoneinfo import ZoneInfo

import pytest
from fastapi import HTTPException

from app.core.database import build_engine, build_session_factory
from app.models.autonomy import ActionProposal
from app.schemas.preference import DEFAULT_AUTONOMY_RULES
from app.services.autonomy import propose_or_execute_action
from app.services.tools import ASSISTANT_TOOLS, WRITE_TOOLS
from tests.test_action_integrity import _chat
from tests.test_memory_retrieval import _make_client, _setup_owner

JAKARTA = ZoneInfo("Asia/Jakarta")


async def _propose(
    cfg: Any, uid: str, action_type: str, payload: dict[str, Any], **options: Any
) -> Any:
    engine = build_engine(cfg, create_dir=False)
    try:
        async with build_session_factory(engine)() as db:
            return await propose_or_execute_action(
                db, uid, action_type=action_type, payload=payload, **options
            )
    finally:
        await engine.dispose()


def _nine_local(days: int = 2) -> datetime:
    day = datetime.now(JAKARTA).date() + timedelta(days=days)
    return datetime(day.year, day.month, day.day, 9, tzinfo=JAKARTA)


def _naive(value: datetime) -> str:
    return value.replace(tzinfo=None).isoformat()


async def _owner(client: Any, timezone: str = "Asia/Jakarta") -> tuple[dict[str, str], str]:
    headers, uid = await _setup_owner(client)
    resp = await client.put("/api/v1/preferences", headers=headers, json={"timezone": timezone})
    if resp.status_code == 405:
        resp = await client.patch(
            "/api/v1/preferences", headers=headers, json={"timezone": timezone}
        )
    assert resp.status_code == 200, resp.text
    return headers, uid


async def _items(client: Any, headers: dict[str, str], path: str) -> list[dict[str, Any]]:
    resp = await client.get(path, headers=headers)
    assert resp.status_code == 200, resp.text
    return resp.json()["items"]


@pytest.mark.anyio
@pytest.mark.parametrize("with_offset", [False, True])
async def test_chat_reminder_fires_at_the_local_time_the_user_meant(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, with_offset: bool
) -> None:
    async for client, _cfg in _make_client(tmp_path / "chat.db"):
        headers, _uid = await _owner(client)
        meant = _nine_local()
        sent = meant.isoformat() if with_offset else _naive(meant)
        events = await _chat(
            client,
            headers,
            monkeypatch,
            [[("create_reminder", {"title": "Rapat", "remind_at": sent})]],
        )
        assert [name for name, _ in events] == ["action_executed"]
        item = (await _items(client, headers, "/api/v1/reminders"))[0]
        assert datetime.fromisoformat(item["remind_at"]) == meant


@pytest.mark.anyio
async def test_task_due_dates_follow_the_user_timezone(tmp_path: Path) -> None:
    async for client, cfg in _make_client(tmp_path / "tasks.db"):
        headers, uid = await _owner(client)
        meant = _nine_local()
        created = await _propose(
            cfg, uid, "create_task", {"title": "A", "due_at": _naive(meant)}
        )
        task = created.result["task"]
        assert datetime.fromisoformat(task["due_at"]) == meant

        later = meant + timedelta(days=1)
        updated = await _propose(
            cfg, uid, "update_task", {"task_id": task["id"], "due_at": _naive(later)}
        )
        assert datetime.fromisoformat(updated.result["task"]["due_at"]) == later

        cleared = await _propose(cfg, uid, "update_task", {"task_id": task["id"], "due_at": None})
        assert cleared.result["task"]["due_at"] is None

        plan = await _propose(
            cfg,
            uid,
            "propose_task_breakdown",
            {"project_title": "P", "tasks": [{"title": "B", "due_at": _naive(meant)}]},
        )
        approved = await client.post(f"/api/v1/actions/{plan.id}/approve", headers=headers)
        assert approved.status_code == 200, approved.text
        by_title = {t["title"]: t for t in await _items(client, headers, "/api/v1/tasks")}
        assert datetime.fromisoformat(by_title["B"]["due_at"]) == meant


@pytest.mark.anyio
async def test_pending_time_is_fixed_when_proposed_and_edits_are_local(tmp_path: Path) -> None:
    async for client, cfg in _make_client(tmp_path / "approve.db"):
        headers, uid = await _owner(client)
        rules = {"create_reminder": 3}
        resp = await client.patch(
            "/api/v1/preferences", headers=headers, json={"autonomy_rules": rules}
        )
        if resp.status_code == 405:
            resp = await client.put(
                "/api/v1/preferences", headers=headers, json={"autonomy_rules": rules}
            )
        assert resp.status_code == 200, resp.text

        meant = _nine_local()
        payload = {"title": "R", "remind_at": _naive(meant)}
        first = await _propose(cfg, uid, "create_reminder", payload)
        second = await _propose(cfg, uid, "create_reminder", payload)
        assert first.status == second.status == "pending"
        stored = datetime.fromisoformat(first.payload["remind_at"])
        assert stored.tzinfo is not None and stored == meant

        edited = meant + timedelta(hours=3)
        approved = await client.post(
            f"/api/v1/actions/{second.id}/approve",
            headers=headers,
            json={"payload_override": {"remind_at": _naive(edited)}},
        )
        assert approved.status_code == 200, approved.text
        body = approved.json()
        assert datetime.fromisoformat(body["result"]["reminder"]["remind_at"]) == edited


@pytest.mark.anyio
async def test_rest_times_without_offset_stay_utc(tmp_path: Path) -> None:
    async for client, _cfg in _make_client(tmp_path / "rest.db"):
        headers, _uid = await _owner(client)
        resp = await client.post(
            "/api/v1/reminders",
            headers=headers,
            json={"title": "R", "remind_at": "2099-01-01T09:00:00"},
        )
        assert datetime.fromisoformat(resp.json()["remind_at"]) == datetime(
            2099, 1, 1, 9, tzinfo=UTC
        )


@pytest.mark.anyio
async def test_past_reminder_from_chat_is_refused(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "past.db"):
        headers, _uid = await _owner(client)
        # One hour ago in Jakarta is still ahead when misread as UTC.
        past = _naive(datetime.now(JAKARTA) - timedelta(hours=1))
        events = await _chat(
            client,
            headers,
            monkeypatch,
            [[("create_reminder", {"title": "Lampau", "remind_at": past})]],
        )
        assert events == []
        assert await _items(client, headers, "/api/v1/reminders") == []


def test_tool_descriptions_ask_for_an_offset() -> None:
    fields = {"create_task": "due_at", "update_task": "due_at", "create_reminder": "remind_at"}
    for tool in ASSISTANT_TOOLS:
        if tool["name"] in fields:
            text = tool["parameters"]["properties"][fields[tool["name"]]]["description"]
            assert "offset" in text.lower(), tool["name"]


@pytest.mark.anyio
async def test_upcoming_reminders_survive_a_long_history(tmp_path: Path) -> None:
    async for client, _cfg in _make_client(tmp_path / "reminders.db"):
        headers, _uid = await _owner(client)
        now = datetime.now(UTC)
        offsets = [timedelta(days=-day) for day in range(1, 103)]
        offsets += [timedelta(days=5), timedelta(days=2)]
        for offset in offsets:
            resp = await client.post(
                "/api/v1/reminders",
                headers=headers,
                json={"title": f"{offset.days}", "remind_at": (now + offset).isoformat()},
            )
            assert resp.status_code == 201
        body = (await client.get("/api/v1/reminders", headers=headers)).json()
        titles = [item["title"] for item in body["items"]]
        assert body["total"] == 104 and len(titles) == 100
        # Upcoming first, soonest first; then the most recent past ones.
        assert titles[:4] == ["2", "5", "-1", "-2"]


@pytest.mark.anyio
async def test_open_tasks_survive_a_long_history(tmp_path: Path) -> None:
    async for client, _cfg in _make_client(tmp_path / "open.db"):
        headers, _uid = await _owner(client)
        now = datetime.now(UTC)
        rows = [(f"done{i}", "done", now - timedelta(days=i + 1)) for i in range(101)]
        rows += [("later", "todo", now + timedelta(days=3))]
        rows += [("overdue", "in_progress", now - timedelta(days=1)), ("undated", "todo", None)]
        for title, status, due in rows:
            resp = await client.post(
                "/api/v1/tasks",
                headers=headers,
                json={
                    "title": title,
                    "status": status,
                    "due_at": due.isoformat() if due else None,
                },
            )
            assert resp.status_code == 201
        body = (await client.get("/api/v1/tasks", headers=headers)).json()
        assert body["total"] == 104 and len(body["items"]) == 100
        assert [t["title"] for t in body["items"][:3]] == ["overdue", "later", "undated"]


async def _rewrite_proposal(cfg: Any, proposal_id: str, remind_at: str) -> None:
    engine = build_engine(cfg, create_dir=False)
    try:
        async with build_session_factory(engine)() as db:
            row = await db.get(ActionProposal, proposal_id)
            row.payload_json = {**row.payload_json, "remind_at": remind_at}
            await db.commit()
    finally:
        await engine.dispose()


@pytest.mark.anyio
async def test_approving_an_expired_reminder_keeps_the_proposal_pending(tmp_path: Path) -> None:
    async for client, cfg in _make_client(tmp_path / "expired.db"):
        headers, uid = await _owner(client)
        meant = _nine_local()
        payload = {"title": "R", "remind_at": _naive(meant)}
        proposal = await _propose(cfg, uid, "create_reminder", payload, require_approval=True)
        await _rewrite_proposal(cfg, proposal.id, "2020-01-01T09:00:00+07:00")

        url = f"/api/v1/actions/{proposal.id}/approve"
        refused = await client.post(url, headers=headers)
        assert refused.status_code == 400
        assert refused.json()["error"]["code"] == "REMINDER_IN_PAST"
        pending = await _items(client, headers, "/api/v1/actions?status=pending")
        assert [item["id"] for item in pending] == [proposal.id]
        assert await _items(client, headers, "/api/v1/reminders") == []

        fixed = await client.post(
            url, headers=headers, json={"payload_override": {"remind_at": _naive(meant)}}
        )
        assert fixed.status_code == 200, fixed.text


@pytest.mark.anyio
async def test_timezone_change_moves_only_times_stored_without_offset(tmp_path: Path) -> None:
    async for client, cfg in _make_client(tmp_path / "zone.db"):
        headers, uid = await _owner(client)
        meant = _nine_local()
        payload = {"title": "R", "remind_at": _naive(meant)}
        fixed = await _propose(cfg, uid, "create_reminder", payload, require_approval=True)
        legacy = await _propose(cfg, uid, "create_reminder", payload, require_approval=True)
        await _rewrite_proposal(cfg, legacy.id, _naive(meant))
        tokyo = {"timezone": "Asia/Tokyo"}
        resp = await client.put("/api/v1/preferences", headers=headers, json=tokyo)
        if resp.status_code == 405:
            resp = await client.patch("/api/v1/preferences", headers=headers, json=tokyo)
        assert resp.status_code == 200

        for proposal, expected in ((fixed, meant), (legacy, meant - timedelta(hours=2))):
            resp = await client.post(f"/api/v1/actions/{proposal.id}/approve", headers=headers)
            assert resp.status_code == 200, resp.text
            got = resp.json()["result"]["reminder"]["remind_at"]
            assert datetime.fromisoformat(got) == expected


@pytest.mark.anyio
async def test_date_only_epoch_and_invalid_times(tmp_path: Path) -> None:
    async for client, cfg in _make_client(tmp_path / "forms.db"):
        _headers, uid = await _owner(client)
        midnight = _nine_local().replace(hour=0)
        for sent in (midnight.date().isoformat(), int(midnight.timestamp())):
            out = await _propose(cfg, uid, "create_task", {"title": "T", "due_at": sent})
            assert datetime.fromisoformat(out.result["task"]["due_at"]) == midnight
        with pytest.raises(HTTPException) as err:
            await _propose(cfg, uid, "create_reminder", {"title": "T", "remind_at": "besok"})
        assert err.value.detail["code"] == "INVALID_PAYLOAD"


@pytest.mark.anyio
async def test_undo_restores_a_deleted_past_reminder(tmp_path: Path) -> None:
    async for client, cfg in _make_client(tmp_path / "undo.db"):
        headers, uid = await _owner(client)
        past = "2020-01-01T00:00:00Z"
        created = await client.post(
            "/api/v1/reminders", headers=headers, json={"title": "R", "remind_at": past}
        )
        target = {"reminder_id": created.json()["id"]}
        proposal = await _propose(cfg, uid, "delete_reminder", target)
        for step in ("approve", "undo"):
            resp = await client.post(f"/api/v1/actions/{proposal.id}/{step}", headers=headers)
            assert resp.status_code == 200, resp.text
        assert len(await _items(client, headers, "/api/v1/reminders")) == 1


@pytest.mark.anyio
async def test_time_window_keeps_chronological_order(tmp_path: Path) -> None:
    async for client, _cfg in _make_client(tmp_path / "window.db"):
        headers, _uid = await _owner(client)
        for year in (2099, 2020, 2021):
            await client.post(
                "/api/v1/reminders",
                headers=headers,
                json={"title": str(year), "remind_at": f"{year}-01-01T00:00:00Z"},
            )
        rows = await _items(client, headers, "/api/v1/reminders?from_time=2019-01-01T00:00:00Z")
        assert [row["title"] for row in rows] == ["2020", "2021", "2099"]


def test_tools_for_studying_are_offered_and_ask_as_they_should() -> None:
    names = [tool["name"] for tool in ASSISTANT_TOOLS]
    assert len(names) == len(set(names))
    # New events are those of JARVIS, which go to Google Calendar by themselves.
    assert WRITE_TOOLS - set(names) == {"create_calendar_event"}
    readers = {"get_study_time", "list_grades", "list_notes", "read_note"}
    readers |= {"list_card_decks", "read_card_deck", "get_achievements", "get_statistics"}
    assert readers <= set(names) - WRITE_TOOLS
    levels = {"start_focus": 4, "create_note": 4, "update_note": 4, "set_grade": 3}
    levels |= {"delete_note": 3, "add_cards": 3}
    assert levels.keys() <= WRITE_TOOLS
    assert {name: DEFAULT_AUTONOMY_RULES[name] for name in levels} == levels
