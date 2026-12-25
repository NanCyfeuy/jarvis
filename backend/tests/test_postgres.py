"""Behaviour that only a real PostgreSQL server shows. Runs when TEST_POSTGRES_URL is set."""

import asyncio
import os
import subprocess
import sys
from datetime import UTC, datetime
from decimal import Decimal
from pathlib import Path
from uuid import uuid4

import pytest

from tests.conftest import TEST_POSTGRES_URL
from tests.test_core_crud import _make_client

pytestmark = pytest.mark.skipif(not TEST_POSTGRES_URL, reason="needs TEST_POSTGRES_URL")

BACKEND_DIR = Path(__file__).resolve().parents[1]


def _alembic(url: str, *args: str) -> None:
    result = subprocess.run(
        [sys.executable, "-m", "alembic", *args],
        cwd=BACKEND_DIR,
        env={**os.environ, "DATABASE_URL": url},
        capture_output=True,
        text=True,
        check=False,
    )
    assert result.returncode == 0, f"alembic {args}:\n{result.stdout}\n{result.stderr}"


@pytest.mark.asyncio
async def test_transactions_of_v0_5_0_survive_the_upgrade_and_the_way_back() -> None:
    import asyncpg

    name = f"jarvis_test_upgrade_{os.getpid()}"
    server = TEST_POSTGRES_URL.replace("+asyncpg", "", 1)
    admin = await asyncpg.connect(server)
    await admin.execute(f'CREATE DATABASE "{name}"')
    url = f"{TEST_POSTGRES_URL.rsplit('/', 1)[0]}/{name}"
    try:
        await asyncio.to_thread(_alembic, url, "upgrade", "0005")
        db = await asyncpg.connect(url.replace("+asyncpg", "", 1))
        try:
            now = datetime.now(UTC)
            user = str(uuid4())
            await db.execute(
                "INSERT INTO users (id, email, username, password_hash, role, is_active,"
                " created_at, updated_at) VALUES ($1, 'a@example.com', 'a', 'x', 'owner', true,"
                " $2, $2)",
                user,
                now,
            )
            for kind, amount, currency, category in (
                ("expense", "10000.50", "IDR", "food"),
                ("income", "25000.25", "IDR", "salary"),
                ("expense", "42.10", "USD", "shopping"),
            ):
                await db.execute(
                    "INSERT INTO finance_transactions (id, user_id, tx_type, amount, currency,"
                    " category, description, occurred_at, created_at, updated_at)"
                    " VALUES ($1, $2, $3, $4, $5, $6, 'old', $7, $7, $7)",
                    str(uuid4()),
                    user,
                    kind,
                    Decimal(amount),
                    currency,
                    category,
                    now,
                )
            rows = "SELECT tx_type, amount, currency, category FROM finance_transactions ORDER BY 2"
            before = await db.fetch(rows)

            await asyncio.to_thread(_alembic, url, "upgrade", "head")
            await asyncio.to_thread(_alembic, url, "check")
            await db.reload_schema_state()
            assert await db.fetch(rows) == before
            wallets = await db.fetch(
                "SELECT w.name, w.is_default, count(*) FROM finance_wallets w"
                " JOIN finance_transactions t ON t.wallet_id = w.id AND t.currency = w.currency"
                " GROUP BY w.id ORDER BY w.sort_order"
            )
            assert [tuple(w) for w in wallets] == [
                ("Main Wallet", True, 2),
                ("Main Wallet (USD)", False, 1),
            ]

            await asyncio.to_thread(_alembic, url, "downgrade", "0005")
            await db.reload_schema_state()
            assert await db.fetch(rows) == before
        finally:
            await db.close()
    finally:
        await admin.execute(f'DROP DATABASE "{name}" WITH (FORCE)')
        await admin.close()


@pytest.mark.asyncio
async def test_no_session_outlives_a_password_change_that_races_refreshes(tmp_path: Path) -> None:
    async for client, _cfg in _make_client(tmp_path / "race.db"):
        password = "OwnerPassword123!"
        account = {"email": "o@example.com", "username": "owner", "password": password}
        await client.post("/api/v1/auth/setup", json=account)
        login = {"identifier": "owner", "password": password}
        for turn in range(5):
            sessions = [
                (await client.post("/api/v1/auth/login", json=login)).json() for _ in range(4)
            ]
            new = f"NextPassword{turn}123!"
            changed, *refreshed = await asyncio.gather(
                client.post(
                    "/api/v1/auth/password",
                    headers={"Authorization": f"Bearer {sessions[0]['access_token']}"},
                    json={"current_password": login["password"], "new_password": new},
                ),
                *(
                    client.post(
                        "/api/v1/auth/refresh", json={"refresh_token": s["refresh_token"]}
                    )
                    for s in sessions
                ),
            )
            assert changed.status_code == 200, changed.text
            assert {r.status_code for r in refreshed} <= {200, 401}
            for reply in refreshed:
                if reply.status_code == 200:
                    again = await client.post(
                        "/api/v1/auth/refresh",
                        json={"refresh_token": reply.json()["refresh_token"]},
                    )
                    assert again.status_code == 401
            kept = {"refresh_token": changed.json()["refresh_token"]}
            assert (await client.post("/api/v1/auth/refresh", json=kept)).status_code == 200
            login["password"] = new
