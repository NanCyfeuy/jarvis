from collections.abc import AsyncGenerator
from pathlib import Path
from typing import Any

import pytest
from cryptography.fernet import Fernet
from httpx import ASGITransport, AsyncClient

from app.core.config import Settings
from app.main import create_app
from tests.conftest import copy_migrated_db

GOALS = "/api/v1/finance/goals"


async def _client(db_path: Path) -> AsyncGenerator[AsyncClient, None]:
    copy_migrated_db(db_path)
    cfg = Settings(
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="unit-test-signing-material-minimum-32-chars",
        jarvis_encryption_key=Fernet.generate_key().decode("utf-8"),
    )
    application = create_app(settings=cfg)
    try:
        async with AsyncClient(
            transport=ASGITransport(app=application), base_url="http://testserver"
        ) as client:
            resp = await client.post(
                "/api/v1/auth/setup",
                json={
                    "email": "owner@example.com",
                    "username": "owner",
                    "password": "OwnerPassword123!",
                },
            )
            client.headers["Authorization"] = f"Bearer {resp.json()['access_token']}"
            yield client
    finally:
        await application.state.db_engine.dispose()


async def _goal(client: AsyncClient, **overrides: Any) -> dict[str, Any]:
    body = {"name": "Laptop", "target_amount": 1000, "current_amount": 1000, **overrides}
    resp = await client.post(GOALS, json=body)
    assert resp.status_code == 201, resp.text
    goal: dict[str, Any] = resp.json()
    return goal


async def _patch(client: AsyncClient, goal: dict[str, Any], body: dict[str, Any]) -> dict[str, Any]:
    resp = await client.patch(f"{GOALS}/{goal['id']}", json=body)
    assert resp.status_code == 200, resp.text
    updated: dict[str, Any] = resp.json()
    return updated


@pytest.mark.asyncio
@pytest.mark.parametrize(
    "change", [{"add_amount": -400}, {"current_amount": 600}, {"target_amount": 5000}]
)
async def test_a_completed_goal_reopens_when_it_falls_below_its_target(
    tmp_path: Path, change: dict[str, Any]
) -> None:
    async for client in _client(tmp_path / "reopen.db"):
        goal = await _goal(client)
        assert goal["status"] == "completed"
        updated = await _patch(client, goal, change)
        assert updated["progress_percent"] < 100
        assert updated["status"] == "active"


@pytest.mark.asyncio
async def test_other_edits_keep_the_chosen_status(tmp_path: Path) -> None:
    async for client in _client(tmp_path / "keep.db"):
        goal = await _goal(client, current_amount=100)
        assert (await _patch(client, goal, {"status": "completed"}))["status"] == "completed"
        assert (await _patch(client, goal, {"name": "New laptop"}))["status"] == "completed"
        assert (await _patch(client, goal, {"status": "paused"}))["status"] == "paused"
        assert (await _patch(client, goal, {"add_amount": 50}))["status"] == "paused"
        both = await _patch(client, goal, {"add_amount": 1, "status": "completed"})
        assert both["status"] == "completed"


@pytest.mark.asyncio
async def test_a_deposit_beyond_the_storable_amount_is_refused(tmp_path: Path) -> None:
    async for client in _client(tmp_path / "limit.db"):
        goal = await _goal(client, target_amount=999_999_999_999, current_amount=999_999_999_000)
        resp = await client.patch(f"{GOALS}/{goal['id']}", json={"add_amount": 5000})
        assert resp.status_code == 400
        assert resp.json()["error"]["code"] == "INVALID_AMOUNT"
        listed = (await client.get(GOALS)).json()["items"]
        assert listed[0]["current_amount"] == 999_999_999_000


@pytest.mark.asyncio
async def test_a_target_date_can_be_cleared(tmp_path: Path) -> None:
    async for client in _client(tmp_path / "date.db"):
        goal = await _goal(client, target_date="2027-06-30T04:00:00Z")
        assert goal["target_date"].startswith("2027-06-30")
        assert (await _patch(client, goal, {"target_date": None}))["target_date"] is None
