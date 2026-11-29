import json
import os
import subprocess
import sys
from collections.abc import AsyncGenerator
from pathlib import Path
from typing import Any

import httpx
import pytest
from cryptography.fernet import Fernet
from httpx import ASGITransport, AsyncClient

from app.core.config import Settings
from app.main import create_app

BACKEND_DIR = Path(__file__).resolve().parents[1]
ALEMBIC_INI = BACKEND_DIR / "alembic.ini"


def _run_alembic_upgrade(db_path: Path) -> None:
    env = os.environ.copy()
    env["DATABASE_URL"] = f"sqlite+aiosqlite:///{db_path.as_posix()}"
    result = subprocess.run(
        [sys.executable, "-m", "alembic", "-c", str(ALEMBIC_INI), "upgrade", "head"],
        cwd=str(BACKEND_DIR),
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )
    assert result.returncode == 0, f"alembic upgrade failed:\n{result.stdout}\n{result.stderr}"


async def _make_client(
    db_path: Path,
    *,
    allow_signup: bool = False,
) -> AsyncGenerator[AsyncClient, None]:
    _run_alembic_upgrade(db_path)
    cfg = Settings(
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="unit-test-signing-material-minimum-32-chars",
        jarvis_encryption_key=Fernet.generate_key().decode("utf-8"),
        allow_signup=allow_signup,
    )
    application = create_app(settings=cfg)
    try:
        async with AsyncClient(
            transport=ASGITransport(app=application),
            base_url="http://testserver",
        ) as client:
            yield client
    finally:
        db_engine = getattr(application.state, "db_engine", None)
        if db_engine is not None:
            await db_engine.dispose()


async def _setup_owner(client: AsyncClient) -> dict[str, str]:
    resp = await client.post(
        "/api/v1/auth/setup",
        json={
            "email": "owner@example.com",
            "username": "owner",
            "password": "OwnerPassword123!",
        },
    )
    assert resp.status_code == 201
    return {"Authorization": f"Bearer {resp.json()['access_token']}"}


async def _register_user(client: AsyncClient, email: str, username: str) -> dict[str, str]:
    resp = await client.post(
        "/api/v1/auth/register",
        json={
            "email": email,
            "username": username,
            "password": "UserPassword123!",
        },
    )
    assert resp.status_code == 201
    return {"Authorization": f"Bearer {resp.json()['access_token']}"}


def _parse_sse(raw_body: str) -> list[tuple[str, dict[str, Any]]]:
    events: list[tuple[str, dict[str, Any]]] = []
    normalized = raw_body.replace("\r\n", "\n")
    for block in normalized.split("\n\n"):
        block = block.strip()
        if not block:
            continue
        event_name = "message"
        data_lines: list[str] = []
        for line in block.split("\n"):
            if line.startswith("event:"):
                event_name = line[len("event:") :].strip()
            elif line.startswith("data:"):
                data_lines.append(line[len("data:") :].strip())
        if data_lines:
            events.append((event_name, json.loads("\n".join(data_lines))))
    return events


@pytest.mark.asyncio
async def test_conversations_crud_auth_and_user_isolation(tmp_path: Path) -> None:
    db_path = tmp_path / "conv_crud.db"
    async for client in _make_client(db_path, allow_signup=True):
        assert (await client.get("/api/v1/conversations")).status_code == 401

        owner_headers = await _setup_owner(client)
        user2_headers = await _register_user(client, "user2@example.com", "user2")

        c1 = await client.post(
            "/api/v1/conversations",
            headers=owner_headers,
            json={"title": "Morning Planning"},
        )
        assert c1.status_code == 201
        conv = c1.json()
        assert conv["title"] == "Morning Planning"

        listed = await client.get("/api/v1/conversations", headers=owner_headers)
        assert listed.status_code == 200
        assert listed.json()["total"] == 1
        assert listed.json()["items"][0]["id"] == conv["id"]

        detail = await client.get(f"/api/v1/conversations/{conv['id']}", headers=owner_headers)
        assert detail.status_code == 200
        assert detail.json()["messages"] == []

        assert (
            await client.get(f"/api/v1/conversations/{conv['id']}", headers=user2_headers)
        ).status_code == 404
        assert (
            await client.post(
                f"/api/v1/conversations/{conv['id']}/messages",
                headers=user2_headers,
                json={"content": "Hello"},
            )
        ).status_code == 404
        assert (
            await client.delete(f"/api/v1/conversations/{conv['id']}", headers=user2_headers)
        ).status_code == 404

        del_resp = await client.delete(f"/api/v1/conversations/{conv['id']}", headers=owner_headers)
        assert del_resp.status_code == 204
        assert (
            await client.get(f"/api/v1/conversations/{conv['id']}", headers=owner_headers)
        ).status_code == 404


@pytest.mark.asyncio
async def test_chat_requires_llm_config_and_streams_gemini_with_active_context(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    from app.services import llm_adapter

    db_path = tmp_path / "chat_gemini.db"
    gemini_secret = "demo-gemini-chat-9988"
    captured_payloads: list[dict[str, Any]] = []
    captured_headers: list[dict[str, str]] = []
    orig_async_client = httpx.AsyncClient

    def _gemini_handler(request: httpx.Request) -> httpx.Response:
        captured_headers.append(dict(request.headers))
        captured_payloads.append(json.loads(request.content.decode("utf-8")))
        return httpx.Response(
            200,
            json={
                "candidates": [
                    {
                        "content": {
                            "role": "model",
                            "parts": [{"text": "Hello from JARVIS on Gemini!"}],
                        }
                    }
                ],
                "usageMetadata": {
                    "promptTokenCount": 42,
                    "candidatesTokenCount": 9,
                },
            },
        )

    async for client in _make_client(db_path):
        headers = await _setup_owner(client)
        conv = (await client.post("/api/v1/conversations", headers=headers, json={})).json()

        unconf = await client.post(
            f"/api/v1/conversations/{conv['id']}/messages",
            headers=headers,
            json={"content": "Hi JARVIS"},
        )
        assert unconf.status_code == 400
        assert unconf.json()["error"]["code"] == "LLM_NOT_CONFIGURED"

        await client.put(
            "/api/v1/llm-configs/smart",
            headers=headers,
            json={
                "provider": "gemini",
                "model_name": "gemini-2.5-flash",
                "api_key": gemini_secret,
            },
        )

        await client.post(
            "/api/v1/memories",
            headers=headers,
            json={"category": "profile", "content": "Lives in Bali and prefers short replies"},
        )
        await client.post(
            "/api/v1/memories",
            headers=headers,
            json={
                "category": "profile",
                "content": "INACTIVE_SECRET_MEMORY_SHOULD_NOT_APPEAR",
                "is_active": False,
            },
        )
        await client.post(
            "/api/v1/tasks",
            headers=headers,
            json={"title": "Prepare demo slides", "priority": "high"},
        )

        monkeypatch.setattr(
            llm_adapter.httpx,
            "AsyncClient",
            lambda *args, **kwargs: orig_async_client(
                transport=httpx.MockTransport(_gemini_handler),
                timeout=kwargs.get("timeout", 60.0),
            ),
        )

        resp = await client.post(
            f"/api/v1/conversations/{conv['id']}/messages",
            headers=headers,
            json={"content": "What should I focus on?"},
        )
        assert resp.status_code == 200
        assert resp.headers["content-type"].startswith("text/event-stream")
        assert gemini_secret not in resp.text

        events = _parse_sse(resp.text)
        event_names = [name for name, _ in events]
        assert "message_start" in event_names
        assert "token" in event_names
        assert event_names[-1] == "done"

        streamed_text = "".join(data["delta"] for name, data in events if name == "token")
        assert streamed_text == "Hello from JARVIS on Gemini!"

        done_data = events[-1][1]
        assert done_data["usage"]["model"] == "gemini-2.5-flash"
        assert done_data["usage"]["prompt_tokens"] == 42

        assert len(captured_payloads) == 1
        assert captured_headers[0].get("x-goog-api-key") == gemini_secret
        serialized_req = json.dumps(captured_payloads[0])
        assert "Lives in Bali" in serialized_req
        assert "Prepare demo slides" in serialized_req
        assert "INACTIVE_SECRET_MEMORY_SHOULD_NOT_APPEAR" not in serialized_req

        detail = (
            await client.get(f"/api/v1/conversations/{conv['id']}", headers=headers)
        ).json()
        assert len(detail["messages"]) == 2
        assert detail["messages"][0]["role"] == "user"
        assert detail["messages"][1]["role"] == "assistant"
        assert detail["messages"][1]["content"] == "Hello from JARVIS on Gemini!"


@pytest.mark.asyncio
async def test_chat_tool_calling_level4_and_level3_over_openai(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    from app.services import llm_adapter

    db_path = tmp_path / "chat_tools.db"
    orig_async_client = httpx.AsyncClient

    async for client in _make_client(db_path):
        headers = await _setup_owner(client)
        existing_task = (
            await client.post(
                "/api/v1/tasks",
                headers=headers,
                json={"title": "Old draft"},
            )
        ).json()
        conv = (await client.post("/api/v1/conversations", headers=headers, json={})).json()

        await client.put(
            "/api/v1/llm-configs/smart",
            headers=headers,
            json={
                "provider": "openai",
                "model_name": "gpt-4o",
                "api_key": "demo-openai-tool-key-1234",
            },
        )

        call_count = 0
        existing_task_id = existing_task["id"]

        def _openai_handler(
            request: httpx.Request,
            target_id: str = existing_task_id,
        ) -> httpx.Response:
            nonlocal call_count
            call_count += 1
            if call_count == 1:
                return httpx.Response(
                    200,
                    json={
                        "choices": [
                            {
                                "message": {
                                    "role": "assistant",
                                    "content": "",
                                    "tool_calls": [
                                        {
                                            "id": "call_create_1",
                                            "type": "function",
                                            "function": {
                                                "name": "create_task",
                                                "arguments": json.dumps(
                                                    {
                                                        "title": "Book flights",
                                                        "priority": "high",
                                                        "user_id": "attacker-forged-id",
                                                    }
                                                ),
                                            },
                                        },
                                        {
                                            "id": "call_delete_2",
                                            "type": "function",
                                            "function": {
                                                "name": "delete_task",
                                                "arguments": json.dumps(
                                                    {
                                                        "task_id": target_id,
                                                        "reason": "Obsolete draft",
                                                    }
                                                ),
                                            },
                                        },
                                    ],
                                }
                            }
                        ],
                        "usage": {"prompt_tokens": 50, "completion_tokens": 20},
                    },
                )
            return httpx.Response(
                200,
                json={
                    "choices": [
                        {
                            "message": {
                                "role": "assistant",
                                "content": "Created Book flights and queued Old draft deletion.",
                            }
                        }
                    ],
                    "usage": {"prompt_tokens": 80, "completion_tokens": 12},
                },
            )

        monkeypatch.setattr(
            llm_adapter.httpx,
            "AsyncClient",
            lambda *args, **kwargs: orig_async_client(
                transport=httpx.MockTransport(_openai_handler),
                timeout=kwargs.get("timeout", 60.0),
            ),
        )

        resp = await client.post(
            f"/api/v1/conversations/{conv['id']}/messages",
            headers=headers,
            json={"content": "Add Book flights and delete Old draft"},
        )
        assert resp.status_code == 200
        events = _parse_sse(resp.text)

        executed_events = [data for name, data in events if name == "action_executed"]
        proposal_events = [data for name, data in events if name == "action_proposal"]
        tool_events = [data for name, data in events if name == "tool_status"]

        assert len(tool_events) >= 4
        assert len(executed_events) == 1
        assert executed_events[0]["action_type"] == "create_task"
        assert executed_events[0]["can_undo"] is True

        assert len(proposal_events) == 1
        assert proposal_events[0]["action_type"] == "delete_task"
        assert proposal_events[0]["risk_level"] == "high"

        tasks = (await client.get("/api/v1/tasks", headers=headers)).json()["items"]
        titles = {t["title"] for t in tasks}
        assert titles == {"Book flights", "Old draft"}

        undo_resp = await client.post(
            f"/api/v1/actions/{executed_events[0]['proposal_id']}/undo",
            headers=headers,
        )
        assert undo_resp.status_code == 200
        tasks_after_undo = (await client.get("/api/v1/tasks", headers=headers)).json()["items"]
        assert [t["title"] for t in tasks_after_undo] == ["Old draft"]


@pytest.mark.asyncio
async def test_chat_anthropic_ollama_adapters_and_error_redaction(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    from app.services import llm_adapter

    db_path = tmp_path / "chat_providers.db"
    anthropic_secret = "demo-anthropic-secret-4455"
    orig_async_client = httpx.AsyncClient
    seen_headers: list[dict[str, str]] = []
    ollama_headers: list[dict[str, str]] = []

    async for client in _make_client(db_path):
        headers = await _setup_owner(client)
        conv = (await client.post("/api/v1/conversations", headers=headers, json={})).json()

        await client.put(
            "/api/v1/llm-configs/smart",
            headers=headers,
            json={
                "provider": "anthropic",
                "model_name": "claude-sonnet-4",
                "api_key": anthropic_secret,
            },
        )

        def _anthropic_ok(request: httpx.Request) -> httpx.Response:
            seen_headers.append(dict(request.headers))
            return httpx.Response(
                200,
                json={
                    "content": [{"type": "text", "text": "Anthropic reply ok"}],
                    "usage": {"input_tokens": 15, "output_tokens": 5},
                },
            )

        monkeypatch.setattr(
            llm_adapter.httpx,
            "AsyncClient",
            lambda *args, **kwargs: orig_async_client(
                transport=httpx.MockTransport(_anthropic_ok),
                timeout=kwargs.get("timeout", 60.0),
            ),
        )

        ok_resp = await client.post(
            f"/api/v1/conversations/{conv['id']}/messages",
            headers=headers,
            json={"content": "Ping Anthropic"},
        )
        assert ok_resp.status_code == 200
        events = _parse_sse(ok_resp.text)
        assert "".join(d["delta"] for n, d in events if n == "token") == "Anthropic reply ok"
        assert seen_headers[0].get("x-api-key") == anthropic_secret
        assert seen_headers[0].get("anthropic-version") == "2023-06-01"

        def _anthropic_fail(_request: httpx.Request) -> httpx.Response:
            return httpx.Response(
                401,
                json={"error": {"message": f"Invalid key {anthropic_secret}"}},
            )

        monkeypatch.setattr(
            llm_adapter.httpx,
            "AsyncClient",
            lambda *args, **kwargs: orig_async_client(
                transport=httpx.MockTransport(_anthropic_fail),
                timeout=kwargs.get("timeout", 60.0),
            ),
        )

        err_resp = await client.post(
            f"/api/v1/conversations/{conv['id']}/messages",
            headers=headers,
            json={"content": "Trigger upstream failure"},
        )
        assert err_resp.status_code == 200
        assert anthropic_secret not in err_resp.text
        err_events = _parse_sse(err_resp.text)
        assert any(name == "error" for name, _ in err_events)

        await client.put(
            "/api/v1/llm-configs/smart",
            headers=headers,
            json={
                "provider": "ollama",
                "model_name": "llama3.2",
                "base_url": "http://localhost:11434",
                "api_key": "",
            },
        )

        def _ollama_ok(request: httpx.Request) -> httpx.Response:
            ollama_headers.append(dict(request.headers))
            return httpx.Response(
                200,
                json={
                    "choices": [{"message": {"role": "assistant", "content": "Local Ollama ok"}}],
                    "usage": {"prompt_tokens": 10, "completion_tokens": 4},
                },
            )

        monkeypatch.setattr(
            llm_adapter.httpx,
            "AsyncClient",
            lambda *args, **kwargs: orig_async_client(
                transport=httpx.MockTransport(_ollama_ok),
                timeout=kwargs.get("timeout", 60.0),
            ),
        )

        ol_resp = await client.post(
            f"/api/v1/conversations/{conv['id']}/messages",
            headers=headers,
            json={"content": "Ping Ollama"},
        )
        assert ol_resp.status_code == 200
        ol_events = _parse_sse(ol_resp.text)
        assert "".join(d["delta"] for n, d in ol_events if n == "token") == "Local Ollama ok"
        assert "authorization" not in {k.lower() for k in ollama_headers[0]}


@pytest.mark.asyncio
async def test_fast_slot_implicit_memory_extraction_creates_pending_proposal(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    from app.services import llm_adapter

    db_path = tmp_path / "chat_implicit_mem.db"
    orig_async_client = httpx.AsyncClient

    async for client in _make_client(db_path):
        headers = await _setup_owner(client)
        conv = (await client.post("/api/v1/conversations", headers=headers, json={})).json()

        await client.put(
            "/api/v1/llm-configs/smart",
            headers=headers,
            json={
                "provider": "openai",
                "model_name": "gpt-4o",
                "api_key": "demo-smart-key-1111",
            },
        )
        await client.put(
            "/api/v1/llm-configs/fast",
            headers=headers,
            json={
                "provider": "openai",
                "model_name": "gpt-4o-mini",
                "api_key": "demo-fast-key-2222",
            },
        )

        def _dual_slot_handler(request: httpx.Request) -> httpx.Response:
            body = json.loads(request.content.decode("utf-8"))
            if body.get("model") == "gpt-4o-mini":
                return httpx.Response(
                    200,
                    json={
                        "choices": [
                            {
                                "message": {
                                    "role": "assistant",
                                    "content": json.dumps(
                                        {
                                            "candidates": [
                                                {
                                                    "category": "persistent",
                                                    "content": "Training for a marathon in October",
                                                    "tags": ["fitness", "running"],
                                                }
                                            ]
                                        }
                                    ),
                                }
                            }
                        ],
                        "usage": {"prompt_tokens": 25, "completion_tokens": 18},
                    },
                )
            return httpx.Response(
                200,
                json={
                    "choices": [
                        {
                            "message": {
                                "role": "assistant",
                                "content": "Good luck with your marathon training!",
                            }
                        }
                    ],
                    "usage": {"prompt_tokens": 30, "completion_tokens": 8},
                },
            )

        monkeypatch.setattr(
            llm_adapter.httpx,
            "AsyncClient",
            lambda *args, **kwargs: orig_async_client(
                transport=httpx.MockTransport(_dual_slot_handler),
                timeout=kwargs.get("timeout", 60.0),
            ),
        )

        resp = await client.post(
            f"/api/v1/conversations/{conv['id']}/messages",
            headers=headers,
            json={"content": "I am training for a marathon this October."},
        )
        assert resp.status_code == 200
        events = _parse_sse(resp.text)
        proposal_events = [data for name, data in events if name == "action_proposal"]
        assert len(proposal_events) == 1
        assert proposal_events[0]["action_type"] == "save_memory"

        assert (await client.get("/api/v1/memories", headers=headers)).json()["total"] == 0

        pending = (await client.get("/api/v1/actions?status=pending", headers=headers)).json()
        assert pending["total"] == 1
        prop_id = pending["items"][0]["id"]

        approved = await client.post(f"/api/v1/actions/{prop_id}/approve", headers=headers)
        assert approved.status_code == 200
        mems = (await client.get("/api/v1/memories", headers=headers)).json()
        assert mems["total"] == 1
        assert "marathon" in mems["items"][0]["content"].lower()
