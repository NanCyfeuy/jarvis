"""Executed actions report what they created, and a single reminder can be read."""

import uuid
from pathlib import Path

import pytest

from tests.test_action_integrity import _chat
from tests.test_memory_retrieval import _make_client, _setup_owner

REMIND_AT = "2099-01-02T03:04:00Z"


@pytest.mark.anyio
async def test_executed_event_carries_the_created_task(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "task.db"):
        headers, _uid = await _setup_owner(client)
        events = await _chat(
            client, headers, monkeypatch, [[("create_task", {"title": "Buy milk"})]]
        )
        assert [name for name, _ in events] == ["action_executed"]
        result = events[0][1]["result"]
        assert result["task"]["title"] == "Buy milk"
        found = await client.get(f"/api/v1/tasks/{result['task_id']}", headers=headers)
        assert found.status_code == 200


@pytest.mark.anyio
async def test_executed_event_carries_the_created_reminder(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "reminder.db"):
        headers, _uid = await _setup_owner(client)
        call = ("create_reminder", {"title": "Call mom", "remind_at": REMIND_AT})
        events = await _chat(client, headers, monkeypatch, [[call]])
        result = events[0][1]["result"]
        assert result["reminder"]["title"] == "Call mom"
        found = await client.get(f"/api/v1/reminders/{result['reminder_id']}", headers=headers)
        assert found.status_code == 200
        assert found.json()["title"] == "Call mom"


@pytest.mark.anyio
async def test_single_reminder_matches_the_list(tmp_path: Path) -> None:
    async for client, _cfg in _make_client(tmp_path / "single.db"):
        headers, _uid = await _setup_owner(client)
        created = await client.post(
            "/api/v1/reminders",
            headers=headers,
            json={"title": "Stretch", "remind_at": REMIND_AT, "recurrence_rule": "FREQ=DAILY"},
        )
        url = f"/api/v1/reminders/{created.json()['id']}"
        body = (await client.get(url, headers=headers)).json()
        listed = (await client.get("/api/v1/reminders", headers=headers)).json()["items"]
        assert body == listed[0]
        assert len(body["next_occurrences"]) == 7
        assert (await client.get(url)).status_code == 401


@pytest.mark.anyio
async def test_missing_reminder_is_404(tmp_path: Path) -> None:
    async for client, _cfg in _make_client(tmp_path / "missing.db"):
        headers, _uid = await _setup_owner(client)
        reply = await client.get(f"/api/v1/reminders/{uuid.uuid4()}", headers=headers)
        assert reply.status_code == 404
        assert "REMINDER_NOT_FOUND" in reply.text
