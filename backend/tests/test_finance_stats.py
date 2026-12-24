import asyncio
import os
import sqlite3
import subprocess
import sys
from collections.abc import AsyncGenerator
from pathlib import Path
from typing import Any

import pytest
from cryptography.fernet import Fernet
from fastapi import HTTPException
from httpx import ASGITransport, AsyncClient
from sqlalchemy import event

from app.core.config import Settings
from app.main import create_app
from app.schemas.finance import CategoryUpdate
from app.services.finance_categories import update_category
from app.services.tools import ASSISTANT_TOOLS, dispatch_tool_call

BACKEND_DIR = Path(__file__).resolve().parents[1]
ALEMBIC_INI = BACKEND_DIR / "alembic.ini"


def _run_alembic(
    db_path: Path | None,
    *args: str,
    database_url: str | None = None,
) -> subprocess.CompletedProcess[str]:
    env = os.environ.copy()
    if database_url is not None:
        env["DATABASE_URL"] = database_url
    elif db_path is not None:
        env["DATABASE_URL"] = f"sqlite+aiosqlite:///{db_path.as_posix()}"
    return subprocess.run(
        [sys.executable, "-m", "alembic", "-c", str(ALEMBIC_INI), *args],
        cwd=str(BACKEND_DIR),
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )


async def _make_app_client(
    db_path: Path,
) -> AsyncGenerator[tuple[AsyncClient, Any, Settings], None]:
    res = _run_alembic(db_path, "upgrade", "head")
    assert res.returncode == 0, f"alembic upgrade failed:\n{res.stdout}\n{res.stderr}"
    cfg = Settings(
        jarvis_env="test",
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="finance-stats-test-jwt-secret-min-32-chars!",
        jarvis_encryption_key=Fernet.generate_key().decode("utf-8"),
        allow_signup=True,
    )
    app = create_app(cfg)
    try:
        async with AsyncClient(
            transport=ASGITransport(app=app),
            base_url="http://testserver",
        ) as client:
            yield client, app, cfg
    finally:
        db_engine = getattr(app.state, "db_engine", None)
        if db_engine is not None:
            await db_engine.dispose()


async def _setup_owner(client: AsyncClient) -> tuple[dict[str, str], str]:
    res = await client.post(
        "/api/v1/auth/setup",
        json={
            "email": "owner@example.com",
            "username": "owner",
            "password": "StrongPassword123!",
        },
    )
    assert res.status_code == 201, res.text
    headers = {"Authorization": f"Bearer {res.json()['access_token']}"}
    me = await client.get("/api/v1/auth/me", headers=headers)
    assert me.status_code == 200
    return headers, me.json()["id"]


async def _register_user(
    client: AsyncClient, email: str, username: str
) -> tuple[dict[str, str], str]:
    res = await client.post(
        "/api/v1/auth/register",
        json={
            "email": email,
            "username": username,
            "password": "StrongPassword123!",
        },
    )
    assert res.status_code == 201, res.text
    headers = {"Authorization": f"Bearer {res.json()['access_token']}"}
    me = await client.get("/api/v1/auth/me", headers=headers)
    assert me.status_code == 200
    return headers, me.json()["id"]


def test_migration_0007_reversible_postgres_sql_and_alembic_check(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "mig_0007.db"

    up_0006 = _run_alembic(db_path, "upgrade", "0006")
    assert up_0006.returncode == 0, f"{up_0006.stdout}\n{up_0006.stderr}"

    up_0007 = _run_alembic(db_path, "upgrade", "0007")
    assert up_0007.returncode == 0, f"{up_0007.stdout}\n{up_0007.stderr}"

    conn = sqlite3.connect(db_path)
    try:
        tables = {
            row[0]
            for row in conn.execute(
                "SELECT name FROM sqlite_master WHERE type='table'"
            ).fetchall()
        }
        assert "finance_categories" in tables
    finally:
        conn.close()

    down_0006 = _run_alembic(db_path, "downgrade", "0006")
    assert down_0006.returncode == 0, f"{down_0006.stdout}\n{down_0006.stderr}"

    conn = sqlite3.connect(db_path)
    try:
        tables = {
            row[0]
            for row in conn.execute(
                "SELECT name FROM sqlite_master WHERE type='table'"
            ).fetchall()
        }
        assert "finance_categories" not in tables
    finally:
        conn.close()

    up_head = _run_alembic(db_path, "upgrade", "head")
    assert up_head.returncode == 0, f"{up_head.stdout}\n{up_head.stderr}"

    check = _run_alembic(db_path, "check")
    assert check.returncode == 0, f"alembic check failed:\n{check.stdout}\n{check.stderr}"

    pg_sql = _run_alembic(
        None,
        "upgrade",
        "0006:0007",
        "--sql",
        database_url="postgresql+asyncpg://user:pass@localhost:5432/jarvis",
    )
    assert pg_sql.returncode == 0, f"pg sql failed:\n{pg_sql.stdout}\n{pg_sql.stderr}"
    assert "CREATE TABLE finance_categories" in pg_sql.stdout
    assert "uq_finance_categories_user_key" in pg_sql.stdout


@pytest.mark.asyncio
async def test_categories_builtins_crud_reserved_duplicates_and_concurrency(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "cat_crud.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        # List all built-ins
        all_res = await client.get("/api/v1/finance/categories", headers=headers)
        assert all_res.status_code == 200, all_res.text
        all_data = all_res.json()
        assert all_data["total"] == 8
        assert [c["key"] for c in all_data["items"]] == [
            "food",
            "transport",
            "bills",
            "shopping",
            "health",
            "entertainment",
            "salary",
            "other",
        ]
        assert all(c["id"] is None and c["is_builtin"] is True for c in all_data["items"])

        # Filter by kind (both matches expense and income)
        exp_res = await client.get(
            "/api/v1/finance/categories", params={"kind": "expense"}, headers=headers
        )
        assert exp_res.status_code == 200
        exp_keys = [c["key"] for c in exp_res.json()["items"]]
        assert "food" in exp_keys and "other" in exp_keys and "salary" not in exp_keys

        inc_res = await client.get(
            "/api/v1/finance/categories", params={"kind": "income"}, headers=headers
        )
        assert inc_res.status_code == 200
        inc_keys = [c["key"] for c in inc_res.json()["items"]]
        assert inc_keys == ["salary", "other"]

        # Reserved and built-in keys rejected with 409 CATEGORY_EXISTS
        for bad_name in ("overall", "OVERALL", "Food", "salary", "other"):
            r = await client.post(
                "/api/v1/finance/categories",
                headers=headers,
                json={"name": bad_name},
            )
            assert r.status_code == 409, f"expected 409 for {bad_name}: {r.text}"
            assert r.json()["error"]["code"] == "CATEGORY_EXISTS"

        # Create custom categories (ordering: built-in first, then custom by name)
        c_zebra = await client.post(
            "/api/v1/finance/categories",
            headers=headers,
            json={"name": "  Zebra Care  ", "kind": "expense", "icon": "pets", "color": "#0d9488"},
        )
        assert c_zebra.status_code == 201, c_zebra.text
        z = c_zebra.json()
        assert z["id"] is not None
        assert z["key"] == "zebra care"
        assert z["name"] == "Zebra Care"
        assert z["color"] == "#0D9488"
        assert z["is_builtin"] is False

        c_alpha = await client.post(
            "/api/v1/finance/categories",
            headers=headers,
            json={"name": "Alpha Bonus", "kind": "both"},
        )
        assert c_alpha.status_code == 201, c_alpha.text

        listed = await client.get("/api/v1/finance/categories", headers=headers)
        assert listed.status_code == 200
        items = listed.json()["items"]
        assert listed.json()["total"] == 10
        assert [c["key"] for c in items[8:]] == ["alpha bonus", "zebra care"]

        # Duplicate custom key rejected
        dup = await client.post(
            "/api/v1/finance/categories",
            headers=headers,
            json={"name": "ZEBRA CARE"},
        )
        assert dup.status_code == 409
        assert dup.json()["error"]["code"] == "CATEGORY_EXISTS"

        # PATCH updates name/kind/icon/color while keeping key unchanged
        upd = await client.patch(
            f"/api/v1/finance/categories/{z['id']}",
            headers=headers,
            json={"name": "Pets & Vet", "icon": "favorite", "color": "#14b8a6"},
        )
        assert upd.status_code == 200, upd.text
        u_data = upd.json()
        assert u_data["key"] == "zebra care"
        assert u_data["name"] == "Pets & Vet"
        assert u_data["icon"] == "favorite"
        assert u_data["color"] == "#14B8A6"
        assert u_data["kind"] == "expense"

        # Built-in keys are read-only (not modifiable or deletable)
        patch_builtin = await client.patch(
            "/api/v1/finance/categories/food",
            headers=headers,
            json={"name": "Hacked"},
        )
        assert patch_builtin.status_code == 404
        assert patch_builtin.json()["error"]["code"] == "CATEGORY_NOT_FOUND"

        del_builtin = await client.delete(
            "/api/v1/finance/categories/food",
            headers=headers,
        )
        assert del_builtin.status_code == 404
        assert del_builtin.json()["error"]["code"] == "CATEGORY_NOT_FOUND"

        # Concurrent duplicate creates never return 500
        r1, r2 = await asyncio.gather(
            client.post(
                "/api/v1/finance/categories",
                headers=headers,
                json={"name": "RaceCat"},
            ),
            client.post(
                "/api/v1/finance/categories",
                headers=headers,
                json={"name": "racecat"},
            ),
        )
        statuses = sorted([r1.status_code, r2.status_code])
        assert statuses == [201, 409], f"unexpected concurrent statuses: {statuses}"


@pytest.mark.asyncio
async def test_category_delete_in_use_and_move_to_with_budget_merge(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "cat_delete.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        # Create three custom categories: unused, pets, hobby
        c_unused = (
            await client.post(
                "/api/v1/finance/categories", headers=headers, json={"name": "Unused"}
            )
        ).json()
        c_pets = (
            await client.post(
                "/api/v1/finance/categories", headers=headers, json={"name": "Pets"}
            )
        ).json()
        c_hobby = (
            await client.post(
                "/api/v1/finance/categories", headers=headers, json={"name": "Hobby"}
            )
        ).json()

        # Delete unused without move_to -> 204
        del_unused = await client.delete(
            f"/api/v1/finance/categories/{c_unused['id']}", headers=headers
        )
        assert del_unused.status_code == 204

        # Attach transaction + budget to pets
        tx_pets = (
            await client.post(
                "/api/v1/finance/transactions",
                headers=headers,
                json={
                    "tx_type": "expense",
                    "amount": 120000,
                    "category": "pets",
                    "description": "Cat food",
                },
            )
        ).json()
        await client.put(
            "/api/v1/finance/budgets",
            headers=headers,
            json={"category": "pets", "monthly_limit": 500000, "currency": "IDR"},
        )

        # Delete used category without move_to -> 409 CATEGORY_IN_USE
        blocked = await client.delete(
            f"/api/v1/finance/categories/{c_pets['id']}", headers=headers
        )
        assert blocked.status_code == 409
        assert blocked.json()["error"]["code"] == "CATEGORY_IN_USE"

        # Invalid move_to targets -> 400 INVALID_MOVE_TARGET
        for bad_target in ("pets", "overall", "does_not_exist", "   "):
            bad = await client.delete(
                f"/api/v1/finance/categories/{c_pets['id']}",
                params={"move_to": bad_target},
                headers=headers,
            )
            assert bad.status_code == 400, f"expected 400 for {bad_target!r}: {bad.text}"
            assert bad.json()["error"]["code"] == "INVALID_MOVE_TARGET"

        # Move pets -> hobby (hobby has NO budget yet -> budget moves to hobby)
        moved = await client.delete(
            f"/api/v1/finance/categories/{c_pets['id']}",
            params={"move_to": "hobby"},
            headers=headers,
        )
        assert moved.status_code == 204

        txs = (await client.get("/api/v1/finance/transactions", headers=headers)).json()["items"]
        assert next(t for t in txs if t["id"] == tx_pets["id"])["category"] == "hobby"

        budgets = (await client.get("/api/v1/finance/budgets", headers=headers)).json()["items"]
        assert len(budgets) == 1
        assert budgets[0]["category"] == "hobby"
        assert budgets[0]["monthly_limit"] == 500000.0

        # Now create a budget on target 'food' and move hobby -> food
        # Target already has a budget, so hobby's budget is removed and food's budget remains
        await client.put(
            "/api/v1/finance/budgets",
            headers=headers,
            json={"category": "food", "monthly_limit": 900000, "currency": "IDR"},
        )
        moved2 = await client.delete(
            f"/api/v1/finance/categories/{c_hobby['id']}",
            params={"move_to": "food"},
            headers=headers,
        )
        assert moved2.status_code == 204

        txs2 = (await client.get("/api/v1/finance/transactions", headers=headers)).json()["items"]
        assert next(t for t in txs2 if t["id"] == tx_pets["id"])["category"] == "food"

        budgets2 = (await client.get("/api/v1/finance/budgets", headers=headers)).json()["items"]
        assert len(budgets2) == 1
        assert budgets2[0]["category"] == "food"
        assert budgets2[0]["monthly_limit"] == 900000.0


@pytest.mark.asyncio
async def test_stats_totals_decimals_currency_wallet_transfers_previous_and_archived_wallet(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "stats_totals.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        # Wallets: default Main Wallet (IDR), BCA (IDR), Old Ewallet (IDR -> archived), USD Bank
        wallets_init = (await client.get("/api/v1/finance/wallets", headers=headers)).json()
        main_id = wallets_init["items"][0]["id"]

        bca = (
            await client.post(
                "/api/v1/finance/wallets",
                headers=headers,
                json={"name": "BCA", "wallet_type": "bank", "icon": "bank", "color": "#2563EB"},
            )
        ).json()
        old_w = (
            await client.post(
                "/api/v1/finance/wallets",
                headers=headers,
                json={"name": "Old Wallet", "wallet_type": "ewallet", "color": "#10B981"},
            )
        ).json()
        usd_w = (
            await client.post(
                "/api/v1/finance/wallets",
                headers=headers,
                json={"name": "USD Bank", "wallet_type": "bank", "currency": "USD"},
            )
        ).json()

        # Custom category
        await client.post(
            "/api/v1/finance/categories",
            headers=headers,
            json={"name": "Pets", "kind": "expense", "icon": "pets", "color": "#0D9488"},
        )

        # Transactions in 2026-03 (full month = 31 days) with exact decimals
        march_txs = [
            {
                "tx_type": "income",
                "amount": 5000000.50,
                "wallet_id": bca["id"],
                "category": "salary",
                "description": "March salary",
                "occurred_at": "2026-03-01T09:00:00Z",
            },
            {
                "tx_type": "expense",
                "amount": 100.10,
                "wallet_id": bca["id"],
                "category": "food",
                "description": "Food 1",
                "occurred_at": "2026-03-05T12:00:00Z",
            },
            {
                "tx_type": "expense",
                "amount": 200.20,
                "wallet_id": bca["id"],
                "category": "food",
                "description": "Food 2",
                "occurred_at": "2026-03-10T12:00:00Z",
            },
            {
                "tx_type": "expense",
                "amount": 50.05,
                "wallet_id": old_w["id"],
                "category": "pets",
                "description": "Pet snack",
                "occurred_at": "2026-03-12T12:00:00Z",
            },
            {
                "tx_type": "expense",
                "amount": 149.65,
                "wallet_id": main_id,
                "category": "unlisted_cat",
                "description": "Misc unlisted",
                "occurred_at": "2026-03-15T12:00:00Z",
            },
            # USD transaction in March (must NEVER be mixed into IDR stats)
            {
                "tx_type": "expense",
                "amount": 99.99,
                "wallet_id": usd_w["id"],
                "category": "food",
                "description": "USD lunch",
                "occurred_at": "2026-03-15T12:00:00Z",
            },
            # Previous month (2026-02) IDR transactions
            {
                "tx_type": "income",
                "amount": 4000000.00,
                "wallet_id": bca["id"],
                "category": "salary",
                "description": "Feb salary",
                "occurred_at": "2026-02-01T09:00:00Z",
            },
            {
                "tx_type": "expense",
                "amount": 250.00,
                "wallet_id": bca["id"],
                "category": "food",
                "description": "Feb food",
                "occurred_at": "2026-02-14T12:00:00Z",
            },
        ]
        for payload in march_txs:
            r = await client.post("/api/v1/finance/transactions", headers=headers, json=payload)
            assert r.status_code == 201, r.text

        # Transfer between BCA and Main Wallet in March (must NEVER be counted)
        tr = await client.post(
            "/api/v1/finance/transfers",
            headers=headers,
            json={
                "from_wallet_id": bca["id"],
                "to_wallet_id": main_id,
                "amount": 1000000.00,
                "occurred_at": "2026-03-08T10:00:00Z",
            },
        )
        assert tr.status_code == 201, tr.text

        # Archive Old Wallet after recording activity
        arch = await client.patch(
            f"/api/v1/finance/wallets/{old_w['id']}",
            headers=headers,
            json={"is_archived": True},
        )
        assert arch.status_code == 200

        # Full calendar month stats (IDR default)
        res = await client.get(
            "/api/v1/finance/stats",
            params={"month": "2026-03"},
            headers=headers,
        )
        assert res.status_code == 200, res.text
        data = res.json()
        assert data["start_date"] == "2026-03-01"
        assert data["end_date"] == "2026-03-31"
        assert data["currency"] == "IDR"
        assert data["wallet_id"] is None
        assert data["bucket"] == "day"
        assert data["total_income"] == 5000000.50
        # 100.10 + 200.20 + 50.05 + 149.65 = 500.00 exactly
        assert data["total_expense"] == 500.00
        assert data["net"] == 4999500.50
        assert data["transaction_count"] == 5
        # 500.00 / 31 = 16.129032... -> 16.13
        assert data["average_daily_expense"] == 16.13

        # Previous period for full month 2026-03 is full month 2026-02
        assert data["previous"] == {
            "start_date": "2026-02-01",
            "end_date": "2026-02-28",
            "total_income": 4000000.0,
            "total_expense": 250.0,
            "net": 3999750.0,
        }

        # Categories: food (300.30, 60.1%), unlisted_cat (149.65, 29.9%), pets (50.05, 10.0%)
        exp_cats = data["expense_by_category"]
        assert [c["category"] for c in exp_cats] == ["food", "unlisted_cat", "pets"]
        assert exp_cats[0]["name"] == "Food"
        assert exp_cats[0]["icon"] == "restaurant"
        assert exp_cats[0]["color"] == "#F97316"
        assert exp_cats[0]["total"] == 300.30
        assert exp_cats[0]["count"] == 2
        assert exp_cats[0]["share_percent"] == 60.1

        assert exp_cats[1]["name"] == "Unlisted_Cat"
        assert exp_cats[1]["icon"] == "category"
        assert exp_cats[1]["color"] == "#64748B"
        assert exp_cats[1]["share_percent"] == 29.9

        assert exp_cats[2]["name"] == "Pets"
        assert exp_cats[2]["icon"] == "pets"
        assert exp_cats[2]["color"] == "#0D9488"
        assert exp_cats[2]["share_percent"] == 10.0

        # by_wallet includes archived Old Wallet, ordered by expense desc then name
        by_w = data["by_wallet"]
        assert [w["wallet_id"] for w in by_w] == [bca["id"], main_id, old_w["id"]]
        assert by_w[0]["income"] == 5000000.50
        assert by_w[0]["expense"] == 300.30
        assert by_w[2]["name"] == "Old Wallet"
        assert by_w[2]["expense"] == 50.05

        # Currency filter for USD
        usd_res = await client.get(
            "/api/v1/finance/stats",
            params={"month": "2026-03", "currency": "USD"},
            headers=headers,
        )
        assert usd_res.status_code == 200
        assert usd_res.json()["currency"] == "USD"
        assert usd_res.json()["total_expense"] == 99.99
        assert usd_res.json()["transaction_count"] == 1

        # wallet_id filter selects wallet's currency automatically; mismatched currency -> 400
        w_res = await client.get(
            "/api/v1/finance/stats",
            params={"month": "2026-03", "wallet_id": usd_w["id"]},
            headers=headers,
        )
        assert w_res.status_code == 200
        assert w_res.json()["currency"] == "USD"
        assert w_res.json()["wallet_id"] == usd_w["id"]

        mismatch = await client.get(
            "/api/v1/finance/stats",
            params={"month": "2026-03", "wallet_id": usd_w["id"], "currency": "IDR"},
            headers=headers,
        )
        assert mismatch.status_code == 400
        assert mismatch.json()["error"]["code"] == "WALLET_CURRENCY_MISMATCH"

        # Custom range (10 days: 2026-03-10..2026-03-19) -> previous is equal-length 10 days before
        custom = await client.get(
            "/api/v1/finance/stats",
            params={"start_date": "2026-03-10", "end_date": "2026-03-19"},
            headers=headers,
        )
        assert custom.status_code == 200, custom.text
        c_data = custom.json()
        assert c_data["previous"]["start_date"] == "2026-02-28"
        assert c_data["previous"]["end_date"] == "2026-03-09"
        # In 2026-02-28..2026-03-09: March 1 income (5000000.50) + March 5 expense (100.10)
        assert c_data["previous"]["total_income"] == 5000000.50
        assert c_data["previous"]["total_expense"] == 100.10


@pytest.mark.asyncio
async def test_stats_and_calendar_timezone_boundaries_and_dst(tmp_path: Path) -> None:
    db_path = tmp_path / "stats_tz.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers_jkt, _ = await _setup_owner(client)
        headers_ny, _ = await _register_user(client, "ny@example.com", "nyuser")

        # Set user timezones
        p1 = await client.patch(
            "/api/v1/preferences",
            headers=headers_jkt,
            json={"timezone": "Asia/Jakarta"},
        )
        assert p1.status_code == 200, p1.text
        p2 = await client.patch(
            "/api/v1/preferences",
            headers=headers_ny,
            json={"timezone": "America/New_York"},
        )
        assert p2.status_code == 200, p2.text

        # Asia/Jakarta: 2026-12-31 23:30+07:00 = 2026-12-31T16:30:00Z
        # Also 2026-12-01 00:30+07:00 = 2026-11-30T17:30:00Z (still Dec 1 in Jakarta)
        for occ, amt in (
            ("2026-12-01T00:30:00+07:00", 15000),
            ("2026-12-31T23:30:00+07:00", 25000),
        ):
            r = await client.post(
                "/api/v1/finance/transactions",
                headers=headers_jkt,
                json={
                    "tx_type": "expense",
                    "amount": amt,
                    "category": "food",
                    "description": "JKT boundary",
                    "occurred_at": occ,
                },
            )
            assert r.status_code == 201

        jkt_stats = (
            await client.get(
                "/api/v1/finance/stats",
                params={"month": "2026-12"},
                headers=headers_jkt,
            )
        ).json()
        assert jkt_stats["total_expense"] == 40000.0
        assert len(jkt_stats["trend"]) == 31
        assert jkt_stats["trend"][0]["bucket"] == "2026-12-01"
        assert jkt_stats["trend"][0]["expense"] == 15000.0
        assert jkt_stats["trend"][1]["expense"] == 0.0
        assert jkt_stats["trend"][-1]["bucket"] == "2026-12-31"
        assert jkt_stats["trend"][-1]["expense"] == 25000.0

        jkt_cal = (
            await client.get(
                "/api/v1/finance/calendar",
                params={"month": "2026-12"},
                headers=headers_jkt,
            )
        ).json()
        assert [d["date"] for d in jkt_cal["days"]] == ["2026-12-01", "2026-12-31"]

        # America/New_York across DST end (2026-11-01):
        # 2026-10-31 23:30 EDT (-04:00) = 2026-11-01T03:30:00Z -> must stay in 2026-10-31 / 2026-10
        # 2026-11-30 23:30 EST (-05:00) = 2026-12-01T04:30:00Z -> must stay in 2026-11-30 / 2026-11
        for occ, amt in (
            ("2026-10-31T23:30:00-04:00", 40.0),
            ("2026-11-30T23:30:00-05:00", 60.0),
        ):
            r = await client.post(
                "/api/v1/finance/transactions",
                headers=headers_ny,
                json={
                    "tx_type": "expense",
                    "amount": amt,
                    "category": "food",
                    "description": "NY DST boundary",
                    "occurred_at": occ,
                },
            )
            assert r.status_code == 201

        ny_oct = (
            await client.get(
                "/api/v1/finance/stats",
                params={"month": "2026-10"},
                headers=headers_ny,
            )
        ).json()
        assert ny_oct["total_expense"] == 40.0
        assert len(ny_oct["trend"]) == 31
        assert ny_oct["trend"][-1]["bucket"] == "2026-10-31"
        assert ny_oct["trend"][-1]["expense"] == 40.0

        ny_nov = (
            await client.get(
                "/api/v1/finance/stats",
                params={"month": "2026-11"},
                headers=headers_ny,
            )
        ).json()
        assert ny_nov["total_expense"] == 60.0
        assert len(ny_nov["trend"]) == 30
        assert ny_nov["trend"][0]["bucket"] == "2026-11-01"
        assert ny_nov["trend"][0]["expense"] == 0.0
        assert ny_nov["trend"][-1]["bucket"] == "2026-11-30"
        assert ny_nov["trend"][-1]["expense"] == 60.0

        # Span across DST with day bucket and with month bucket (including empty month 2026-12)
        ny_span_day = (
            await client.get(
                "/api/v1/finance/stats",
                params={"start_date": "2026-10-30", "end_date": "2026-11-03", "bucket": "day"},
                headers=headers_ny,
            )
        ).json()
        assert [t["bucket"] for t in ny_span_day["trend"]] == [
            "2026-10-30",
            "2026-10-31",
            "2026-11-01",
            "2026-11-02",
            "2026-11-03",
        ]
        assert ny_span_day["trend"][1]["expense"] == 40.0

        ny_span_month = (
            await client.get(
                "/api/v1/finance/stats",
                params={"start_date": "2026-10-01", "end_date": "2026-12-31", "bucket": "month"},
                headers=headers_ny,
            )
        ).json()
        assert [t["bucket"] for t in ny_span_month["trend"]] == ["2026-10", "2026-11", "2026-12"]
        assert ny_span_month["trend"][0]["expense"] == 40.0
        assert ny_span_month["trend"][1]["expense"] == 60.0
        assert ny_span_month["trend"][2]["expense"] == 0.0


@pytest.mark.asyncio
async def test_stats_period_validation_and_auto_bucket_threshold(tmp_path: Path) -> None:
    db_path = tmp_path / "stats_val.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        invalid_period_cases = [
            {"month": "2026-12", "start_date": "2026-12-01"},
            {"month": "2026-12", "end_date": "2026-12-31"},
            {"month": "2026-12", "start_date": "2026-12-01", "end_date": "2026-12-31"},
            {"start_date": "2026-12-01"},
            {"end_date": "2026-12-31"},
            {"start_date": "2026-12-10", "end_date": "2026-12-01"},
            {"start_date": "2026-02-30", "end_date": "2026-03-01"},
            {"start_date": "2025-01-01", "end_date": "2026-01-02", "bucket": "day"},  # 367 days
            {"start_date": "2016-01-01", "end_date": "2026-01-09", "bucket": "month"},  # 3662 days
            {"start_date": "0001-01-01", "end_date": "0001-01-31"},
            {"start_date": "9999-12-31", "end_date": "9999-12-31"},
        ]
        for params in invalid_period_cases:
            res = await client.get("/api/v1/finance/stats", params=params, headers=headers)
            assert res.status_code == 400, f"expected 400 for {params}: {res.text}"
            assert res.json()["error"]["code"] == "INVALID_PERIOD"

        for bad_month in ("2026-13", "2026-00", "2026/05", "abc", "", "0001-01", "9999-12"):
            res = await client.get(
                "/api/v1/finance/stats", params={"month": bad_month}, headers=headers
            )
            assert res.status_code == 400, f"expected 400 for {bad_month!r}: {res.text}"
            assert res.json()["error"]["code"] == "INVALID_MONTH"

        # Auto threshold: 62 days -> day, 63 days -> month
        r62 = await client.get(
            "/api/v1/finance/stats",
            params={"start_date": "2026-01-01", "end_date": "2026-03-03", "bucket": "auto"},
            headers=headers,
        )
        assert r62.status_code == 200, r62.text
        assert r62.json()["bucket"] == "day"
        assert len(r62.json()["trend"]) == 62

        r63 = await client.get(
            "/api/v1/finance/stats",
            params={"start_date": "2026-01-01", "end_date": "2026-03-04", "bucket": "auto"},
            headers=headers,
        )
        assert r63.status_code == 200, r63.text
        assert r63.json()["bucket"] == "month"
        assert [t["bucket"] for t in r63.json()["trend"]] == ["2026-01", "2026-02", "2026-03"]

        # Exact upper limits succeed: 366 days for day, 3660 days for month
        r366 = await client.get(
            "/api/v1/finance/stats",
            params={"start_date": "2025-01-01", "end_date": "2026-01-01", "bucket": "day"},
            headers=headers,
        )
        assert r366.status_code == 200
        assert len(r366.json()["trend"]) == 366


@pytest.mark.asyncio
async def test_calendar_monthly_days_wallet_filter_and_empty_month(tmp_path: Path) -> None:
    db_path = tmp_path / "cal_test.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        bca = (
            await client.post(
                "/api/v1/finance/wallets",
                headers=headers,
                json={"name": "BCA", "wallet_type": "bank", "currency": "IDR"},
            )
        ).json()

        for payload in (
            {
                "tx_type": "expense",
                "amount": 45000,
                "category": "food",
                "description": "Coffee",
                "occurred_at": "2026-12-24T08:00:00Z",
            },
            {
                "tx_type": "expense",
                "amount": 55000,
                "category": "transport",
                "description": "Grab",
                "occurred_at": "2026-12-24T14:00:00Z",
            },
            {
                "tx_type": "income",
                "amount": 5000000,
                "wallet_id": bca["id"],
                "category": "salary",
                "description": "Salary",
                "occurred_at": "2026-12-01T09:00:00Z",
            },
        ):
            r = await client.post("/api/v1/finance/transactions", headers=headers, json=payload)
            assert r.status_code == 201

        cal = await client.get(
            "/api/v1/finance/calendar",
            params={"month": "2026-12"},
            headers=headers,
        )
        assert cal.status_code == 200, cal.text
        c_data = cal.json()
        assert c_data["month"] == "2026-12"
        assert c_data["currency"] == "IDR"
        assert c_data["wallet_id"] is None
        assert c_data["total_income"] == 5000000.0
        assert c_data["total_expense"] == 100000.0
        assert c_data["net"] == 4900000.0
        assert c_data["days"] == [
            {
                "date": "2026-12-01",
                "income": 5000000.0,
                "expense": 0.0,
                "net": 5000000.0,
                "count": 1,
            },
            {
                "date": "2026-12-24",
                "income": 0.0,
                "expense": 100000.0,
                "net": -100000.0,
                "count": 2,
            },
        ]

        # Wallet filter
        cal_bca = await client.get(
            "/api/v1/finance/calendar",
            params={"month": "2026-12", "wallet_id": bca["id"]},
            headers=headers,
        )
        assert cal_bca.status_code == 200
        assert cal_bca.json()["wallet_id"] == bca["id"]
        assert len(cal_bca.json()["days"]) == 1
        assert cal_bca.json()["days"][0]["date"] == "2026-12-01"

        # Empty month
        cal_empty = await client.get(
            "/api/v1/finance/calendar",
            params={"month": "2025-01"},
            headers=headers,
        )
        assert cal_empty.status_code == 200
        assert cal_empty.json()["days"] == []
        assert cal_empty.json()["total_income"] == 0.0
        assert cal_empty.json()["total_expense"] == 0.0
        assert cal_empty.json()["net"] == 0.0

        # Invalid month
        bad = await client.get(
            "/api/v1/finance/calendar", params={"month": "2026-99"}, headers=headers
        )
        assert bad.status_code == 400
        assert bad.json()["error"]["code"] == "INVALID_MONTH"


@pytest.mark.asyncio
async def test_summary_default_wallet_currency_and_per_currency_budgets(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "summary_cur.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        usd_w = (
            await client.post(
                "/api/v1/finance/wallets",
                headers=headers,
                json={"name": "USD Card", "wallet_type": "bank", "currency": "USD"},
            )
        ).json()

        # IDR and USD transactions in 2026-06
        for payload in (
            {
                "tx_type": "expense",
                "amount": 100000,
                "category": "food",
                "description": "IDR meal",
                "occurred_at": "2026-06-10T10:00:00Z",
            },
            {
                "tx_type": "income",
                "amount": 2000000,
                "category": "salary",
                "description": "IDR salary",
                "occurred_at": "2026-06-05T10:00:00Z",
            },
            {
                "tx_type": "expense",
                "amount": 50,
                "wallet_id": usd_w["id"],
                "category": "transport",
                "description": "USD uber",
                "occurred_at": "2026-06-12T10:00:00Z",
            },
            {
                "tx_type": "expense",
                "amount": 30,
                "wallet_id": usd_w["id"],
                "category": "food",
                "description": "USD snack",
                "occurred_at": "2026-06-13T10:00:00Z",
            },
        ):
            r = await client.post("/api/v1/finance/transactions", headers=headers, json=payload)
            assert r.status_code == 201

        # Budgets: IDR overall & food, USD transport
        await client.put(
            "/api/v1/finance/budgets",
            headers=headers,
            json={"category": "overall", "monthly_limit": 500000, "currency": "IDR"},
        )
        await client.put(
            "/api/v1/finance/budgets",
            headers=headers,
            json={"category": "food", "monthly_limit": 200000, "currency": "IDR"},
        )
        await client.put(
            "/api/v1/finance/budgets",
            headers=headers,
            json={"category": "transport", "monthly_limit": 40, "currency": "USD"},
        )

        # Default wallet is IDR -> summary counts ONLY IDR, budgets compare per own currency
        summ = (
            await client.get(
                "/api/v1/finance/summary", params={"month": "2026-06"}, headers=headers
            )
        ).json()
        assert summ["currency"] == "IDR"
        assert summ["total_income"] == 2000000.0
        assert summ["total_expense"] == 100000.0
        assert summ["net_cashflow"] == 1900000.0
        assert [c["category"] for c in summ["by_category"]] == ["food"]

        b_map = {b["category"]: b for b in summ["budgets"]}
        assert b_map["overall"]["spent"] == 100000.0
        assert b_map["food"]["spent"] == 100000.0
        assert b_map["transport"]["currency"] == "USD"
        assert b_map["transport"]["spent"] == 50.0
        assert b_map["transport"]["is_over_budget"] is True

        # Switch default wallet to USD -> summary switches to USD, budgets still per own currency
        await client.patch(
            f"/api/v1/finance/wallets/{usd_w['id']}",
            headers=headers,
            json={"is_default": True},
        )
        summ_usd = (
            await client.get(
                "/api/v1/finance/summary", params={"month": "2026-06"}, headers=headers
            )
        ).json()
        assert summ_usd["currency"] == "USD"
        assert summ_usd["total_income"] == 0.0
        assert summ_usd["total_expense"] == 80.0
        b_map2 = {b["category"]: b for b in summ_usd["budgets"]}
        assert b_map2["food"]["currency"] == "IDR"
        assert b_map2["food"]["spent"] == 100000.0
        assert b_map2["transport"]["spent"] == 50.0


@pytest.mark.asyncio
async def test_assistant_get_finance_stats_and_custom_category_name_matching(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "tools_stats.db"
    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)

        assert any(t["name"] == "get_finance_stats" for t in ASSISTANT_TOOLS)

        # Create wallet BCA and custom category Pets -> renamed to Pet Care (key stays 'pets')
        bca = (
            await client.post(
                "/api/v1/finance/wallets",
                headers=headers,
                json={"name": "BCA", "wallet_type": "bank", "currency": "IDR"},
            )
        ).json()
        cat = (
            await client.post(
                "/api/v1/finance/categories",
                headers=headers,
                json={"name": "Pets", "kind": "expense"},
            )
        ).json()
        await client.patch(
            f"/api/v1/finance/categories/{cat['id']}",
            headers=headers,
            json={"name": "Pet Care"},
        )

        # Assistant record_transaction & set_budget using display name 'Pet Care' -> 'pets'
        async with app.state.db_session_factory() as db:
            tx_tool = await dispatch_tool_call(
                db,
                uid,
                tool_name="record_transaction",
                arguments={
                    "tx_type": "expense",
                    "amount": 75000,
                    "description": "Dog shampoo",
                    "wallet": "bca",
                    "category": "Pet Care",
                    "occurred_at": "2026-12-10T10:00:00Z",
                },
                settings=cfg,
            )
            assert tx_tool.state == "completed"
            assert tx_tool.proposal is not None
            assert tx_tool.proposal.status == "executed"

            budget_tool = await dispatch_tool_call(
                db,
                uid,
                tool_name="set_budget",
                arguments={
                    "category": "Pet Care",
                    "monthly_limit": 300000,
                    "currency": "IDR",
                },
                settings=cfg,
            )
            assert budget_tool.state == "completed"
            assert budget_tool.proposal is not None
            budget_prop_id = budget_tool.proposal.id

        # Approve budget proposal
        ap = await client.post(f"/api/v1/actions/{budget_prop_id}/approve", headers=headers)
        assert ap.status_code == 200, ap.text

        txs = (await client.get("/api/v1/finance/transactions", headers=headers)).json()["items"]
        assert txs[0]["category"] == "pets"

        budgets = (await client.get("/api/v1/finance/budgets", headers=headers)).json()["items"]
        assert budgets[0]["category"] == "pets"

        # get_finance_stats by wallet name, wallet ID, and currency (compact output, no trend)
        async with app.state.db_session_factory() as db:
            by_name = await dispatch_tool_call(
                db,
                uid,
                tool_name="get_finance_stats",
                arguments={"month": "2026-12", "wallet": "bca"},
                settings=cfg,
            )
            assert by_name.state == "completed"
            assert by_name.proposal is None
            assert by_name.output["wallet_id"] == bca["id"]
            assert by_name.output["total_expense"] == 75000.0
            assert "trend" not in by_name.output
            assert by_name.output["top_expense_categories"][0]["category"] == "pets"
            assert by_name.output["top_expense_categories"][0]["name"] == "Pet Care"

            by_id = await dispatch_tool_call(
                db,
                uid,
                tool_name="get_finance_stats",
                arguments={"month": "2026-12", "wallet": bca["id"], "currency": "IDR"},
                settings=cfg,
            )
            assert by_id.state == "completed"
            assert by_id.output["total_expense"] == 75000.0

            missing_w = await dispatch_tool_call(
                db,
                uid,
                tool_name="get_finance_stats",
                arguments={"month": "2026-12", "wallet": "Nonexistent"},
                settings=cfg,
            )
            assert missing_w.state == "failed"
            assert missing_w.output["error"] == "WALLET_NOT_FOUND"


@pytest.mark.asyncio
async def test_categories_stats_and_calendar_user_isolation(tmp_path: Path) -> None:
    db_path = tmp_path / "stats_iso.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers_a, _ = await _setup_owner(client)
        headers_b, _ = await _register_user(client, "userb@example.com", "userb")

        cat_a = (
            await client.post(
                "/api/v1/finance/categories",
                headers=headers_a,
                json={"name": "Secret Cat"},
            )
        ).json()
        wallet_a = (
            await client.post(
                "/api/v1/finance/wallets",
                headers=headers_a,
                json={"name": "Vault A", "wallet_type": "savings"},
            )
        ).json()
        await client.post(
            "/api/v1/finance/transactions",
            headers=headers_a,
            json={
                "tx_type": "expense",
                "amount": 500000,
                "wallet_id": wallet_a["id"],
                "category": "secret cat",
                "description": "Private A",
                "occurred_at": "2026-12-15T10:00:00Z",
            },
        )

        # User B cannot see or mutate User A's category
        cats_b = (await client.get("/api/v1/finance/categories", headers=headers_b)).json()
        assert cats_b["total"] == 8
        assert all(c["key"] != "secret cat" for c in cats_b["items"])

        assert (
            await client.patch(
                f"/api/v1/finance/categories/{cat_a['id']}",
                headers=headers_b,
                json={"name": "Stolen"},
            )
        ).status_code == 404
        assert (
            await client.delete(
                f"/api/v1/finance/categories/{cat_a['id']}",
                headers=headers_b,
            )
        ).status_code == 404

        # User B cannot query stats or calendar with User A's wallet_id
        assert (
            await client.get(
                "/api/v1/finance/stats",
                params={"month": "2026-12", "wallet_id": wallet_a["id"]},
                headers=headers_b,
            )
        ).status_code == 404
        assert (
            await client.get(
                "/api/v1/finance/calendar",
                params={"month": "2026-12", "wallet_id": wallet_a["id"]},
                headers=headers_b,
            )
        ).status_code == 404

        # User B's own stats and calendar have zero activity
        stats_b = (
            await client.get(
                "/api/v1/finance/stats", params={"month": "2026-12"}, headers=headers_b
            )
        ).json()
        assert stats_b["total_expense"] == 0.0
        assert stats_b["transaction_count"] == 0
        assert stats_b["by_wallet"] == []

        cal_b = (
            await client.get(
                "/api/v1/finance/calendar", params={"month": "2026-12"}, headers=headers_b
            )
        ).json()
        assert cal_b["total_expense"] == 0.0
        assert cal_b["days"] == []


@pytest.mark.asyncio
async def test_stats_query_count_constant_across_wallets_categories_and_days(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "stats_perf.db"
    async for client, app, _cfg in _make_app_client(db_path):
        headers, _ = await _setup_owner(client)

        # Warm up preference & default wallet
        await client.get("/api/v1/finance/wallets", headers=headers)
        await client.get("/api/v1/preferences", headers=headers)

        # Small dataset: 1 wallet, 1 custom category, 2 transactions on 2 days
        await client.post(
            "/api/v1/finance/categories", headers=headers, json={"name": "Custom0"}
        )
        for day in (1, 2):
            await client.post(
                "/api/v1/finance/transactions",
                headers=headers,
                json={
                    "tx_type": "expense",
                    "amount": 10000,
                    "category": "custom0",
                    "description": f"Small {day}",
                    "occurred_at": f"2026-12-{day:02d}T10:00:00Z",
                },
            )

        sync_engine = app.state.db_engine.sync_engine
        queries: list[str] = []

        def _make_counter(bucket: list[str]) -> Any:
            def _count_query(
                _conn: Any,
                _cursor: Any,
                statement: str,
                _parameters: Any,
                _context: Any,
                _executemany: Any,
            ) -> None:
                bucket.append(statement)

            return _count_query

        counter = _make_counter(queries)
        event.listen(sync_engine, "before_cursor_execute", counter)
        try:
            queries.clear()
            r_small = await client.get(
                "/api/v1/finance/stats", params={"month": "2026-12"}, headers=headers
            )
            assert r_small.status_code == 200
            small_count = len(queries)
        finally:
            event.remove(sync_engine, "before_cursor_execute", counter)

        # Large dataset: +10 wallets, +12 custom categories, +40 transactions across 28 days
        wallet_ids: list[str] = []
        for i in range(10):
            w = (
                await client.post(
                    "/api/v1/finance/wallets",
                    headers=headers,
                    json={"name": f"Wallet {i}", "wallet_type": "bank"},
                )
            ).json()
            wallet_ids.append(w["id"])

        for i in range(1, 13):
            await client.post(
                "/api/v1/finance/categories",
                headers=headers,
                json={"name": f"Custom{i}"},
            )

        for i in range(40):
            day = (i % 28) + 1
            await client.post(
                "/api/v1/finance/transactions",
                headers=headers,
                json={
                    "tx_type": "expense" if i % 4 else "income",
                    "amount": 1000 * (i + 1),
                    "wallet_id": wallet_ids[i % len(wallet_ids)],
                    "category": f"custom{i % 13}",
                    "description": f"Large {i}",
                    "occurred_at": f"2026-12-{day:02d}T12:00:00Z",
                },
            )

        event.listen(sync_engine, "before_cursor_execute", counter)
        try:
            queries.clear()
            r_large = await client.get(
                "/api/v1/finance/stats", params={"month": "2026-12"}, headers=headers
            )
            assert r_large.status_code == 200
            large_count = len(queries)
        finally:
            event.remove(sync_engine, "before_cursor_execute", counter)

        assert r_large.json()["transaction_count"] == 42
        assert len(r_large.json()["by_wallet"]) == 11
        assert large_count == small_count, (
            f"Expected constant SQL query count, got small={small_count} vs large={large_count}"
        )
        assert large_count <= 8


@pytest.mark.asyncio
async def test_category_key_length_is_checked_after_lowercasing(tmp_path: Path) -> None:
    long_name = "\u0130" * 64  # lowercases to 128 characters
    async for client, _app, _cfg in _make_app_client(tmp_path / "cat_len.db"):
        headers, _uid = await _setup_owner(client)
        for method, path, body in (
            ("POST", "categories", {"name": long_name}),
            ("PUT", "budgets", {"category": long_name, "monthly_limit": 5}),
            (
                "POST",
                "transactions",
                {"tx_type": "expense", "amount": 1, "description": "x", "category": long_name},
            ),
        ):
            res = await client.request(
                method, f"/api/v1/finance/{path}", json=body, headers=headers
            )
            assert res.status_code == 422, f"{path}: {res.text}"


@pytest.mark.asyncio
async def test_updating_category_deleted_concurrently_returns_not_found(tmp_path: Path) -> None:
    db_path = tmp_path / "cat_race.db"
    async for client, app, _cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        res = await client.post(
            "/api/v1/finance/categories", json={"name": "Pets"}, headers=headers
        )
        category_id = res.json()["id"]

        def _delete_in_other_connection(*_args: Any, cid: str = category_id) -> None:
            conn = sqlite3.connect(db_path)
            conn.execute("DELETE FROM finance_categories WHERE id = ?", (cid,))
            conn.commit()
            conn.close()

        async with app.state.db_session_factory() as session:
            event.listen(session.sync_session, "before_flush", _delete_in_other_connection)
            with pytest.raises(HTTPException) as err:
                await update_category(session, uid, category_id, CategoryUpdate(name="Cats"))
        assert err.value.status_code == 404
        assert err.value.detail["code"] == "CATEGORY_NOT_FOUND"
