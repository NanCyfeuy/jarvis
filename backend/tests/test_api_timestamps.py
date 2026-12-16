"""Every timestamp leaving the API names its UTC offset, so clients cannot misread it."""

from datetime import UTC, datetime
from pathlib import Path
from typing import Any

import pytest

from tests.test_memory_retrieval import _make_client, _setup_owner


def _timestamps(value: Any) -> list[str]:
    if isinstance(value, dict):
        own = [v for k, v in value.items() if k.endswith("_at") and isinstance(v, str)]
        return own + [found for v in value.values() for found in _timestamps(v)]
    if isinstance(value, list):
        return [found for item in value for found in _timestamps(item)]
    return []


@pytest.mark.anyio
async def test_all_api_timestamps_carry_an_offset(tmp_path: Path) -> None:
    async for client, _cfg in _make_client(tmp_path / "offset.db"):
        headers, _uid = await _setup_owner(client)
        when = "2099-12-06T10:00:00Z"
        writes = [
            ("/api/v1/tasks", {"title": "T", "due_at": when}),
            ("/api/v1/reminders", {"title": "R", "remind_at": when}),
            ("/api/v1/memories", {"category": "profile", "content": "Suka teh"}),
            ("/api/v1/conversations", {}),
        ]
        bodies = [
            (await client.post(path, headers=headers, json=payload)).json()
            for path, payload in writes
        ]
        for path in (
            *(path for path, _ in writes),
            "/api/v1/audit-logs",
            "/api/v1/dashboard/summary",
            "/api/v1/briefings/today",
            "/api/v1/preferences",
        ):
            bodies.append((await client.get(path, headers=headers)).json())

        found = _timestamps(bodies)
        assert len(found) >= 15
        assert [raw for raw in found if datetime.fromisoformat(raw).tzinfo is None] == []


@pytest.mark.anyio
@pytest.mark.parametrize(
    "sent", ["2099-12-06T10:00:00Z", "2099-12-06T18:00:00+08:00", "2099-12-06T10:00:00"]
)
async def test_stored_time_is_the_instant_that_was_sent(tmp_path: Path, sent: str) -> None:
    async for client, _cfg in _make_client(tmp_path / "instant.db"):
        headers, _uid = await _setup_owner(client)
        await client.post(
            "/api/v1/reminders", headers=headers, json={"title": "R", "remind_at": sent}
        )
        item = (await client.get("/api/v1/reminders", headers=headers)).json()["items"][0]
        assert datetime.fromisoformat(item["remind_at"]) == datetime(2099, 12, 6, 10, tzinfo=UTC)
