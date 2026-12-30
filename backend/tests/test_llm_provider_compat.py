"""Requests sent to each LLM provider match what current models accept."""

import json
from pathlib import Path
from typing import Any

import httpx
import pytest

from app.core.config import Settings
from app.services.tools import ASSISTANT_TOOLS
from tests.test_memory_retrieval import _make_client, _setup_owner

PROVIDERS = ["gemini", "openai", "openrouter", "ollama", "anthropic"]
REPO_ROOT = Path(__file__).resolve().parents[2]


def _text_reply(url: str, text: str) -> dict[str, Any]:
    if ":generateContent" in url:
        return {"candidates": [{"content": {"role": "model", "parts": [{"text": text}]}}]}
    if url.endswith("/messages"):
        return {"content": [{"type": "text", "text": text}], "stop_reason": "end_turn"}
    return {"choices": [{"message": {"role": "assistant", "content": text}}]}


class _Provider:
    """Stands in for the provider's HTTP API; replies in order, then with plain text."""

    def __init__(self, monkeypatch: pytest.MonkeyPatch, replies: list[dict[str, Any]]) -> None:
        self.urls: list[str] = []
        self.bodies: list[dict[str, Any]] = []
        self._replies = list(replies)
        original_client = httpx.AsyncClient
        monkeypatch.setattr(
            httpx,
            "AsyncClient",
            lambda **_kwargs: original_client(transport=httpx.MockTransport(self._handle)),
        )

    def _handle(self, request: httpx.Request) -> httpx.Response:
        self.urls.append(str(request.url))
        self.bodies.append(json.loads(request.content))
        reply = self._replies.pop(0) if self._replies else _text_reply(self.urls[-1], "Selesai.")
        return httpx.Response(200, json=reply)


async def _configure(
    client: Any, headers: dict[str, str], provider: str, slot: str = "smart", base_url: str = ""
) -> None:
    resp = await client.put(
        f"/api/v1/llm-configs/{slot}",
        headers=headers,
        json={
            "provider": provider,
            "model_name": "stub-model",
            "api_key": "demo-value",
            "base_url": base_url or None,
        },
    )
    assert resp.status_code == 200, resp.text


async def _chat(
    client: Any, headers: dict[str, str], text: str = "Apa saja tugas dan pengingat saya?"
) -> str:
    conv = (await client.post("/api/v1/conversations", headers=headers, json={})).json()
    resp = await client.post(
        f"/api/v1/conversations/{conv['id']}/messages",
        headers=headers,
        json={"content": text},
    )
    assert "event: done" in resp.text, resp.text
    detail = (await client.get(f"/api/v1/conversations/{conv['id']}", headers=headers)).json()
    return detail["messages"][-1]["content"]


def _keys(value: Any) -> set[str]:
    if isinstance(value, dict):
        return set(value) | {key for item in value.values() for key in _keys(item)}
    if isinstance(value, list):
        return {key for item in value for key in _keys(item)}
    return set()


@pytest.mark.anyio
async def test_gemini_tool_turns_are_returned_exactly_as_received(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    first_turn = [
        {"text": "", "thoughtSignature": "sig-empty"},
        {
            "functionCall": {"id": "fc-1", "name": "list_tasks", "args": {"limit": 5}},
            "thoughtSignature": "sig-a",
        },
        {"functionCall": {"id": "fc-2", "name": "list_reminders", "args": {}}},
    ]
    second_turn = [
        {
            "functionCall": {"name": "search_memories", "args": {"query": "kopi"}},
            "thoughtSignature": "sig-b",
        }
    ]
    async for client, _cfg in _make_client(tmp_path / "gemini.db"):
        headers, _uid = await _setup_owner(client)
        await _configure(client, headers, "gemini")
        api = _Provider(
            monkeypatch,
            [
                {"candidates": [{"content": {"role": "model", "parts": first_turn}}]},
                {"candidates": [{"content": {"role": "model", "parts": second_turn}}]},
            ],
        )
        assert await _chat(client, headers) == "Selesai."

        contents = api.bodies[2]["contents"]
        assert [c["role"] for c in contents] == ["user", "model", "user", "model", "user"]
        assert contents[1]["parts"] == first_turn
        assert contents[3]["parts"] == second_turn
        results = [part["functionResponse"] for part in contents[2]["parts"]]
        assert [(r["id"], r["name"]) for r in results] == [
            ("fc-1", "list_tasks"),
            ("fc-2", "list_reminders"),
        ]
        last_result = contents[4]["parts"][0]["functionResponse"]
        assert last_result["name"] == "search_memories"
        assert "id" not in last_result


@pytest.mark.anyio
async def test_anthropic_tool_turns_are_returned_exactly_as_received(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    turn = [
        {"type": "thinking", "thinking": "", "signature": "sig-a"},
        {"type": "redacted_thinking", "data": "opaque"},
        {"type": "text", "text": "Saya cek dulu."},
        {"type": "tool_use", "id": "tu-1", "name": "list_tasks", "input": {}},
        {"type": "tool_use", "id": "tu-2", "name": "list_reminders", "input": {}},
    ]
    async for client, _cfg in _make_client(tmp_path / "anthropic.db"):
        headers, _uid = await _setup_owner(client)
        await _configure(client, headers, "anthropic")
        api = _Provider(monkeypatch, [{"content": turn, "stop_reason": "tool_use"}])
        assert await _chat(client, headers) == "Selesai."

        messages = api.bodies[1]["messages"]
        assert [m["role"] for m in messages] == ["user", "assistant", "user"]
        assert messages[1]["content"] == turn
        assert [(b["type"], b["tool_use_id"]) for b in messages[2]["content"]] == [
            ("tool_result", "tu-1"),
            ("tool_result", "tu-2"),
        ]


@pytest.mark.anyio
async def test_openrouter_reasoning_details_are_returned_with_tool_calls(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    details = [{"type": "reasoning.encrypted", "data": "opaque", "id": "r1", "index": 0}]
    tool_calls = [
        {"id": "c1", "type": "function", "function": {"name": "list_tasks", "arguments": "{}"}}
    ]
    message = {
        "role": "assistant",
        "content": None,
        "tool_calls": tool_calls,
        "reasoning_details": details,
    }
    async for client, _cfg in _make_client(tmp_path / "openrouter.db"):
        headers, _uid = await _setup_owner(client)
        await _configure(client, headers, "openrouter")
        api = _Provider(monkeypatch, [{"choices": [{"message": message}]}])
        assert await _chat(client, headers) == "Selesai."

        assistant, result = api.bodies[1]["messages"][-2:]
        assert assistant["role"] == "assistant"
        assert assistant["reasoning_details"] == details
        assert assistant["tool_calls"] == tool_calls
        assert (result["role"], result["tool_call_id"]) == ("tool", "c1")


@pytest.mark.anyio
async def test_gemini_thought_parts_are_not_shown_as_the_answer(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    parts = [{"text": "Menimbang jawaban", "thought": True}, {"text": "Tidak ada tugas."}]
    async for client, _cfg in _make_client(tmp_path / "thought.db"):
        headers, _uid = await _setup_owner(client)
        await _configure(client, headers, "gemini")
        _Provider(monkeypatch, [{"candidates": [{"content": {"parts": parts}}]}])
        assert await _chat(client, headers) == "Tidak ada tugas."


@pytest.mark.anyio
@pytest.mark.parametrize("provider", PROVIDERS)
async def test_every_request_omits_sampling_and_leaves_room_for_reasoning(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, provider: str
) -> None:
    async for client, _cfg in _make_client(tmp_path / "params.db"):
        headers, _uid = await _setup_owner(client)
        await _configure(client, headers, provider)
        await _configure(client, headers, provider, slot="fast")
        api = _Provider(monkeypatch, [])
        await _chat(client, headers)
        await client.get("/api/v1/briefings/today", headers=headers)
        for slot in ("smart", "fast"):
            tested = await client.post(f"/api/v1/llm-configs/{slot}/test", headers=headers)
            assert tested.json()["ok"] is True

        # chat, memory extraction, briefing, and one connection test per slot
        assert len(api.bodies) == 5
        for body in api.bodies:
            assert not _keys(body) & {"temperature", "top_p", "top_k", "topP", "topK"}
            if provider == "gemini":
                limit = body["generationConfig"]["maxOutputTokens"]
            elif provider == "openai":
                assert "max_tokens" not in body
                limit = body["max_completion_tokens"]
            else:
                limit = body["max_tokens"]
            assert limit >= 4096


@pytest.mark.anyio
@pytest.mark.parametrize(
    ("provider", "base_url"),
    [(provider, "") for provider in PROVIDERS]
    + [
        ("ollama", "http://localhost:11434/v1"),
        ("anthropic", "https://proxy.example/v1"),
        ("anthropic", "https://proxy.example/"),
    ],
)
async def test_connection_test_sends_the_same_request_shape_as_chat(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, provider: str, base_url: str
) -> None:
    prompt_fields = {"messages", "contents", "system", "systemInstruction"}
    async for client, _cfg in _make_client(tmp_path / "shape.db"):
        headers, _uid = await _setup_owner(client)
        await _configure(client, headers, provider, base_url=base_url)
        api = _Provider(monkeypatch, [])
        # Only a chat about the journal gets every tool.
        await _chat(client, headers, "Apa isi jurnal saya?")
        tested = await client.post("/api/v1/llm-configs/smart/test", headers=headers)
        assert tested.json()["ok"] is True

        chat_url, test_url = api.urls
        assert test_url == chat_url
        assert "/v1/v1" not in chat_url
        chat_body, test_body = (
            {key: value for key, value in body.items() if key not in prompt_fields}
            for body in api.bodies
        )
        assert test_body == chat_body
        tool_names = json.dumps(test_body["tools"])
        assert all(tool["name"] in tool_names for tool in ASSISTANT_TOOLS)


def test_default_models_are_available_ones(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("JARVIS_LLM_SMART_MODEL", raising=False)
    monkeypatch.delenv("JARVIS_LLM_FAST_MODEL", raising=False)
    defaults = Settings(_env_file=None)
    assert defaults.jarvis_llm_smart_model == "gemini-3.5-flash-lite"
    assert defaults.jarvis_llm_fast_model == "gemini-3.5-flash-lite"
    for name in (".env.example", "render.yaml", "docs/DEPLOY_FREE.md"):
        text = (REPO_ROOT / name).read_text(encoding="utf-8")
        assert "gemini-3.5-flash-lite" in text, name
        assert "gemini-2.5-flash" not in text, name


@pytest.mark.anyio
@pytest.mark.parametrize("provider", PROVIDERS)
@pytest.mark.parametrize("failure", ["rejected", "timeout"])
async def test_provider_failures_are_explained_without_leaking_the_key(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, provider: str, failure: str
) -> None:
    def _fail(request: httpx.Request) -> httpx.Response:
        if failure == "timeout":
            raise httpx.ReadTimeout("", request=request)
        return httpx.Response(401, json={"error": {"message": "Invalid key demo-value"}})

    original_client = httpx.AsyncClient
    async for client, _cfg in _make_client(tmp_path / "failure.db"):
        headers, _uid = await _setup_owner(client)
        await _configure(client, headers, provider)
        conv = (await client.post("/api/v1/conversations", headers=headers, json={})).json()
        monkeypatch.setattr(
            httpx,
            "AsyncClient",
            lambda **_kwargs: original_client(transport=httpx.MockTransport(_fail)),
        )
        tested = await client.post("/api/v1/llm-configs/smart/test", headers=headers)
        chat = await client.post(
            f"/api/v1/conversations/{conv['id']}/messages", headers=headers, json={"content": "Hai"}
        )

        assert tested.status_code == 200
        assert tested.json()["ok"] is False
        error = json.loads(chat.text.strip().split("\n\n")[-1].split("data: ", 1)[1])
        expected = "401" if failure == "rejected" else "ReadTimeout"
        assert expected in tested.json()["message"]
        assert expected in error["message"]
        assert "demo-value" not in tested.text + chat.text


@pytest.mark.anyio
async def test_connection_test_does_not_run_requested_tools(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    call = {"functionCall": {"name": "create_task", "args": {"title": "Tidak boleh ada"}}}
    async for client, _cfg in _make_client(tmp_path / "inert.db"):
        headers, _uid = await _setup_owner(client)
        await _configure(client, headers, "gemini")
        _Provider(monkeypatch, [{"candidates": [{"content": {"role": "model", "parts": [call]}}]}])
        tested = await client.post("/api/v1/llm-configs/smart/test", headers=headers)
        assert tested.json()["ok"] is True
        assert (await client.get("/api/v1/tasks", headers=headers)).json()["total"] == 0


@pytest.mark.anyio
@pytest.mark.parametrize(
    ("provider", "status", "message", "reason"),
    [
        ("gemini", 400, "API key not valid. Please pass a valid API key.", "key"),
        ("openai", 401, "Incorrect API key provided", "key"),
        ("gemini", 403, "Your project has been denied access", "refused"),
        ("openai", 429, "Rate limit reached for requests", "quota"),
        ("openrouter", 402, "Insufficient credits", "quota"),
        ("anthropic", 400, "You have reached your API usage limits", "quota"),
        ("anthropic", 404, "model: stub-model", "model"),
        ("anthropic", 529, "Overloaded", "busy"),
        ("openai", 400, "Unknown parameter", "other"),
        ("gemini", None, "", "network"),
    ],
)
async def test_a_key_is_checked_with_one_request_before_it_is_saved(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
    provider: str,
    status: int | None,
    message: str,
    reason: str,
) -> None:
    requests: list[httpx.Request] = []

    def _fail(request: httpx.Request) -> httpx.Response:
        requests.append(request)
        if status is None:
            raise httpx.ConnectError("no route", request=request)
        return httpx.Response(status, json={"error": {"message": message}})

    original_client = httpx.AsyncClient
    candidate = {"provider": provider, "model_name": "stub-model", "api_key": "demo-new-key"}
    async for client, _cfg in _make_client(tmp_path / "check.db"):
        headers, _uid = await _setup_owner(client)
        await _configure(client, headers, "ollama")
        monkeypatch.setattr(
            httpx,
            "AsyncClient",
            lambda **_kwargs: original_client(transport=httpx.MockTransport(_fail)),
        )
        tested = await client.post(
            "/api/v1/llm-configs/smart/test", headers=headers, json=candidate
        )
        assert tested.status_code == 200
        assert (tested.json()["ok"], tested.json()["reason"]) == (False, reason)
        assert len(requests) == 1
        stored = (await client.get("/api/v1/llm-configs", headers=headers)).json()["items"][0]
        assert stored["provider"] == "ollama"


@pytest.mark.anyio
async def test_a_check_needs_something_that_can_be_a_key(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "nokey.db"):
        headers, _uid = await _setup_owner(client)
        api = _Provider(monkeypatch, [])
        candidate = {"provider": "gemini", "model_name": "stub-model"}
        url = "/api/v1/llm-configs/smart/test"
        missing = await client.post(url, headers=headers, json=candidate)
        assert missing.status_code == 400
        assert missing.json()["error"]["code"] == "API_KEY_REQUIRED"
        text = await client.post(
            url, headers=headers, json={**candidate, "api_key": "two words\nand a line"}
        )
        assert text.json()["reason"] == "key"
        assert "two words" not in text.text
        assert api.urls == []
        good = await client.post(url, headers=headers, json={**candidate, "api_key": "demo-key"})
        assert good.json()["ok"] is True
        assert good.json()["reason"] is None


@pytest.mark.anyio
@pytest.mark.parametrize(
    ("provider", "model", "effort"),
    [
        ("openai", "gpt-6-luna", "none"),
        ("openai", "gpt-5.6-terra", "none"),
        ("openai", "other-model", None),
        ("openrouter", "gpt-6-luna", None),
    ],
)
async def test_openai_models_that_refuse_tools_while_reasoning(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, provider: str, model: str, effort: str | None
) -> None:
    async for client, _cfg in _make_client(tmp_path / "effort.db"):
        headers, _uid = await _setup_owner(client)
        api = _Provider(monkeypatch, [])
        await client.post(
            "/api/v1/llm-configs/smart/test",
            headers=headers,
            json={"provider": provider, "model_name": model, "api_key": "demo-key"},
        )
        assert api.bodies[0].get("reasoning_effort") == effort
