import json
import os
import subprocess
import sys
from collections.abc import AsyncGenerator
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

import pytest
from cryptography.fernet import Fernet
from httpx import ASGITransport, AsyncClient

from app.core.config import Settings
from app.main import create_app
from app.services.autonomy import runs_without_approval
from app.services.llm_adapter import LLMError, LLMResponse, LLMToolCall, LLMUsage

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


async def _make_client(db_path: Path) -> AsyncGenerator[AsyncClient, None]:
    _run_alembic_upgrade(db_path)
    cfg = Settings(
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="unit-test-signing-material-minimum-32-chars",
        jarvis_encryption_key=Fernet.generate_key().decode("utf-8"),
        allow_signup=False,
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


async def _setup_owner_and_stub_llm(client: AsyncClient) -> tuple[dict[str, str], str]:
    resp = await client.post(
        "/api/v1/auth/setup",
        json={
            "email": "owner@example.com",
            "username": "owner",
            "password": "OwnerPassword123!",
        },
    )
    assert resp.status_code == 201
    headers = {"Authorization": f"Bearer {resp.json()['access_token']}"}
    cfg_resp = await client.put(
        "/api/v1/llm-configs/smart",
        headers=headers,
        json={"provider": "ollama", "model_name": "stub-smart", "base_url": "http://127.0.0.1:1"},
    )
    assert cfg_resp.status_code == 200
    conv = await client.post("/api/v1/conversations", headers=headers, json={"title": "QA R40"})
    assert conv.status_code == 201
    return headers, conv.json()["id"]


def _parse_sse(raw: str) -> list[tuple[str, dict[str, Any]]]:
    events: list[tuple[str, dict[str, Any]]] = []
    for block in raw.strip().split("\n\n"):
        lines = [line for line in block.splitlines() if line.strip()]
        event_name = ""
        data_raw = ""
        for line in lines:
            if line.startswith("event: "):
                event_name = line[len("event: ") :].strip()
            elif line.startswith("data: "):
                data_raw = line[len("data: ") :].strip()
        if event_name and data_raw:
            events.append((event_name, json.loads(data_raw)))
    return events


@pytest.mark.anyio
async def test_undo_delete_task_restores_subtasks_and_reminders(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    from app.api.v1 import conversations as conversations_api

    turns: list[LLMResponse] = []

    async def _fake_call_llm(*_args: Any, **_kwargs: Any) -> LLMResponse:
        return turns.pop(0)

    async for client in _make_client(tmp_path / "undo_relations.db"):
        headers, conv_id = await _setup_owner_and_stub_llm(client)

        parent = (
            await client.post("/api/v1/tasks", headers=headers, json={"title": "Proyek Induk"})
        ).json()
        sub = (
            await client.post(
                "/api/v1/tasks",
                headers=headers,
                json={"title": "Subtask Anak", "parent_task_id": parent["id"]},
            )
        ).json()
        remind_at = (datetime.now(UTC) + timedelta(days=2)).isoformat()
        rem = (
            await client.post(
                "/api/v1/reminders",
                headers=headers,
                json={"title": "Reminder Induk", "remind_at": remind_at, "task_id": parent["id"]},
            )
        ).json()

        turns.extend(
            [
                LLMResponse(
                    content="",
                    tool_calls=[
                        LLMToolCall(
                            id="c1",
                            name="delete_task",
                            arguments={"task_id": parent["id"]},
                        )
                    ],
                    usage=LLMUsage(model="stub-smart"),
                ),
                LLMResponse(
                    content="Saya sudah mengusulkan penghapusan tugas Proyek Induk.",
                    tool_calls=[],
                    usage=LLMUsage(model="stub-smart"),
                ),
            ]
        )

        monkeypatch.setattr(conversations_api, "call_llm", _fake_call_llm)

        chat = await client.post(
            f"/api/v1/conversations/{conv_id}/messages",
            headers=headers,
            json={"content": "Hapus Proyek Induk"},
        )
        assert chat.status_code == 200
        events = _parse_sse(chat.text)
        proposal_id = next(d["proposal_id"] for name, d in events if name == "action_proposal")

        approved = await client.post(f"/api/v1/actions/{proposal_id}/approve", headers=headers)
        assert approved.status_code == 200
        gone = await client.get(f"/api/v1/tasks/{parent['id']}", headers=headers)
        assert gone.status_code == 404

        undone = await client.post(f"/api/v1/actions/{proposal_id}/undo", headers=headers)
        assert undone.status_code == 200

        restored = await client.get(f"/api/v1/tasks/{parent['id']}", headers=headers)
        assert restored.status_code == 200
        detail = restored.json()
        assert [s["id"] for s in detail["subtasks"]] == [sub["id"]]
        assert [r["id"] for r in detail["reminders"]] == [rem["id"]]


@pytest.mark.anyio
async def test_undo_delete_task_does_not_steal_reassigned_subtask_or_reminder(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    from app.api.v1 import conversations as conversations_api

    turns: list[LLMResponse] = []

    async def _fake_call_llm(*_args: Any, **_kwargs: Any) -> LLMResponse:
        return turns.pop(0)

    async for client in _make_client(tmp_path / "undo_reassigned.db"):
        headers, conv_id = await _setup_owner_and_stub_llm(client)

        parent = (
            await client.post("/api/v1/tasks", headers=headers, json={"title": "Induk Lama"})
        ).json()
        other = (
            await client.post("/api/v1/tasks", headers=headers, json={"title": "Induk Baru"})
        ).json()
        sub = (
            await client.post(
                "/api/v1/tasks",
                headers=headers,
                json={"title": "Subtask Pindah", "parent_task_id": parent["id"]},
            )
        ).json()

        turns.extend(
            [
                LLMResponse(
                    content="",
                    tool_calls=[
                        LLMToolCall(
                            id="c1",
                            name="delete_task",
                            arguments={"task_id": parent["id"]},
                        )
                    ],
                    usage=LLMUsage(model="stub-smart"),
                ),
                LLMResponse(
                    content="Usulan hapus dibuat.",
                    tool_calls=[],
                    usage=LLMUsage(model="stub-smart"),
                ),
            ]
        )

        monkeypatch.setattr(conversations_api, "call_llm", _fake_call_llm)

        chat = await client.post(
            f"/api/v1/conversations/{conv_id}/messages",
            headers=headers,
            json={"content": "Hapus Induk Lama"},
        )
        proposal_id = next(
            d["proposal_id"] for name, d in _parse_sse(chat.text) if name == "action_proposal"
        )
        assert (
            await client.post(f"/api/v1/actions/{proposal_id}/approve", headers=headers)
        ).status_code == 200

        # User reassigns the orphaned subtask to another parent before undoing
        reassign = await client.patch(
            f"/api/v1/tasks/{sub['id']}",
            headers=headers,
            json={"parent_task_id": other["id"]},
        )
        assert reassign.status_code == 200

        assert (
            await client.post(f"/api/v1/actions/{proposal_id}/undo", headers=headers)
        ).status_code == 200

        old_detail = (await client.get(f"/api/v1/tasks/{parent['id']}", headers=headers)).json()
        new_detail = (await client.get(f"/api/v1/tasks/{other['id']}", headers=headers)).json()
        assert old_detail["subtasks"] == []
        assert [s["id"] for s in new_detail["subtasks"]] == [sub["id"]]


@pytest.mark.anyio
async def test_executed_action_survives_in_history_when_followup_llm_fails(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    from app.api.v1 import conversations as conversations_api

    step = {"count": 0}
    seen_history: list[tuple[str, str]] = []

    async def _failing_followup(*_args: Any, **_kwargs: Any) -> LLMResponse:
        step["count"] += 1
        if step["count"] == 1:
            return LLMResponse(
                content="",
                tool_calls=[
                    LLMToolCall(
                        id="c1",
                        name="create_task",
                        arguments={"title": "Beli susu oat"},
                    )
                ],
                usage=LLMUsage(model="stub-smart"),
            )
        raise LLMError("LLM_PROVIDER_ERROR", "HTTP 503: upstream busy")

    async def _spy_next_turn(
        _cfg: Any, messages: list[dict[str, Any]], **_kwargs: Any
    ) -> LLMResponse:
        seen_history.extend(
            (m["role"], m["content"]) for m in messages if m.get("role") != "system"
        )
        return LLMResponse(
            content="Tugas Beli susu oat sudah ada sebelumnya.",
            tool_calls=[],
            usage=LLMUsage(model="stub-smart"),
        )

    async for client in _make_client(tmp_path / "partial_llm_fail.db"):
        headers, conv_id = await _setup_owner_and_stub_llm(client)

        monkeypatch.setattr(conversations_api, "call_llm", _failing_followup)

        chat = await client.post(
            f"/api/v1/conversations/{conv_id}/messages",
            headers=headers,
            json={"content": "Tambahkan tugas beli susu oat"},
        )
        assert chat.status_code == 200
        events = _parse_sse(chat.text)
        event_names = [name for name, _ in events]
        assert "action_executed" in event_names
        assert "error" in event_names

        # Conversation history must contain a non-empty assistant record of the executed action
        conv_detail = (
            await client.get(f"/api/v1/conversations/{conv_id}", headers=headers)
        ).json()
        assistant_msgs = [m for m in conv_detail["messages"] if m["role"] == "assistant"]
        assert len(assistant_msgs) == 1
        assert assistant_msgs[0]["content"].strip() != ""
        assert "Beli susu oat" in assistant_msgs[0]["content"]

        # Next user turn must see that assistant summary in the LLM prompt history
        monkeypatch.setattr(conversations_api, "call_llm", _spy_next_turn)
        retry_chat = await client.post(
            f"/api/v1/conversations/{conv_id}/messages",
            headers=headers,
            json={"content": "Sudah dibuat belum tadi?"},
        )
        assert retry_chat.status_code == 200
        assert any(
            role == "assistant" and "Beli susu oat" in content for role, content in seen_history
        )


@pytest.mark.anyio
@pytest.mark.parametrize("bad_args", [None, [], "x", 123])
@pytest.mark.parametrize("tool_name", ["list_tasks", "save_memory"])
async def test_non_dict_tool_arguments_return_failed_tool_result_without_internal_error(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
    bad_args: Any,
    tool_name: str,
) -> None:
    from app.api.v1 import conversations as conversations_api

    db_file = tmp_path / f"bad_args_{tool_name}_{type(bad_args).__name__}.db"
    turns = [
        LLMResponse(
            content="",
            tool_calls=[LLMToolCall(id="c1", name=tool_name, arguments=bad_args)],
            usage=LLMUsage(model="stub-smart"),
        ),
        LLMResponse(
            content="Maaf, saya tidak dapat memproses argumen tool tadi.",
            tool_calls=[],
            usage=LLMUsage(model="stub-smart"),
        ),
    ]

    async def _fake_call_llm(*_args: Any, **_kwargs: Any) -> LLMResponse:
        return turns.pop(0)

    async for client in _make_client(db_file):
        headers, conv_id = await _setup_owner_and_stub_llm(client)
        monkeypatch.setattr(conversations_api, "call_llm", _fake_call_llm)

        chat = await client.post(
            f"/api/v1/conversations/{conv_id}/messages",
            headers=headers,
            json={"content": "Cek daftar"},
        )
        assert chat.status_code == 200
        events = _parse_sse(chat.text)
        event_names = [name for name, _ in events]
        assert "error" not in event_names
        assert "done" in event_names
        failed_statuses = [
            data for name, data in events if name == "tool_status" and data.get("state") == "failed"
        ]
        assert len(failed_statuses) == 1


@pytest.mark.parametrize("bad_payload", [None, [], "x", 42])
def test_runs_without_approval_handles_non_dict_payload_safely(bad_payload: Any) -> None:
    rules = {"create_task": 4, "save_memory_explicit": 4, "save_memory_implicit": 3}
    assert runs_without_approval(rules, "save_memory", bad_payload) is False
    assert runs_without_approval(rules, "create_task", bad_payload) is False
