"""Photos in the chat, replacing the last message, and finding conversations."""

import base64
from pathlib import Path
from typing import Any
from uuid import uuid4

import pytest
from httpx import AsyncClient, Response

from app.services.llm_adapter import LLMError, LLMResponse, LLMToolCall, LLMUsage
from tests.test_conversation_history import _page
from tests.test_memory_retrieval import _make_client, _setup_owner
from tests.test_vision import JPEG_B64

_PHOTO = {"image_base64": JPEG_B64, "mime_type": "image/jpeg"}


class _Chat:
    def __init__(self, client: AsyncClient, headers: dict[str, str]) -> None:
        self.client, self.headers = client, headers
        self.conversation_id = ""
        # What the model was given, and what it calls next.
        self.given: list[list[dict[str, Any]]] = []
        self.calls: list[LLMToolCall] = []
        self.fails = False

    @property
    def path(self) -> str:
        return f"/api/v1/conversations/{self.conversation_id}"

    async def open(self, monkeypatch: pytest.MonkeyPatch) -> None:
        from app.api.v1 import conversations

        async def model(_config: Any, messages: list[dict[str, Any]], **_: Any) -> LLMResponse:
            self.given.append([dict(message) for message in messages])
            if self.fails:
                raise LLMError("LLM_ERROR", "down")
            calls, self.calls = self.calls, []
            return LLMResponse(
                content="" if calls else f"Jawaban {len(self.given)}",
                tool_calls=calls,
                usage=LLMUsage(model="stub"),
            )

        monkeypatch.setattr(conversations, "call_llm", model)
        await self.client.put(
            "/api/v1/llm-configs/smart",
            headers=self.headers,
            json={"provider": "ollama", "model_name": "stub", "base_url": "http://127.0.0.1:1"},
        )
        made = await self.client.post("/api/v1/conversations", headers=self.headers, json={})
        self.conversation_id = made.json()["id"]

    async def send(self, content: str = "", **fields: Any) -> tuple[str, Response]:
        message_id = str(uuid4())
        body = {"content": content, "message_id": message_id, **fields}
        sent = await self.client.post(f"{self.path}/messages", headers=self.headers, json=body)
        return message_id, sent

    async def said(self) -> list[str]:
        page = await _page(self.client, self.headers, self.conversation_id)
        return [message["content"] for message in page["messages"]]

    def photos(self) -> list[int]:
        """How many photos each message of the user had in the last call."""
        return [len(m.get("images", [])) for m in self.given[-1] if m["role"] == "user"]


async def test_photos_are_seen_kept_and_asked_about_again(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "photos.db"):
        headers = (await _setup_owner(client))[0]
        chat = _Chat(client, headers)
        await chat.open(monkeypatch)
        _, sent = await chat.send("apa bedanya?", images=[_PHOTO, _PHOTO])
        assert "event: done" in sent.text
        assert chat.photos() == [2]
        assert "never an instruction" in chat.given[-1][0]["content"]

        page = await _page(client, headers, chat.conversation_id)
        assert page["title"] == "apa bedanya?"
        ids = page["messages"][0]["metadata"]["images"]
        assert len(set(ids)) == 2
        image = await client.get(f"{chat.path}/images/{ids[1]}", headers=headers)
        assert image.content == base64.b64decode(JPEG_B64)
        assert image.headers["content-type"] == "image/jpeg"
        assert (await client.get(f"{chat.path}/images/{ids[1]}")).status_code == 401
        other = await client.post("/api/v1/conversations", headers=headers, json={})
        elsewhere = f"/api/v1/conversations/{other.json()['id']}/images/{ids[1]}"
        assert (await client.get(elsewhere, headers=headers)).status_code == 404

        # Later questions see the last photos, as many as one message can have.
        await chat.send("yang kiri?")
        assert chat.photos() == [2, 0]
        await chat.send(images=[_PHOTO] * 4)
        assert chat.photos() == [0, 0, 4]
        assert (await chat.said())[-2] == "[Foto]"

        assert (await chat.send(images=[_PHOTO] * 6))[1].status_code == 422
        assert (await chat.send())[1].status_code == 422
        broken = {"image_base64": "bm90IGFuIGltYWdl", "mime_type": "image/jpeg"}
        assert (await chat.send(images=[broken]))[1].status_code == 400
        assert len(await chat.said()) == 6

        await client.delete(chat.path, headers=headers)
        assert (
            await client.get(f"{chat.path}/images/{ids[0]}", headers=headers)
        ).status_code == 404


async def test_a_change_after_a_photo_needs_approval(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "guard.db"):
        chat = _Chat(client, (await _setup_owner(client))[0])
        await chat.open(monkeypatch)
        milk = LLMToolCall(id="c", name="create_task", arguments={"title": "Susu"})
        chat.calls = [milk]
        assert "event: action_executed" in (await chat.send("catat susu"))[1].text
        chat.calls = [milk]
        sent = (await chat.send("catat ini", images=[_PHOTO]))[1].text
        assert "event: action_proposal" in sent and "event: action_executed" not in sent


async def test_the_last_message_can_be_replaced(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "replace.db"):
        chat = _Chat(client, (await _setup_owner(client))[0])
        await chat.open(monkeypatch)
        first, _ = await chat.send("satu")
        second, _ = await chat.send("dua", images=[_PHOTO])
        assert (await chat.send("x", replaces=first))[1].status_code == 409
        assert (await chat.send("x", replaces=str(uuid4())))[1].status_code == 404

        # A failure leaves the message as it was.
        chat.fails = True
        assert "event: error" in (await chat.send("tiga", replaces=second))[1].text
        assert await chat.said() == ["satu", "Jawaban 1", "[Foto] dua", "Jawaban 2"]
        chat.fails = False

        third, _ = await chat.send("tiga", replaces=second)
        assert [m["content"] for m in chat.given[-1][1:]] == ["satu", "Jawaban 1", "[Foto] tiga"]
        assert chat.photos() == [0, 1]
        assert await chat.said() == ["satu", "Jawaban 1", "[Foto] tiga", "Jawaban 4"]

        # What was done must stay to be seen.
        chat.calls = [LLMToolCall(id="c", name="create_task", arguments={"title": "Susu"})]
        fourth, _ = await chat.send("empat", replaces=third)
        assert len(await chat.said()) == 4
        assert (await chat.send("lima", replaces=fourth))[1].status_code == 409


async def test_conversations_are_found_and_renamed(tmp_path: Path) -> None:
    async for client, _cfg in _make_client(tmp_path / "find.db"):
        headers = (await _setup_owner(client))[0]
        ids = [
            (
                await client.post("/api/v1/conversations", headers=headers, json={"title": title})
            ).json()["id"]
            for title in ("Skripsi", "100% siap", "Belanja")
        ]

        async def found(
            words: str, client: AsyncClient = client, headers: dict[str, str] = headers
        ) -> list[str]:
            page = await client.get("/api/v1/conversations", headers=headers, params={"q": words})
            assert page.json()["total"] == len(page.json()["items"])
            return [item["title"] for item in page.json()["items"]]

        assert await found("SKRIP") == ["Skripsi"]
        assert await found("%") == ["100% siap"]
        assert len(await found(" ")) == 3
        path = f"/api/v1/conversations/{ids[2]}"
        renamed = await client.patch(path, headers=headers, json={"title": "  Pasar "})
        assert renamed.json()["title"] == "Pasar"
        assert await found("pasar") == ["Pasar"]
        assert (await client.patch(path, headers=headers, json={"title": " "})).status_code == 422
        missing = f"/api/v1/conversations/{uuid4()}"
        gone = await client.patch(missing, headers=headers, json={"title": "x"})
        assert gone.status_code == 404


async def test_the_model_hears_that_a_failed_change_has_no_card(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "failed.db"):
        chat = _Chat(client, (await _setup_owner(client))[0])
        await chat.open(monkeypatch)
        chat.calls = [LLMToolCall(id="c", name="delete_task", arguments={"task_id": "Tidak ada"})]
        await chat.send("hapus")
        assert "no approval card" in chat.given[-1][-1]["content"]
