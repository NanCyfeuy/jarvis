"""What the chat shows when the assistant only asks, the length of a focus session, and the
categories of the money by their Indonesian names."""

import json
from pathlib import Path
from typing import Any

import pytest

from app.models.focus import FocusSession
from tests.assistant import assistant
from tests.test_core_crud import _make_client, _setup_owner


async def _events(
    client: Any, headers: dict[str, str], monkeypatch: pytest.MonkeyPatch, tool: str, args: Any
) -> list[str]:
    """The states of the tool in a reply that calls it once."""
    from app.api.v1 import conversations
    from app.services.llm_adapter import LLMResponse, LLMToolCall, LLMUsage

    pending = [[LLMToolCall(id="c", name=tool, arguments=args)]]

    async def model(*_args: Any, **_kwargs: Any) -> LLMResponse:
        calls = pending.pop(0) if pending else []
        return LLMResponse(
            content="" if calls else "Ok.", tool_calls=calls, usage=LLMUsage(model="stub")
        )

    await client.put(
        "/api/v1/llm-configs/smart",
        headers=headers,
        json={"provider": "ollama", "model_name": "stub", "base_url": "http://127.0.0.1:1"},
    )
    monkeypatch.setattr(conversations, "call_llm", model)
    conv = (await client.post("/api/v1/conversations", headers=headers, json={})).json()
    resp = await client.post(
        f"/api/v1/conversations/{conv['id']}/messages", headers=headers, json={"content": "x"}
    )
    assert "event: tool_status" in resp.text, resp.text
    states = []
    for block in resp.text.strip().split("\n\n"):
        name, data = block.split("\n", 1)
        if name == "event: tool_status":
            states.append(json.loads(data.removeprefix("data: "))["state"])
    return states


async def test_a_question_is_not_a_failure(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _ in _make_client(tmp_path / "ask.db"):
        headers, _ = await _setup_owner(client)
        spent = {"amount": 5000, "tx_type": "expense"}
        states = await _events(client, headers, monkeypatch, "record_transaction", spent)
        assert states == ["running", "asking"]
        states = await _events(client, headers, monkeypatch, "update_task", {"task_id": "no"})
        assert states == ["running", "failed"]


async def test_categories_go_by_their_indonesian_names(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await ai.send("PATCH", "/preferences", {"language": "id"})
        asked = await ai.call("record_transaction", amount=5000, tx_type="expense")
        assert asked.output["error"] == "CATEGORY_UNDECIDED" and asked.asks_user
        assert "Lainnya" in asked.output["available_categories"]
        lunch = {"amount": 5000, "tx_type": "expense", "description": "Parkir"}
        other = await ai.runs("record_transaction", **lunch, category="Lainnya")
        assert other.payload["category"] == "other"
        wage = {"amount": 9000, "tx_type": "income", "description": "Magang"}
        pay = await ai.runs("record_transaction", **wage, category="Gaji")
        assert pay.payload["category"] == "salary"


async def test_a_focus_session_takes_the_length_that_was_asked_for(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        done = await ai.runs("start_focus", minutes=5, title="Essay")
        assert done.payload["minutes"] == 5
        assert done.result is not None and done.result["minutes"] == 5
        session = await ai.db.get(FocusSession, done.result["session_id"])
        assert session is not None and (session.planned_minutes, session.title) == (5, "Essay")
        await ai.undo(done)
        assert (await ai.runs("start_focus")).payload["minutes"] == 25
        await ai.fails("start_focus", minutes=600)
