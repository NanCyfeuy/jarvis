"""Behavioral guarantees for memory storage, local time context, and chat replies."""

import json
from pathlib import Path
from typing import Any

import httpx
import pytest

from app.core.database import build_engine, build_session_factory
from app.services import llm_adapter
from app.services.context_builder import build_chat_messages
from app.services.llm_adapter import LLMResponse, LLMToolCall, LLMUsage
from app.services.llm_config import ResolvedLLMConfig
from app.services.tools import dispatch_tool_call
from tests.test_memory_retrieval import _make_client, _setup_owner


async def _save(client: Any, headers: dict[str, str], content: str) -> dict[str, Any]:
    resp = await client.post(
        "/api/v1/memories",
        headers=headers,
        json={"category": "persistent", "content": content},
    )
    assert resp.status_code == 201, resp.text
    return resp.json()


def _sse_events(raw: str) -> list[tuple[str, dict[str, Any]]]:
    events = []
    for block in raw.strip().split("\n\n"):
        name, data = block.split("\n", 1)
        events.append((name.removeprefix("event: "), json.loads(data.removeprefix("data: "))))
    return events


@pytest.mark.anyio
@pytest.mark.parametrize(
    ("first", "second"),
    [
        ("Saya suka kopi", "Saya tidak suka kopi"),
        ("User is allergic to peanuts", "User is not allergic to peanuts"),
        ("Rapat tim jam 8", "Rapat tim jam 9"),
        ("Istri lahir 12 Mei 1995", "Istri lahir 13 Mei 1995"),
        ("Budi lebih tua dari Ani", "Ani lebih tua dari Budi"),
        ("Suka bahasa C++", "Suka bahasa C#"),
        ("Suhu kulkas -5 derajat", "Suhu kulkas 5 derajat"),
    ],
)
async def test_memories_with_different_meaning_are_both_kept(
    tmp_path: Path, first: str, second: str
) -> None:
    async for client, _cfg in _make_client(tmp_path / "distinct.db"):
        headers, _uid = await _setup_owner(client)
        saved_first = await _save(client, headers, first)
        saved_second = await _save(client, headers, second)

        assert saved_second["content"] == second
        assert saved_second["id"] != saved_first["id"]
        listing = (await client.get("/api/v1/memories", headers=headers)).json()
        assert {item["content"] for item in listing["items"]} == {first, second}


@pytest.mark.anyio
@pytest.mark.parametrize(
    ("first", "second"),
    [
        ("Suka kopi hitam tanpa gula", "suka kopi hitam, tanpa gula!"),
        ("User prefers deep work before 10am", "Prefers deep work before 10am."),
    ],
)
async def test_rephrased_duplicates_are_still_merged(
    tmp_path: Path, first: str, second: str
) -> None:
    async for client, _cfg in _make_client(tmp_path / "duplicate.db"):
        headers, _uid = await _setup_owner(client)
        saved_first = await _save(client, headers, first)
        saved_second = await _save(client, headers, second)
        assert saved_second["id"] == saved_first["id"]


@pytest.mark.anyio
@pytest.mark.parametrize(
    ("timezone", "expected_suffix"),
    [("Asia/Jakarta", "+07:00 (Asia/Jakarta)"), ("Mars/Base", "+00:00 (UTC)")],
)
async def test_prompt_local_time_matches_its_timezone_label(
    tmp_path: Path, timezone: str, expected_suffix: str
) -> None:
    async for client, cfg in _make_client(tmp_path / "timezone.db"):
        headers, uid = await _setup_owner(client)
        engine = build_engine(cfg, create_dir=False)
        try:
            async with build_session_factory(engine)() as db:
                from app.services.preference import get_or_create_preference

                pref = await get_or_create_preference(db, uid)
                pref.timezone = timezone
                await db.commit()
                conv = await client.post("/api/v1/conversations", headers=headers, json={})
                messages = await build_chat_messages(
                    db, uid, conv.json()["id"], user_message="Jam berapa?"
                )
        finally:
            await engine.dispose()

        lines = messages[0]["content"].splitlines()
        local_line = next(line for line in lines if line.startswith("User local time:"))
        assert local_line.endswith(expected_suffix)


@pytest.mark.anyio
@pytest.mark.parametrize("answers_without_tools", [True, False])
async def test_chat_always_ends_with_visible_and_persisted_text(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, answers_without_tools: bool
) -> None:
    from app.api.v1 import conversations as conversations_api

    async def _tool_hungry_llm(_config: Any, *_args: Any, **kwargs: Any) -> LLMResponse:
        usage = LLMUsage(model="stub")
        if kwargs.get("allow_tool_calls", True):
            calls = [LLMToolCall(id="c1", name="list_tasks", arguments={})]
            return LLMResponse(content="", tool_calls=calls, usage=usage)
        text = "Tidak ada tugas aktif." if answers_without_tools else ""
        return LLMResponse(content=text, tool_calls=[], usage=usage)

    async for client, _cfg in _make_client(tmp_path / "rounds.db"):
        headers, _uid = await _setup_owner(client)
        await client.put(
            "/api/v1/llm-configs/smart",
            headers=headers,
            json={"provider": "ollama", "model_name": "stub", "base_url": "http://127.0.0.1:1"},
        )
        monkeypatch.setattr(conversations_api, "call_llm", _tool_hungry_llm)
        conv_id = (await client.post("/api/v1/conversations", headers=headers, json={})).json()[
            "id"
        ]
        resp = await client.post(
            f"/api/v1/conversations/{conv_id}/messages",
            headers=headers,
            json={"content": "Cek semua tugas saya"},
        )
        events = _sse_events(resp.text)
        streamed = "".join(data["delta"] for name, data in events if name == "token")
        assert streamed.strip()
        if answers_without_tools:
            assert streamed == "Tidak ada tugas aktif."
        assert events[-1][0] == "done"

        detail = (await client.get(f"/api/v1/conversations/{conv_id}", headers=headers)).json()
        assert detail["messages"][-1]["role"] == "assistant"
        assert detail["messages"][-1]["content"] == streamed


@pytest.mark.anyio
@pytest.mark.parametrize("tool_name", ["list_tasks", "list_reminders", "search_memories"])
async def test_read_tools_accept_null_limit(tmp_path: Path, tool_name: str) -> None:
    async for client, cfg in _make_client(tmp_path / "limits.db"):
        _headers, uid = await _setup_owner(client)
        engine = build_engine(cfg, create_dir=False)
        try:
            async with build_session_factory(engine)() as db:
                result = await dispatch_tool_call(
                    db, uid, tool_name=tool_name, arguments={"query": "kopi", "limit": None}
                )
        finally:
            await engine.dispose()
        assert result.state == "completed", result.summary


@pytest.mark.anyio
@pytest.mark.parametrize(
    ("provider", "field", "expected"),
    [
        ("openai", "tool_choice", "none"),
        ("gemini", "toolConfig", {"functionCallingConfig": {"mode": "NONE"}}),
        ("anthropic", "tool_choice", {"type": "none"}),
    ],
)
async def test_tool_calls_can_be_disabled_while_tools_stay_declared(
    monkeypatch: pytest.MonkeyPatch, provider: str, field: str, expected: Any
) -> None:
    sent: list[dict[str, Any]] = []

    def _capture(request: httpx.Request) -> httpx.Response:
        sent.append(json.loads(request.content))
        return httpx.Response(200, json={})

    original_client = httpx.AsyncClient
    monkeypatch.setattr(
        llm_adapter.httpx,
        "AsyncClient",
        lambda **_kwargs: original_client(transport=httpx.MockTransport(_capture)),
    )
    config = ResolvedLLMConfig(
        slot="smart",
        provider=provider,
        model_name="stub",
        api_key="demo-value",
        base_url=None,
        source="env",
    )
    tools = [{"name": "list_tasks", "parameters": {"type": "object", "properties": {}}}]
    messages = [{"role": "user", "content": "hi"}]

    await llm_adapter.call_llm(config, messages, tools=tools)
    await llm_adapter.call_llm(config, messages, tools=tools, allow_tool_calls=False)

    assert field not in sent[0]
    assert sent[1]["tools"]
    assert sent[1][field] == expected
