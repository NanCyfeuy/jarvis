"""Acceptance tests for live-LLM UX honesty (weekday + pending approval) and HTTP 429/503 retry."""

from datetime import UTC, datetime
from pathlib import Path
from typing import Any
from zoneinfo import ZoneInfo

import httpx
import pytest

from app.core.database import build_engine, build_session_factory
from app.services import llm_adapter
from app.services.context_builder import build_chat_messages
from app.services.llm_adapter import LLMError, call_llm
from app.services.llm_config import ResolvedLLMConfig
from app.services.tools import dispatch_tool_call
from tests.test_memory_retrieval import _make_client, _setup_owner


def _ok_body(provider: str, text: str = "Siap.") -> dict[str, Any]:
    if provider == "gemini":
        return {"candidates": [{"content": {"role": "model", "parts": [{"text": text}]}}]}
    if provider == "anthropic":
        return {"content": [{"type": "text", "text": text}], "stop_reason": "end_turn"}
    return {"choices": [{"message": {"role": "assistant", "content": text}}]}


@pytest.mark.anyio
async def test_system_prompt_includes_local_weekday_and_pending_approval_rule(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "weekday_prompt.db"
    async for client, cfg in _make_client(db_path):
        headers, uid = await _setup_owner(client)
        conv = (await client.post("/api/v1/conversations", headers=headers, json={})).json()

        engine = build_engine(cfg)
        session_factory = build_session_factory(engine)
        try:
            async with session_factory() as db:
                from app.services.preference import get_or_create_preference

                pref = await get_or_create_preference(db, uid)
                pref.timezone = "Asia/Jakarta"
                await db.commit()
                messages = await build_chat_messages(
                    db, uid, conv["id"], user_message="Hari apa sekarang?"
                )
        finally:
            await engine.dispose()

        system_text = messages[0]["content"]
        lines = system_text.splitlines()
        local_line = next(line for line in lines if line.startswith("User local time:"))
        expected_weekday = datetime.now(UTC).astimezone(ZoneInfo("Asia/Jakarta")).strftime("%A")
        assert expected_weekday in local_line, local_line
        assert local_line.endswith("(Asia/Jakarta)"), local_line

        lower = system_text.lower()
        assert "pending" in lower and "approval" in lower, system_text
        assert "not been executed" in lower or "not executed" in lower, system_text


@pytest.mark.anyio
async def test_write_tool_pending_output_marks_unexecuted_and_requires_approval(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "pending_tool_output.db"
    async for client, cfg in _make_client(db_path):
        headers, uid = await _setup_owner(client)
        conv = (await client.post("/api/v1/conversations", headers=headers, json={})).json()
        task = (
            await client.post("/api/v1/tasks", headers=headers, json={"title": "Beli kopi"})
        ).json()

        engine = build_engine(cfg)
        session_factory = build_session_factory(engine)
        try:
            async with session_factory() as db:
                exec_res = await dispatch_tool_call(
                    db,
                    uid,
                    conversation_id=conv["id"],
                    tool_name="create_task",
                    arguments={"title": "Beli teh"},
                )
                assert exec_res.state == "completed"
                assert exec_res.output["status"] == "executed"
                assert exec_res.output["executed"] is True
                assert exec_res.output["requires_user_approval"] is False

                pend_res = await dispatch_tool_call(
                    db,
                    uid,
                    conversation_id=conv["id"],
                    tool_name="delete_task",
                    arguments={"task_id": task["id"], "reason": "Permintaan user"},
                )
                assert pend_res.state == "completed"
                assert pend_res.output["status"] == "pending"
                assert pend_res.output["executed"] is False
                assert pend_res.output["requires_user_approval"] is True
                note = str(pend_res.output.get("note") or "").lower()
                assert "not executed" in note and "approval" in note, pend_res.output
        finally:
            await engine.dispose()


@pytest.mark.anyio
@pytest.mark.parametrize("provider", ["gemini", "openai", "anthropic"])
async def test_call_llm_retries_transient_503_and_429_across_providers(
    monkeypatch: pytest.MonkeyPatch, provider: str
) -> None:
    statuses = [503, 429, 200]
    calls = 0
    sleeps: list[float] = []

    def _handler(_request: httpx.Request) -> httpx.Response:
        nonlocal calls
        calls += 1
        code = statuses.pop(0)
        if code == 200:
            return httpx.Response(200, json=_ok_body(provider, f"ok-{provider}"))
        return httpx.Response(code, json={"error": {"message": "temporary busy"}})

    async def _fake_sleep(delay: float) -> None:
        sleeps.append(delay)

    original_client = httpx.AsyncClient
    monkeypatch.setattr(
        llm_adapter.httpx,
        "AsyncClient",
        lambda **_kwargs: original_client(transport=httpx.MockTransport(_handler)),
    )
    monkeypatch.setattr(llm_adapter.asyncio, "sleep", _fake_sleep)

    cfg = ResolvedLLMConfig(
        slot="smart",
        provider=provider,
        model_name="stub-model",
        base_url=None,
        api_key="demo-retry-key",
        source="env",
    )
    resp = await call_llm(cfg, [{"role": "user", "content": "hi"}])
    assert resp.content == f"ok-{provider}"
    assert calls == 3
    assert len(sleeps) == 2
    assert all(d > 0 for d in sleeps)


@pytest.mark.anyio
async def test_call_llm_respects_retry_after_header_capped(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    responses = [
        httpx.Response(429, headers={"Retry-After": "3"}, json={"error": "rate limit"}),
        httpx.Response(503, headers={"Retry-After": "999"}, json={"error": "busy"}),
        httpx.Response(200, json=_ok_body("gemini", "recovered")),
    ]
    sleeps: list[float] = []

    def _handler(_request: httpx.Request) -> httpx.Response:
        return responses.pop(0)

    async def _fake_sleep(delay: float) -> None:
        sleeps.append(delay)

    original_client = httpx.AsyncClient
    monkeypatch.setattr(
        llm_adapter.httpx,
        "AsyncClient",
        lambda **_kwargs: original_client(transport=httpx.MockTransport(_handler)),
    )
    monkeypatch.setattr(llm_adapter.asyncio, "sleep", _fake_sleep)

    cfg = ResolvedLLMConfig(
        slot="smart",
        provider="gemini",
        model_name="gemini-3.5-flash-lite",
        base_url=None,
        api_key="demo-retry-after-key",
        source="env",
    )
    resp = await call_llm(cfg, [{"role": "user", "content": "hi"}])
    assert resp.content == "recovered"
    assert len(sleeps) == 2
    assert sleeps[0] == pytest.approx(3.0, abs=0.01)
    assert 0 < sleeps[1] <= 10.0


@pytest.mark.anyio
async def test_call_llm_raises_after_exhausting_retries_on_persistent_503(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    calls = 0
    sleeps: list[float] = []
    secret = "demo-secret-never-leak-503"

    def _handler(_request: httpx.Request) -> httpx.Response:
        nonlocal calls
        calls += 1
        return httpx.Response(503, text=f"overloaded for key {secret}")

    async def _fake_sleep(delay: float) -> None:
        sleeps.append(delay)

    original_client = httpx.AsyncClient
    monkeypatch.setattr(
        llm_adapter.httpx,
        "AsyncClient",
        lambda **_kwargs: original_client(transport=httpx.MockTransport(_handler)),
    )
    monkeypatch.setattr(llm_adapter.asyncio, "sleep", _fake_sleep)

    cfg = ResolvedLLMConfig(
        slot="smart",
        provider="gemini",
        model_name="gemini-3.5-flash-lite",
        base_url=None,
        api_key=secret,
        source="env",
    )
    with pytest.raises(LLMError) as exc_info:
        await call_llm(cfg, [{"role": "user", "content": "hi"}], max_retries=2)

    assert exc_info.value.code == "LLM_PROVIDER_ERROR"
    assert "HTTP 503" in exc_info.value.message
    assert secret not in exc_info.value.message
    assert calls == 3
    assert len(sleeps) == 2


@pytest.mark.anyio
@pytest.mark.parametrize("status_code", [400, 401, 404])
async def test_call_llm_does_not_retry_non_transient_client_errors(
    monkeypatch: pytest.MonkeyPatch, status_code: int
) -> None:
    calls = 0
    sleeps: list[float] = []

    def _handler(_request: httpx.Request) -> httpx.Response:
        nonlocal calls
        calls += 1
        return httpx.Response(status_code, json={"error": {"message": "client error"}})

    async def _fake_sleep(delay: float) -> None:
        sleeps.append(delay)

    original_client = httpx.AsyncClient
    monkeypatch.setattr(
        llm_adapter.httpx,
        "AsyncClient",
        lambda **_kwargs: original_client(transport=httpx.MockTransport(_handler)),
    )
    monkeypatch.setattr(llm_adapter.asyncio, "sleep", _fake_sleep)

    cfg = ResolvedLLMConfig(
        slot="smart",
        provider="gemini",
        model_name="gemini-3.5-flash-lite",
        base_url=None,
        api_key="demo-client-err-key",
        source="env",
    )
    with pytest.raises(LLMError) as exc_info:
        await call_llm(cfg, [{"role": "user", "content": "hi"}])

    assert f"HTTP {status_code}" in exc_info.value.message
    assert calls == 1
    assert sleeps == []
