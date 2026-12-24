from collections.abc import AsyncGenerator
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

import pytest
from cryptography.fernet import Fernet
from fastapi import FastAPI
from httpx import ASGITransport, AsyncClient
from sqlalchemy import select

from app.core.config import Settings
from app.main import create_app
from app.models.conversation import Conversation, Message
from app.services import llm_adapter
from tests.conftest import copy_migrated_db

BASE = datetime(2026, 12, 1, 8, 0, tzinfo=UTC)


async def _make_app(db_path: Path) -> AsyncGenerator[tuple[FastAPI, AsyncClient], None]:
    copy_migrated_db(db_path)
    cfg = Settings(
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="unit-test-signing-material-minimum-32-chars",
        jarvis_encryption_key=Fernet.generate_key().decode("utf-8"),
        allow_signup=True,
    )
    application = create_app(settings=cfg)
    try:
        async with AsyncClient(
            transport=ASGITransport(app=application), base_url="http://testserver"
        ) as client:
            yield application, client
    finally:
        await application.state.db_engine.dispose()


async def _account(client: AsyncClient, path: str, name: str) -> dict[str, str]:
    resp = await client.post(
        f"/api/v1/auth/{path}",
        json={
            "email": f"{name}@example.com",
            "username": name,
            "password": "OwnerPassword123!",
        },
    )
    assert resp.status_code == 201
    return {"Authorization": f"Bearer {resp.json()['access_token']}"}


async def _conversation(
    app: FastAPI, client: AsyncClient, headers: dict[str, str], times: list[datetime]
) -> str:
    conv = (await client.post("/api/v1/conversations", headers=headers, json={})).json()
    async with app.state.db_session_factory() as db:
        for number, created_at in enumerate(times, start=1):
            db.add(
                Message(
                    conversation_id=conv["id"],
                    user_id=conv["user_id"],
                    role="user" if number % 2 else "assistant",
                    content=f"message {number}",
                    created_at=created_at,
                )
            )
        await db.commit()
    return str(conv["id"])


async def _page(
    client: AsyncClient, headers: dict[str, str], conv_id: str, **params: Any
) -> dict[str, Any]:
    resp = await client.get(f"/api/v1/conversations/{conv_id}", headers=headers, params=params)
    assert resp.status_code == 200, resp.text
    body: dict[str, Any] = resp.json()
    return body


@pytest.mark.asyncio
async def test_detail_returns_the_newest_messages_in_reading_order(tmp_path: Path) -> None:
    async for app, client in _make_app(tmp_path / "newest.db"):
        headers = await _account(client, "setup", "owner")
        conv_id = await _conversation(
            app, client, headers, [BASE + timedelta(minutes=i) for i in range(130)]
        )
        body = await _page(client, headers, conv_id)
        assert [m["content"] for m in body["messages"]] == [
            f"message {n}" for n in range(31, 131)
        ]
        assert body["total_messages"] == 130
        assert body["has_more"] is True


@pytest.mark.asyncio
@pytest.mark.parametrize("same_time", [False, True])
async def test_before_walks_back_without_gaps_or_repeats(tmp_path: Path, same_time: bool) -> None:
    async for app, client in _make_app(tmp_path / "walk.db"):
        headers = await _account(client, "setup", "owner")
        times = [BASE if same_time else BASE + timedelta(seconds=i) for i in range(25)]
        conv_id = await _conversation(app, client, headers, times)

        pages: list[list[dict[str, Any]]] = []
        cursor: dict[str, str] = {}
        while True:
            body = await _page(client, headers, conv_id, limit=10, **cursor)
            assert body["total_messages"] == 25
            pages.insert(0, body["messages"])
            if not body["has_more"]:
                break
            assert len(pages) < 5
            cursor = {"before": body["messages"][0]["id"]}

        assert [len(p) for p in pages] == [5, 10, 10]
        walked = [m["id"] for page in pages for m in page]
        full = await _page(client, headers, conv_id, limit=500)
        assert walked == [m["id"] for m in full["messages"]]
        assert len(set(walked)) == 25


@pytest.mark.asyncio
async def test_has_more_is_false_when_the_page_ends_exactly_at_the_start(tmp_path: Path) -> None:
    async for app, client in _make_app(tmp_path / "exact.db"):
        headers = await _account(client, "setup", "owner")
        conv_id = await _conversation(
            app, client, headers, [BASE + timedelta(minutes=i) for i in range(10)]
        )
        body = await _page(client, headers, conv_id, limit=10)
        assert len(body["messages"]) == 10
        assert body["has_more"] is False
        oldest = body["messages"][0]["id"]
        empty = await _page(client, headers, conv_id, before=oldest)
        assert empty["messages"] == []
        assert empty["has_more"] is False


@pytest.mark.asyncio
async def test_cursor_must_belong_to_the_conversation_and_its_owner(tmp_path: Path) -> None:
    async for app, client in _make_app(tmp_path / "cursor.db"):
        owner = await _account(client, "setup", "owner")
        other = await _account(client, "register", "other")
        times = [BASE + timedelta(minutes=i) for i in range(3)]
        conv_id = await _conversation(app, client, owner, times)
        sibling_id = await _conversation(app, client, owner, times)
        foreign_id = await _conversation(app, client, other, times)

        for source, headers in ((sibling_id, owner), (foreign_id, other)):
            foreign = (await _page(client, headers, source))["messages"][1]["id"]
            resp = await client.get(
                f"/api/v1/conversations/{conv_id}", headers=owner, params={"before": foreign}
            )
            assert resp.status_code == 400
            assert resp.json()["error"]["code"] == "INVALID_CURSOR"
        resp = await client.get(
            f"/api/v1/conversations/{conv_id}", headers=owner, params={"before": "missing"}
        )
        assert resp.status_code == 400


@pytest.mark.asyncio
async def test_a_new_conversation_without_messages_is_listed_first(tmp_path: Path) -> None:
    async for app, client in _make_app(tmp_path / "list.db"):
        headers = await _account(client, "setup", "owner")
        ids = [
            (await client.post("/api/v1/conversations", headers=headers, json={})).json()["id"]
            for _ in range(4)
        ]
        async with app.state.db_session_factory() as db:
            for index, conv_id in enumerate(ids):
                conv = (
                    await db.execute(select(Conversation).where(Conversation.id == conv_id))
                ).scalar_one()
                conv.created_at = BASE + timedelta(days=index)
                # The oldest conversation was used last; the newest has no message yet.
                conv.last_message_at = None if index == 3 else BASE + timedelta(days=2 - index)
            await db.commit()

        listed = (await client.get("/api/v1/conversations", headers=headers)).json()
        assert [c["id"] for c in listed["items"]] == [ids[3], ids[0], ids[1], ids[2]]

        first = await client.get(
            "/api/v1/conversations", headers=headers, params={"limit": 2, "offset": 0}
        )
        second = await client.get(
            "/api/v1/conversations", headers=headers, params={"limit": 2, "offset": 2}
        )
        paged = [c["id"] for r in (first, second) for c in r.json()["items"]]
        assert paged == [c["id"] for c in listed["items"]]
        assert second.json()["total"] == 4


@pytest.mark.asyncio
async def test_message_start_carries_the_conversation_title(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async def fake_call(*_: Any, **__: Any) -> Any:
        return llm_adapter.LLMResponse(
            content="Sure.", tool_calls=[], usage=llm_adapter.LLMUsage(model="test-model")
        )

    monkeypatch.setattr("app.api.v1.conversations.call_llm", fake_call)
    async for _app, client in _make_app(tmp_path / "title.db"):
        headers = await _account(client, "setup", "owner")
        saved = await client.put(
            "/api/v1/llm-configs/smart",
            headers=headers,
            json={"provider": "gemini", "model_name": "test-model", "api_key": "unit-test-key"},
        )
        assert saved.status_code == 200, saved.text
        conv = (await client.post("/api/v1/conversations", headers=headers, json={})).json()
        resp = await client.post(
            f"/api/v1/conversations/{conv['id']}/messages",
            headers=headers,
            json={"content": "Plan the garden\nwith details"},
        )
        assert "event: done" in resp.text
        start = resp.text.split("\n\n")[0]
        assert start.startswith("event: message_start")
        assert '"title": "Plan the garden"' in start
