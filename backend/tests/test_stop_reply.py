"""The user stops a reply, and photos are a part of the conversation."""

import json
from collections.abc import Awaitable, Callable
from pathlib import Path
from typing import Any
from uuid import uuid4

import pytest
from httpx import AsyncClient, Response

from app.services.llm_adapter import LLMError, LLMResponse, LLMToolCall, LLMUsage
from tests.test_conversation_history import _page
from tests.test_memory_retrieval import _make_client, _setup_owner
from tests.test_vision import JPEG_B64

type _Step = Callable[[], Awaitable[None]]


class _Chat:
    """A conversation whose model does what the test tells it."""

    def __init__(self, client: AsyncClient, headers: dict[str, str]) -> None:
        self.client, self.headers = client, headers
        self.message_id = str(uuid4())
        self.conversation_id = ""
        self.stops: list[Response] = []
        self.rounds = 0

    async def open(
        self,
        monkeypatch: pytest.MonkeyPatch,
        rounds: list[list[tuple[str, dict[str, Any]]]],
        *,
        stop_in_round: int,
        content: str = "Selesai.",
    ) -> None:
        from app.api.v1 import conversations
        from app.services import vision

        async def model(*_args: Any, **_kwargs: Any) -> LLMResponse:
            self.rounds += 1
            if self.rounds == stop_in_round:
                await self.stop()
            calls = rounds[self.rounds - 1] if self.rounds <= len(rounds) else []
            return LLMResponse(
                content="" if calls else content,
                tool_calls=[
                    LLMToolCall(id=f"c{index}", name=name, arguments=args)
                    for index, (name, args) in enumerate(calls)
                ],
                usage=LLMUsage(model="stub"),
            )

        for slot in (conversations, vision):
            monkeypatch.setattr(slot, "call_llm", model)
        await self.client.put(
            "/api/v1/llm-configs/smart",
            headers=self.headers,
            json={"provider": "ollama", "model_name": "stub", "base_url": "http://127.0.0.1:1"},
        )
        made = await self.client.post("/api/v1/conversations", headers=self.headers, json={})
        self.conversation_id = made.json()["id"]

    async def stop(self) -> None:
        path = f"/api/v1/conversations/{self.conversation_id}/messages/{self.message_id}/stop"
        self.stops.append(await self.client.post(path, headers=self.headers))

    async def send(self) -> str:
        sent = await self.client.post(
            f"/api/v1/conversations/{self.conversation_id}/messages",
            headers=self.headers,
            json={"content": "Tolong", "message_id": self.message_id},
        )
        return sent.text

    async def send_photo(self, prompt: str | None = None) -> Response:
        return await self.client.post(
            "/api/v1/vision/analyze",
            headers=self.headers,
            json={
                "image_base64": JPEG_B64,
                "mime_type": "image/jpeg",
                "conversation_id": self.conversation_id,
                "message_id": self.message_id,
                "prompt": prompt,
            },
        )

    async def messages(self) -> list[dict[str, Any]]:
        page = await _page(self.client, self.headers, self.conversation_id)
        messages: list[dict[str, Any]] = page["messages"]
        return messages

    async def count(self, what: str) -> int:
        listed = await self.client.get(f"/api/v1/{what}", headers=self.headers)
        return int(listed.json()["total"])


_TASK = ("create_task", {"title": "Susu"})


async def test_a_stopped_message_is_gone_and_does_nothing(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "stop.db"):
        chat = _Chat(client, (await _setup_owner(client))[0])
        await chat.open(monkeypatch, [[_TASK]], stop_in_round=1)
        text = await chat.send()
        assert chat.stops[0].json() == {"removed": True}
        assert "event: tool_status" not in text and "event: token" not in text
        assert await chat.messages() == []
        assert await chat.count("tasks") == 0
        assert chat.rounds == 1


async def test_what_was_done_before_the_stop_stays_visible(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "late.db"):
        chat = _Chat(client, (await _setup_owner(client))[0])
        await chat.open(
            monkeypatch, [[_TASK], [("create_task", {"title": "Roti"})]], stop_in_round=2
        )
        await chat.send()
        assert chat.stops[0].json() == {"removed": False}
        question, reply = await chat.messages()
        assert question["id"] == chat.message_id
        assert reply["content"] in ("Dihentikan.", "Stopped.")
        assert [action["status"] for action in reply["actions"]] == ["executed"]
        assert await chat.count("tasks") == 1


async def test_a_finished_reply_cannot_be_stopped(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "done.db"):
        chat = _Chat(client, (await _setup_owner(client))[0])
        await chat.open(monkeypatch, [], stop_in_round=0)
        await chat.send()
        await chat.stop()
        assert chat.stops[0].json() == {"removed": False}
        assert [message["content"] for message in await chat.messages()] == ["Tolong", "Selesai."]
        # The same message is not sent twice, and unknown ones are not found.
        assert "event: error" in await chat.send()
        chat.message_id = str(uuid4())
        await chat.stop()
        assert chat.stops[1].status_code == 404


async def test_a_photo_and_its_answer_stay_in_the_conversation(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "photo.db"):
        chat = _Chat(client, (await _setup_owner(client))[0])
        found = json.dumps(
            {
                "detected_kind": "note",
                "summary": "Daftar belanja",
                "items": [{"action_type": "create_task", "payload": {"title": "Susu"}}],
            }
        )
        await chat.open(monkeypatch, [], stop_in_round=0, content=found)
        answer = (await chat.send_photo("apa ini?")).json()
        question, reply = await chat.messages()
        assert question["content"] == "[Foto] apa ini?"
        assert len(question["metadata"]["images"]) == 1
        assert (question["id"], reply["id"]) == (
            chat.message_id,
            answer["assistant_message_id"],
        )
        assert reply["content"] == "Daftar belanja"
        assert [action["id"] for action in reply["actions"]] == [answer["proposals"][0]["id"]]


async def test_a_stopped_or_failed_photo_leaves_nothing(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    from app.services import vision

    async for client, _cfg in _make_client(tmp_path / "nophoto.db"):
        chat = _Chat(client, (await _setup_owner(client))[0])
        items = [{"action_type": "create_task", "payload": {"title": "Susu"}}]
        found = json.dumps({"detected_kind": "note", "summary": "Isi", "items": items})
        await chat.open(monkeypatch, [], stop_in_round=1, content=found)
        stopped = await chat.send_photo()
        assert stopped.status_code == 409
        assert stopped.json()["error"]["code"] == "REPLY_STOPPED"
        assert await chat.messages() == []
        assert await chat.count("actions") == 0

        async def fails(*_args: Any, **_kwargs: Any) -> LLMResponse:
            raise LLMError("LLM_ERROR", "down")

        monkeypatch.setattr(vision, "call_llm", fails)
        assert (await chat.send_photo()).status_code == 502
        assert await chat.messages() == []
