"""A conversation that is opened again brings back what the assistant did in it."""

from datetime import timedelta
from pathlib import Path
from typing import Any

import pytest
from httpx import AsyncClient

from app.models.autonomy import ActionProposal
from tests.test_action_integrity import _chat
from tests.test_conversation_history import BASE, _account, _conversation, _make_app, _page
from tests.test_memory_retrieval import _make_client, _setup_owner


async def _reply_actions(
    client: AsyncClient, headers: dict[str, str], conv_id: str
) -> list[dict[str, Any]]:
    question, reply = (await _page(client, headers, conv_id))["messages"]
    assert question["actions"] == []
    actions: list[dict[str, Any]] = reply["actions"]
    return actions


@pytest.mark.asyncio
async def test_actions_come_back_with_their_present_state(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "again.db"):
        headers, _uid = await _setup_owner(client)
        events = await _chat(client, headers, monkeypatch, [[("create_task", {"title": "Milk"})]])
        [(_, executed)] = events
        listed = await client.get("/api/v1/conversations", headers=headers)
        conv_id = listed.json()["items"][0]["id"]

        [action] = await _reply_actions(client, headers, conv_id)
        assert action["id"] == executed["proposal_id"]
        assert (action["status"], action["can_undo"]) == ("executed", True)

        task_path = f"/api/v1/tasks/{action['result']['task_id']}"
        await client.patch(task_path, headers=headers, json={"title": "Oat milk"})
        [action] = await _reply_actions(client, headers, conv_id)
        assert action["result"]["task"]["title"] == "Oat milk"

        undone = await client.post(f"/api/v1/actions/{action['id']}/undo", headers=headers)
        assert undone.status_code == 200
        [action] = await _reply_actions(client, headers, conv_id)
        assert (action["status"], action["can_undo"]) == ("undone", False)


@pytest.mark.asyncio
@pytest.mark.parametrize("limit", [1, 2, 3, 4, 100])
async def test_each_action_is_on_its_own_message_on_every_page(tmp_path: Path, limit: int) -> None:
    async for app, client in _make_app(tmp_path / "pages.db"):
        headers = await _account(client, "setup", "owner")
        other = await _account(client, "register", "other")
        minutes = [BASE + timedelta(minutes=i) for i in range(6)]
        conv_id = await _conversation(app, client, headers, minutes)
        elsewhere = await _conversation(app, client, headers, minutes)
        foreign = await _conversation(app, client, other, minutes)
        async with app.state.db_session_factory() as db:
            for conversation, account, made in (
                (conv_id, headers, {"at 2": 1, "at 2 again": 1, "at 6": 5}),
                (elsewhere, headers, {"elsewhere": 1}),
                (foreign, other, {"foreign": 1}),
            ):
                me = (await client.get("/api/v1/auth/me", headers=account)).json()
                for title, minute in made.items():
                    db.add(
                        ActionProposal(
                            user_id=me["id"],
                            conversation_id=conversation,
                            action_type="create_task",
                            payload_json={"title": title},
                            created_at=minutes[minute] + timedelta(seconds=30),
                        )
                    )
            await db.commit()

        found: dict[str, list[str]] = {}
        cursor: dict[str, str] = {}
        while True:
            body = await _page(client, headers, conv_id, limit=limit, **cursor)
            for message in body["messages"]:
                titles = [a["payload"]["title"] for a in message["actions"]]
                if titles:
                    found[message["content"]] = sorted(titles)
            if not body["has_more"]:
                break
            cursor = {"before": body["messages"][0]["id"]}
        assert found == {"message 2": ["at 2", "at 2 again"], "message 6": ["at 6"]}
