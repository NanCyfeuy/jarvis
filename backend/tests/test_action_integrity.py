"""Action proposals run at most once, as a whole, and only with the required approval."""

import asyncio
import json
from pathlib import Path
from typing import Any

import pytest

from app.core.database import build_engine, build_session_factory
from app.services.autonomy import propose_or_execute_action
from app.services.llm_adapter import LLMResponse, LLMToolCall, LLMUsage
from tests.test_memory_retrieval import _make_client, _setup_owner


async def _propose(cfg: Any, uid: str, action_type: str, payload: dict[str, Any]) -> Any:
    engine = build_engine(cfg, create_dir=False)
    try:
        async with build_session_factory(engine)() as db:
            return await propose_or_execute_action(
                db, uid, action_type=action_type, payload=payload
            )
    finally:
        await engine.dispose()


async def _titles(client: Any, headers: dict[str, str]) -> list[str]:
    body = (await client.get("/api/v1/tasks", headers=headers)).json()
    return sorted(item["title"] for item in body["items"])


async def _chat(
    client: Any,
    headers: dict[str, str],
    monkeypatch: pytest.MonkeyPatch,
    rounds: list[list[tuple[str, dict[str, Any]]]],
) -> list[tuple[str, dict[str, Any]]]:
    from app.api.v1 import conversations as conversations_api

    pending = list(rounds)

    async def _scripted_llm(*_args: Any, **_kwargs: Any) -> LLMResponse:
        calls = pending.pop(0) if pending else []
        return LLMResponse(
            content="" if calls else "Selesai.",
            tool_calls=[
                LLMToolCall(id=f"c{idx}", name=name, arguments=args)
                for idx, (name, args) in enumerate(calls)
            ],
            usage=LLMUsage(model="stub"),
        )

    await client.put(
        "/api/v1/llm-configs/smart",
        headers=headers,
        json={"provider": "ollama", "model_name": "stub", "base_url": "http://127.0.0.1:1"},
    )
    monkeypatch.setattr(conversations_api, "call_llm", _scripted_llm)
    conv = (await client.post("/api/v1/conversations", headers=headers, json={})).json()
    resp = await client.post(
        f"/api/v1/conversations/{conv['id']}/messages",
        headers=headers,
        json={"content": "Tolong kerjakan"},
    )
    events = []
    for block in resp.text.strip().split("\n\n"):
        name, data = block.split("\n", 1)
        events.append((name.removeprefix("event: "), json.loads(data.removeprefix("data: "))))
    return [event for event in events if event[0] in ("action_executed", "action_proposal")]


@pytest.mark.anyio
async def test_failed_breakdown_leaves_nothing_and_can_be_fixed(tmp_path: Path) -> None:
    async for client, cfg in _make_client(tmp_path / "atomic.db"):
        headers, uid = await _setup_owner(client)
        tasks = [{"title": "A"}, {"title": "B"}, {"title": "C", "priority": "critical"}]
        prop = await _propose(
            cfg, uid, "propose_task_breakdown", {"project_title": "P", "tasks": tasks}
        )
        url = f"/api/v1/actions/{prop.id}/approve"

        assert (await client.post(url, headers=headers)).status_code == 400
        assert await _titles(client, headers) == []
        pending = (await client.get("/api/v1/actions?status=pending", headers=headers)).json()
        assert [item["id"] for item in pending["items"]] == [prop.id]

        rejected_edit = {"payload_override": {"tasks": [{"title": "X", "priority": "critical"}]}}
        assert (await client.post(url, headers=headers, json=rejected_edit)).status_code == 400
        stored = (await client.get("/api/v1/actions?status=pending", headers=headers)).json()
        assert stored["items"][0]["payload"]["tasks"] == tasks

        tasks[2]["priority"] = "high"
        fixed = await client.post(
            url, headers=headers, json={"payload_override": {"tasks": tasks}}
        )
        assert fixed.status_code == 200, fixed.text
        assert await _titles(client, headers) == ["A", "B", "C", "P"]


@pytest.mark.anyio
@pytest.mark.parametrize("second_call", ["approve", "reject"])
async def test_concurrent_decisions_apply_only_once(tmp_path: Path, second_call: str) -> None:
    async for client, cfg in _make_client(tmp_path / "race.db"):
        headers, uid = await _setup_owner(client)
        await client.patch(
            "/api/v1/preferences", headers=headers, json={"autonomy_rules": {"create_task": 3}}
        )
        for attempt in range(5):
            title = f"Sekali {attempt}"
            prop = await _propose(cfg, uid, "create_task", {"title": title})
            responses = await asyncio.gather(
                client.post(f"/api/v1/actions/{prop.id}/approve", headers=headers),
                client.post(f"/api/v1/actions/{prop.id}/{second_call}", headers=headers),
            )
            assert sorted(resp.status_code for resp in responses) == [200, 409]
            final = next(resp.json()["status"] for resp in responses if resp.status_code == 200)
            created = (await _titles(client, headers)).count(title)
            assert created == (1 if final == "executed" else 0)


@pytest.mark.anyio
async def test_concurrent_undo_is_recorded_once(tmp_path: Path) -> None:
    async for client, cfg in _make_client(tmp_path / "undo_race.db"):
        headers, uid = await _setup_owner(client)
        prop = await _propose(cfg, uid, "create_task", {"title": "Batal"})
        url = f"/api/v1/actions/{prop.id}/undo"
        responses = await asyncio.gather(*(client.post(url, headers=headers) for _ in range(2)))
        assert [resp.status_code for resp in responses] == [200, 200]
        logs = (await client.get("/api/v1/audit-logs", headers=headers)).json()["items"]
        assert [log["status"] for log in logs].count("undone") == 1


@pytest.mark.anyio
async def test_undo_failure_rolls_back_completely(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    from app.services import autonomy

    async for client, cfg in _make_client(tmp_path / "undo.db"):
        headers, uid = await _setup_owner(client)
        prop = await _propose(cfg, uid, "create_task", {"title": "Tetap ada"})

        async def _broken_audit(*_args: Any, **_kwargs: Any) -> None:
            raise RuntimeError("audit storage unavailable")

        with monkeypatch.context() as patched:
            patched.setattr(autonomy, "record_audit_log", _broken_audit)
            try:
                await client.post(f"/api/v1/actions/{prop.id}/undo", headers=headers)
            except RuntimeError:
                pass

        assert await _titles(client, headers) == ["Tetap ada"]
        undone = await client.post(f"/api/v1/actions/{prop.id}/undo", headers=headers)
        assert undone.json()["status"] == "undone"
        assert await _titles(client, headers) == []


@pytest.mark.anyio
@pytest.mark.parametrize(
    ("flag", "event"),
    [
        ({}, "action_proposal"),
        ({"explicit": None}, "action_proposal"),
        ({"explicit": "false"}, "action_proposal"),
        ({"explicit": False}, "action_proposal"),
        ({"explicit": True}, "action_executed"),
    ],
)
async def test_memory_is_saved_directly_only_when_marked_explicit(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, flag: dict[str, Any], event: str
) -> None:
    async for client, _cfg in _make_client(tmp_path / "explicit.db"):
        headers, _uid = await _setup_owner(client)
        args = {"category": "profile", "content": "Sedang mencari kerja", **flag}
        events = await _chat(client, headers, monkeypatch, [[("save_memory", args)]])
        assert [name for name, _ in events] == [event]


@pytest.mark.anyio
@pytest.mark.parametrize(
    ("rounds", "expected"),
    [
        ([["t1"]], ["action_executed"]),
        ([["t1", "t2"]], ["action_proposal", "action_proposal"]),
        ([["t1"], ["t2"]], ["action_executed", "action_proposal"]),
    ],
)
async def test_batch_changes_in_one_turn_need_approval(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
    rounds: list[list[str]],
    expected: list[str],
) -> None:
    async for client, _cfg in _make_client(tmp_path / "batch.db"):
        headers, _uid = await _setup_owner(client)
        script = [[("create_task", {"title": title}) for title in titles] for titles in rounds]
        events = await _chat(client, headers, monkeypatch, script)
        assert [name for name, _ in events] == expected
        assert len(await _titles(client, headers)) == expected.count("action_executed")


@pytest.mark.anyio
@pytest.mark.parametrize("same_round", [True, False])
async def test_failed_or_gated_calls_do_not_block_a_single_create(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, same_round: bool
) -> None:
    async for client, _cfg in _make_client(tmp_path / "single.db"):
        headers, _uid = await _setup_owner(client)
        create = ("create_task", {"title": "Baru"})
        if same_round:
            inferred = ("save_memory", {"category": "profile", "content": "Suka hiking"})
            rounds = [[create, inferred]]
            expected = ["action_executed", "action_proposal"]
        else:
            rounds = [[("create_task", {"title": "Baru", "priority": "critical"})], [create]]
            expected = ["action_executed"]
        events = await _chat(client, headers, monkeypatch, rounds)
        assert [name for name, _ in events] == expected
        assert await _titles(client, headers) == ["Baru"]
