"""The action list names a created task or reminder by its present title."""

import sqlite3
from pathlib import Path
from typing import Any

import pytest
from httpx import AsyncClient
from sqlalchemy import event
from sqlalchemy.engine import Engine

from tests.test_action_integrity import _chat
from tests.test_memory_retrieval import _make_client, _setup_owner

REMIND_AT = "2099-01-02T03:04:00Z"


async def _listed(client: AsyncClient, headers: dict[str, str], **params: str) -> list[Any]:
    reply = await client.get("/api/v1/actions", headers=headers, params=params)
    assert reply.status_code == 200
    return reply.json()["items"]


@pytest.mark.anyio
async def test_renamed_objects_are_listed_with_the_new_title(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    db_path = tmp_path / "titles.db"
    async for client, _cfg in _make_client(db_path):
        headers, _uid = await _setup_owner(client)
        for call in (
            ("create_task", {"title": "Buy milk"}),
            ("create_reminder", {"title": "Call mom", "remind_at": REMIND_AT}),
        ):
            await _chat(client, headers, monkeypatch, [[call]])
        before = {i["action_type"]: i for i in await _listed(client, headers)}
        task_id = before["create_task"]["result"]["task_id"]
        reminder_id = before["create_reminder"]["result"]["reminder_id"]
        for path, title in (
            (f"tasks/{task_id}", "Buy oat milk"),
            (f"reminders/{reminder_id}", "Call dad"),
        ):
            reply = await client.patch(f"/api/v1/{path}", headers=headers, json={"title": title})
            assert reply.status_code == 200

        after = {i["action_type"]: i for i in await _listed(client, headers, status="executed")}
        expected_task = {**before["create_task"]["result"]["task"], "title": "Buy oat milk"}
        assert after["create_task"]["result"] == {"task_id": task_id, "task": expected_task}
        assert after["create_reminder"]["result"]["reminder"]["title"] == "Call dad"

        with sqlite3.connect(db_path) as raw:
            stored = [row[0] for row in raw.execute("SELECT result_json FROM action_proposals")]
        assert any("Buy milk" in text for text in stored)
        assert not any("Buy oat milk" in text for text in stored)


@pytest.mark.anyio
async def test_deleted_or_undone_objects_keep_the_stored_title(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "gone.db"):
        headers, _uid = await _setup_owner(client)
        for title in ("Deleted", "Undone"):
            await _chat(client, headers, monkeypatch, [[("create_task", {"title": title})]])
        undone, deleted = await _listed(client, headers)
        task_id = deleted["result"]["task_id"]
        removed = await client.delete(f"/api/v1/tasks/{task_id}", headers=headers)
        assert removed.status_code in (200, 204)
        undo = await client.post(f"/api/v1/actions/{undone['id']}/undo", headers=headers)
        assert undo.status_code == 200
        titles = [i["result"]["task"]["title"] for i in await _listed(client, headers)]
        assert titles == ["Undone", "Deleted"]


@pytest.mark.anyio
async def test_titles_are_read_with_one_query_for_the_whole_page(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    statements: list[str] = []

    def note(_conn: Any, _cur: Any, statement: str, *_rest: Any) -> None:
        statements.append(statement)

    async for client, _cfg in _make_client(tmp_path / "queries.db"):
        headers, _uid = await _setup_owner(client)
        for n in range(4):
            await _chat(client, headers, monkeypatch, [[("create_task", {"title": f"T{n}"})]])
        event.listen(Engine, "before_cursor_execute", note)
        try:
            items = await _listed(client, headers)
        finally:
            event.remove(Engine, "before_cursor_execute", note)
        assert [i["result"]["task"]["title"] for i in items] == ["T3", "T2", "T1", "T0"]
        assert sum("FROM tasks" in text for text in statements) == 1
