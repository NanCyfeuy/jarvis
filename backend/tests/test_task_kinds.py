from datetime import UTC, date, datetime
from pathlib import Path

from httpx import AsyncClient

from app.core.database import build_engine, build_session_factory
from app.services.context_builder import build_chat_messages
from app.services.tools import dispatch_tool_call
from tests.test_core_crud import _make_client, _setup_owner


async def _create(client: AsyncClient, headers: dict[str, str], **fields: object) -> dict:
    resp = await client.post("/api/v1/tasks", json={"title": "x", **fields}, headers=headers)
    assert resp.status_code == 201, resp.text
    return resp.json()


async def _patch(
    client: AsyncClient, headers: dict[str, str], task_id: str, **fields: object
) -> dict:
    resp = await client.patch(f"/api/v1/tasks/{task_id}", json=fields, headers=headers)
    assert resp.status_code == 200, resp.text
    return resp.json()


async def test_kind_given_date_and_completion_time(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "kinds.db"):
        headers, _ = await _setup_owner(client)

        plain = await _create(client, headers)
        assert plain["kind"] == "task"
        assert date.fromisoformat(plain["given_on"]) == datetime.now(UTC).date()
        assert plain["completed_at"] is None
        assert (await _create(client, headers, given_on=None))["given_on"] is None
        assert (await _create(client, headers, given_on="2026-10-27"))["given_on"] == "2026-10-27"
        todo = await _create(client, headers, kind="todo")
        await _create(client, headers, kind="someday")
        assert (await _create(client, headers, status="done"))["completed_at"] is not None

        listed = await client.get("/api/v1/tasks", params={"kind": "todo"}, headers=headers)
        assert [item["id"] for item in listed.json()["items"]] == [todo["id"]]
        assert listed.json()["total"] == 1

        done = await _patch(client, headers, todo["id"], status="done")
        assert done["completed_at"] is not None
        # A later change of a finished task keeps the time at which it was finished.
        again = await _patch(client, headers, todo["id"], status="done", title="y", kind=None)
        assert (again["completed_at"], again["kind"]) == (done["completed_at"], "todo")
        reopened = await _patch(client, headers, todo["id"], status="todo")
        assert reopened["completed_at"] is None
        assert (await _patch(client, headers, todo["id"], kind="task"))["kind"] == "task"


async def test_undoing_a_deletion_brings_back_every_field(tmp_path: Path) -> None:
    async for client, settings in _make_client(tmp_path / "kinds.db"):
        headers, user_id = await _setup_owner(client)
        before = await _create(
            client, headers, kind="todo", given_on="2026-10-27", status="done"
        )
        engine = build_engine(settings)
        try:
            async with build_session_factory(engine)() as db:
                asked = await dispatch_tool_call(
                    db, user_id, tool_name="delete_task", arguments={"task_id": before["id"]}
                )
        finally:
            await engine.dispose()
        assert asked.proposal is not None
        action = f"/api/v1/actions/{asked.proposal.id}"
        assert (await client.post(f"{action}/approve", headers=headers)).status_code == 200
        assert (await client.post(f"{action}/undo", headers=headers)).status_code == 200
        after = (await client.get(f"/api/v1/tasks/{before['id']}", headers=headers)).json()
        for field in ("kind", "given_on", "status", "completed_at"):
            assert after[field] == before[field], field


async def test_assistant_writes_kinds_and_is_not_shown_someday_items(tmp_path: Path) -> None:
    async for client, settings in _make_client(tmp_path / "kinds.db"):
        _, user_id = await _setup_owner(client)
        engine = build_engine(settings)
        try:
            async with build_session_factory(engine)() as db:
                for title, kind in (("Buy milk", "todo"), ("Find a hobby", "someday")):
                    result = await dispatch_tool_call(
                        db,
                        user_id,
                        tool_name="create_task",
                        arguments={"title": title, "kind": kind},
                    )
                    assert result.output["result"]["task"]["kind"] == kind
                messages = await build_chat_messages(db, user_id, "none", user_message="hi")
        finally:
            await engine.dispose()
        system = messages[0]["content"]
        assert "Buy milk" in system
        assert "Find a hobby" not in system


async def _remind(client: AsyncClient, headers: dict[str, str], **fields: object) -> str:
    body = {"title": "x", "remind_at": "2099-01-01T08:00:00Z", **fields}
    resp = await client.post("/api/v1/reminders", json=body, headers=headers)
    assert resp.status_code == 201, resp.text
    return resp.json()["id"]


async def _reminder_statuses(client: AsyncClient, headers: dict[str, str]) -> dict[str, str]:
    resp = await client.get("/api/v1/reminders", headers=headers)
    return {item["id"]: item["status"] for item in resp.json()["items"]}


async def test_reminders_follow_the_status_of_their_task(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "follow.db"):
        headers, _ = await _setup_owner(client)
        task = await _create(client, headers, kind="todo")

        once = await _remind(client, headers, task_id=task["id"])
        past = await _remind(client, headers, task_id=task["id"], remind_at="2020-01-01T08:00:00Z")
        repeating = await _remind(client, headers, task_id=task["id"], recurrence_rule="FREQ=DAILY")
        other = await _remind(client, headers)

        await _patch(client, headers, task["id"], title="y")
        assert set((await _reminder_statuses(client, headers)).values()) == {"scheduled"}

        await _patch(client, headers, task["id"], status="done")
        done = await _reminder_statuses(client, headers)
        assert done == {
            once: "completed",
            past: "completed",
            repeating: "scheduled",
            other: "scheduled",
        }

        await _patch(client, headers, task["id"], status="todo")
        assert await _reminder_statuses(client, headers) == {**done, once: "scheduled"}
