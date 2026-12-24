from pathlib import Path

import pytest

from tests.test_finance_goal_status import _client, _goal, _patch


@pytest.mark.asyncio
async def test_a_paused_goal_at_its_target_completes_only_when_amounts_change(
    tmp_path: Path,
) -> None:
    async for client in _client(tmp_path / "paused.db"):
        goal = await _goal(client)
        assert (await _patch(client, goal, {"status": "paused"}))["status"] == "paused"
        assert (await _patch(client, goal, {"name": "New laptop"}))["status"] == "paused"
        assert (await _patch(client, goal, {"add_amount": 0}))["status"] == "paused"
        assert (await _patch(client, goal, {"add_amount": 1}))["status"] == "completed"
