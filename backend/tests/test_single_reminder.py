"""Reading one reminder: ownership and repeating times."""

from datetime import UTC, datetime, timedelta
from pathlib import Path

import pytest

from tests.test_memory_retrieval import _make_client, _setup_owner


@pytest.mark.anyio
async def test_another_users_reminder_is_404(tmp_path: Path) -> None:
    async for client, _cfg in _make_client(tmp_path / "other.db", allow_signup=True):
        owner, _uid = await _setup_owner(client)
        created = await client.post(
            "/api/v1/reminders",
            headers=owner,
            json={"title": "Private", "remind_at": "2099-01-02T03:04:00Z"},
        )
        registered = await client.post(
            "/api/v1/auth/register",
            json={
                "email": "other@example.com",
                "username": "other",
                "password": "SecurePass123!",
            },
        )
        other = {"Authorization": f"Bearer {registered.json()['access_token']}"}
        reply = await client.get(f"/api/v1/reminders/{created.json()['id']}", headers=other)
        assert reply.status_code == 404
        assert "REMINDER_NOT_FOUND" in reply.text
        assert "Private" not in reply.text


@pytest.mark.anyio
async def test_missed_repeat_still_lists_its_next_times(tmp_path: Path) -> None:
    async for client, _cfg in _make_client(tmp_path / "missed.db"):
        headers, _uid = await _setup_owner(client)
        now = datetime.now(UTC)
        created = await client.post(
            "/api/v1/reminders",
            headers=headers,
            json={
                "title": "Water plants",
                "remind_at": (now - timedelta(days=2, hours=1)).isoformat(),
                "recurrence_rule": "FREQ=DAILY",
            },
        )
        url = f"/api/v1/reminders/{created.json()['id']}"
        body = (await client.get(url, headers=headers)).json()
        times = [datetime.fromisoformat(t) for t in body["next_occurrences"]]
        assert len(times) == 7
        assert times[0] > now
        assert body["remind_at"] == created.json()["remind_at"]
        assert body["status"] == "scheduled"
