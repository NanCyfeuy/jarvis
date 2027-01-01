import asyncio
import os
import sqlite3
import subprocess
import sys
from collections.abc import AsyncGenerator
from datetime import UTC, datetime, timedelta
from decimal import Decimal
from pathlib import Path
from typing import Any
from uuid import uuid4

import pytest
from cryptography.fernet import Fernet
from httpx import ASGITransport, AsyncClient
from sqlalchemy import event, select
from sqlalchemy.exc import IntegrityError

from app.core.config import Settings
from app.main import create_app
from app.models.autonomy import ActionProposal
from app.models.finance import FinanceTransaction, FinanceWallet
from app.models.user import User
from app.services import finance_wallets
from app.services.autonomy import approve_action_proposal, undo_action_proposal
from app.services.tools import ASSISTANT_TOOLS, dispatch_tool_call
from tests.conftest import copy_migrated_db

BACKEND_DIR = Path(__file__).resolve().parents[1]
ALEMBIC_INI = BACKEND_DIR / "alembic.ini"


def _run_alembic(db_path: Path, *args: str) -> subprocess.CompletedProcess[str]:
    env = os.environ.copy()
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
    copy_migrated_db(db_path)
    cfg = Settings(
        jarvis_env="test",
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="finance-wallets-test-jwt-secret-min-32-chars!",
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


def test_migration_0006_backfill_downgrade_upgrade_and_alembic_check(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "mig_0006.db"

    up_0005 = _run_alembic(db_path, "upgrade", "0005")
    assert up_0005.returncode == 0, f"{up_0005.stdout}\n{up_0005.stderr}"

    now_iso = datetime.now(UTC).isoformat()
    u1_id = str(uuid4())
    u2_id = str(uuid4())
    tx1_id = str(uuid4())
    tx2_id = str(uuid4())
    tx3_id = str(uuid4())
    tx4_id = str(uuid4())

    conn = sqlite3.connect(db_path)
    try:
        conn.execute("PRAGMA foreign_keys=ON")
        for uid, email, uname in [
            (u1_id, "u1@example.com", "u1"),
            (u2_id, "u2@example.com", "u2"),
        ]:
            conn.execute(
                """
                INSERT INTO users (id, email, username, password_hash, role, is_active,
                                   created_at, updated_at)
                VALUES (?, ?, ?, 'hash', 'user', 1, ?, ?)
                """,
                (uid, email, uname, now_iso, now_iso),
            )

        seeded_txs = [
            (tx1_id, u1_id, "expense", "10000.50", "IDR", "food", "Lunch", now_iso),
            (tx2_id, u1_id, "income", "25000.25", "IDR", "salary", "Bonus", now_iso),
            (tx3_id, u1_id, "expense", "42.10", "USD", "shopping", "Book", now_iso),
            (tx4_id, u2_id, "expense", "15.00", "EUR", "transport", "Train", now_iso),
        ]
        for tid, uid, ttype, amt, cur, cat, desc, ts in seeded_txs:
            conn.execute(
                """
                INSERT INTO finance_transactions
                    (id, user_id, tx_type, amount, currency, category, description,
                     occurred_at, notes, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, ?)
                """,
                (tid, uid, ttype, amt, cur, cat, desc, ts, ts, ts),
            )
        conn.commit()
    finally:
        conn.close()

    up_head = _run_alembic(db_path, "upgrade", "head")
    assert up_head.returncode == 0, f"{up_head.stdout}\n{up_head.stderr}"

    conn = sqlite3.connect(db_path)
    try:
        tables = {
            r[0]
            for r in conn.execute(
                "SELECT name FROM sqlite_master WHERE type='table'"
            ).fetchall()
        }
        assert "finance_wallets" in tables
        assert "finance_transfers" in tables

        tx_cols = {
            r[1]: r for r in conn.execute("PRAGMA table_info(finance_transactions)").fetchall()
        }
        assert "wallet_id" in tx_cols
        assert tx_cols["wallet_id"][3] == 1  # NOT NULL

        tx_fks = conn.execute("PRAGMA foreign_key_list(finance_transactions)").fetchall()
        assert any(fk[2] == "finance_wallets" and fk[3] == "wallet_id" for fk in tx_fks)

        tx_idxs = {
            r[1] for r in conn.execute("PRAGMA index_list(finance_transactions)").fetchall()
        }
        assert "ix_finance_transactions_wallet_id" in tx_idxs

        u1_wallets = conn.execute(
            """
            SELECT id, name, currency, is_default
            FROM finance_wallets
            WHERE user_id = ?
            ORDER BY sort_order ASC
            """,
            (u1_id,),
        ).fetchall()
        assert len(u1_wallets) == 2
        assert u1_wallets[0][1] == "Main Wallet"
        assert u1_wallets[0][2] == "IDR"
        assert u1_wallets[0][3] == 1
        assert u1_wallets[1][1] == "Main Wallet (USD)"
        assert u1_wallets[1][2] == "USD"
        assert u1_wallets[1][3] == 0

        u2_wallets = conn.execute(
            "SELECT id, name, currency, is_default FROM finance_wallets WHERE user_id = ?",
            (u2_id,),
        ).fetchall()
        assert len(u2_wallets) == 1
        assert u2_wallets[0][1] == "Main Wallet"
        assert u2_wallets[0][2] == "EUR"
        assert u2_wallets[0][3] == 1

        u1_idr_wid, u1_usd_wid = u1_wallets[0][0], u1_wallets[1][0]
        u2_eur_wid = u2_wallets[0][0]

        tx_rows = {
            r[0]: (r[1], Decimal(str(r[2])), r[3])
            for r in conn.execute(
                "SELECT id, wallet_id, amount, currency FROM finance_transactions"
            ).fetchall()
        }
        assert tx_rows[tx1_id] == (u1_idr_wid, Decimal("10000.5"), "IDR")
        assert tx_rows[tx2_id] == (u1_idr_wid, Decimal("25000.25"), "IDR")
        assert tx_rows[tx3_id] == (u1_usd_wid, Decimal("42.1"), "USD")
        assert tx_rows[tx4_id] == (u2_eur_wid, Decimal("15"), "EUR")
    finally:
        conn.close()

    chk = _run_alembic(db_path, "check")
    assert chk.returncode == 0, f"alembic check drift:\n{chk.stdout}\n{chk.stderr}"

    dn = _run_alembic(db_path, "downgrade", "0005")
    assert dn.returncode == 0, f"{dn.stdout}\n{dn.stderr}"

    conn = sqlite3.connect(db_path)
    try:
        after_dn = conn.execute(
            "SELECT id, amount FROM finance_transactions ORDER BY id"
        ).fetchall()
        assert len(after_dn) == 4
        amounts = {r[0]: Decimal(str(r[1])) for r in after_dn}
        assert amounts[tx1_id] == Decimal("10000.5")
        assert amounts[tx2_id] == Decimal("25000.25")
        assert amounts[tx3_id] == Decimal("42.1")
        assert amounts[tx4_id] == Decimal("15")
    finally:
        conn.close()

    up_again = _run_alembic(db_path, "upgrade", "head")
    assert up_again.returncode == 0, f"{up_again.stdout}\n{up_again.stderr}"


@pytest.mark.asyncio
async def test_user_delete_cascades_with_foreign_keys_on(tmp_path: Path) -> None:
    db_path = tmp_path / "cascade.db"
    async for client, app, _cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        w1 = (await client.get("/api/v1/finance/wallets", headers=headers)).json()["items"][0]["id"]
        w2 = (
            await client.post(
                "/api/v1/finance/wallets",
                headers=headers,
                json={"name": "BCA", "wallet_type": "bank"},
            )
        ).json()["id"]
        assert (
            await client.post(
                "/api/v1/finance/transactions",
                headers=headers,
                json={
                    "tx_type": "expense",
                    "amount": 1000,
                    "description": "Coffee",
                    "wallet_id": w1,
                },
            )
        ).status_code == 201
        assert (
            await client.post(
                "/api/v1/finance/transfers",
                headers=headers,
                json={"from_wallet_id": w1, "to_wallet_id": w2, "amount": 500},
            )
        ).status_code == 201

        async with app.state.db_session_factory() as db:
            user = (await db.execute(select(User).where(User.id == uid))).scalar_one()
            await db.delete(user)
            await db.commit()

            rem_wallets = (await db.execute(select(FinanceWallet))).scalars().all()
            rem_txs = (await db.execute(select(FinanceTransaction))).scalars().all()
            assert rem_wallets == []
            assert rem_txs == []


@pytest.mark.asyncio
async def test_wallet_crud_rules_totals_order_and_currency_lock(tmp_path: Path) -> None:
    db_path = tmp_path / "crud.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        # First GET creates default wallet
        r0 = await client.get("/api/v1/finance/wallets", headers=headers)
        assert r0.status_code == 200
        d0 = r0.json()
        assert d0["total"] == 1
        default_w = d0["items"][0]
        assert default_w["name"] == "Main Wallet"
        assert default_w["wallet_type"] == "cash"
        assert default_w["icon"] == "wallet"
        assert default_w["currency"] == "IDR"
        assert default_w["initial_balance"] == 0.0
        assert default_w["balance"] == 0.0
        assert default_w["is_default"] is True
        assert default_w["is_archived"] is False

        # Create wallets including negative initial_balance & multiple currencies
        c_bca = await client.post(
            "/api/v1/finance/wallets",
            headers=headers,
            json={
                "name": "BCA",
                "wallet_type": "bank",
                "icon": "bank",
                "color": "#2563eb",
                "currency": "IDR",
                "initial_balance": 500000,
            },
        )
        assert c_bca.status_code == 201, c_bca.text
        bca = c_bca.json()
        assert bca["color"] == "#2563EB"
        assert bca["balance"] == 500000.0

        c_usd = await client.post(
            "/api/v1/finance/wallets",
            headers=headers,
            json={
                "name": "USD Card",
                "wallet_type": "bank",
                "currency": "USD",
                "initial_balance": -25.5,
            },
        )
        assert c_usd.status_code == 201
        usd = c_usd.json()
        assert usd["balance"] == -25.5

        c_eur = await client.post(
            "/api/v1/finance/wallets",
            headers=headers,
            json={"name": "EUR Cash", "currency": "EUR", "initial_balance": 100},
        )
        assert c_eur.status_code == 201
        eur = c_eur.json()

        # Case-insensitive name uniqueness on create and update
        dup = await client.post(
            "/api/v1/finance/wallets",
            headers=headers,
            json={"name": "  bca  "},
        )
        assert dup.status_code == 409
        assert dup.json()["error"]["code"] == "WALLET_NAME_EXISTS"

        dup_upd = await client.patch(
            f"/api/v1/finance/wallets/{eur['id']}",
            headers=headers,
            json={"name": "BCA"},
        )
        assert dup_upd.status_code == 409
        assert dup_upd.json()["error"]["code"] == "WALLET_NAME_EXISTS"

        # Validation 422
        assert (
            await client.post(
                "/api/v1/finance/wallets",
                headers=headers,
                json={"name": "Bad Icon", "icon": "BAD-ICON"},
            )
        ).status_code == 422
        assert (
            await client.post(
                "/api/v1/finance/wallets",
                headers=headers,
                json={"name": "Bad Color", "color": "blue"},
            )
        ).status_code == 422
        assert (
            await client.post(
                "/api/v1/finance/wallets",
                headers=headers,
                json={"name": "   "},
            )
        ).status_code == 422

        # Totals order: default currency (IDR) first, then alphabetical (EUR, USD)
        listed = await client.get("/api/v1/finance/wallets", headers=headers)
        assert listed.status_code == 200
        assert [t["currency"] for t in listed.json()["totals"]] == ["IDR", "EUR", "USD"]
        assert listed.json()["totals"][0]["balance"] == 500000.0

        # Order validation
        all_ids = [w["id"] for w in listed.json()["items"]]
        bad_missing = await client.put(
            "/api/v1/finance/wallets/order",
            headers=headers,
            json={"wallet_ids": all_ids[:-1]},
        )
        assert bad_missing.status_code == 400
        assert bad_missing.json()["error"]["code"] == "INVALID_WALLET_ORDER"

        bad_dup = await client.put(
            "/api/v1/finance/wallets/order",
            headers=headers,
            json={"wallet_ids": [all_ids[0], all_ids[0], *all_ids[2:]]},
        )
        assert bad_dup.status_code == 400
        assert bad_dup.json()["error"]["code"] == "INVALID_WALLET_ORDER"

        reversed_ids = list(reversed(all_ids))
        ok_order = await client.put(
            "/api/v1/finance/wallets/order",
            headers=headers,
            json={"wallet_ids": reversed_ids},
        )
        assert ok_order.status_code == 200
        assert [w["id"] for w in ok_order.json()["items"]] == reversed_ids

        # Default wallet protection
        assert (
            await client.patch(
                f"/api/v1/finance/wallets/{default_w['id']}",
                headers=headers,
                json={"is_default": False},
            )
        ).json()["error"]["code"] == "WALLET_IS_DEFAULT"
        assert (
            await client.patch(
                f"/api/v1/finance/wallets/{default_w['id']}",
                headers=headers,
                json={"is_archived": True},
            )
        ).json()["error"]["code"] == "WALLET_IS_DEFAULT"
        assert (
            await client.delete(f"/api/v1/finance/wallets/{default_w['id']}", headers=headers)
        ).json()["error"]["code"] == "WALLET_IS_DEFAULT"

        # Archive EUR -> excluded from default GET & totals, cannot become default
        arch = await client.patch(
            f"/api/v1/finance/wallets/{eur['id']}",
            headers=headers,
            json={"is_archived": True},
        )
        assert arch.status_code == 200
        assert arch.json()["is_archived"] is True

        no_arch = await client.get("/api/v1/finance/wallets", headers=headers)
        assert eur["id"] not in [w["id"] for w in no_arch.json()["items"]]
        assert [t["currency"] for t in no_arch.json()["totals"]] == ["IDR", "USD"]

        with_arch = await client.get(
            "/api/v1/finance/wallets",
            params={"include_archived": "true"},
            headers=headers,
        )
        assert eur["id"] in [w["id"] for w in with_arch.json()["items"]]

        arch_def = await client.patch(
            f"/api/v1/finance/wallets/{eur['id']}",
            headers=headers,
            json={"is_default": True},
        )
        assert arch_def.status_code == 409
        assert arch_def.json()["error"]["code"] == "WALLET_ARCHIVED"

        # Move default flag to BCA
        move_def = await client.patch(
            f"/api/v1/finance/wallets/{bca['id']}",
            headers=headers,
            json={"is_default": True},
        )
        assert move_def.status_code == 200
        assert move_def.json()["is_default"] is True
        after_move = (await client.get("/api/v1/finance/wallets", headers=headers)).json()["items"]
        defaults = [w["id"] for w in after_move if w["is_default"]]
        assert defaults == [bca["id"]]

        # Currency change allowed when unused; locked when in use by tx or transfer
        chg_ok = await client.patch(
            f"/api/v1/finance/wallets/{usd['id']}",
            headers=headers,
            json={"currency": "SGD"},
        )
        assert chg_ok.status_code == 200
        assert chg_ok.json()["currency"] == "SGD"

        # Add transaction to BCA -> currency lock & delete blocked
        assert (
            await client.post(
                "/api/v1/finance/transactions",
                headers=headers,
                json={
                    "tx_type": "expense",
                    "amount": 1000,
                    "description": "Tea",
                    "wallet_id": bca["id"],
                },
            )
        ).status_code == 201
        cur_locked = await client.patch(
            f"/api/v1/finance/wallets/{bca['id']}",
            headers=headers,
            json={"currency": "USD"},
        )
        assert cur_locked.status_code == 409
        assert cur_locked.json()["error"]["code"] == "WALLET_IN_USE"

        # Transfer involving default_w (no longer default) -> currency lock & delete blocked
        assert (
            await client.post(
                "/api/v1/finance/transfers",
                headers=headers,
                json={"from_wallet_id": bca["id"], "to_wallet_id": default_w["id"], "amount": 500},
            )
        ).status_code == 201
        assert (
            await client.patch(
                f"/api/v1/finance/wallets/{default_w['id']}",
                headers=headers,
                json={"currency": "USD"},
            )
        ).json()["error"]["code"] == "WALLET_IN_USE"
        assert (
            await client.delete(f"/api/v1/finance/wallets/{default_w['id']}", headers=headers)
        ).json()["error"]["code"] == "WALLET_IN_USE"

        # Unused non-default wallet can be deleted
        assert (
            await client.delete(f"/api/v1/finance/wallets/{usd['id']}", headers=headers)
        ).status_code == 204
        assert (
            await client.delete(f"/api/v1/finance/wallets/{usd['id']}", headers=headers)
        ).status_code == 404


@pytest.mark.asyncio
async def test_one_default_wallet_db_constraint_and_concurrent_first_use(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "default.db"
    async for client, app, _cfg in _make_app_client(db_path):
        h1, u1 = await _setup_owner(client)
        h2, u2 = await _register_user(client, "u2@example.com", "user2")

        # Concurrent first use on GET /wallets
        res_wallets = await asyncio.gather(
            *[client.get("/api/v1/finance/wallets", headers=h1) for _ in range(8)]
        )
        assert all(r.status_code == 200 for r in res_wallets), [r.status_code for r in res_wallets]
        for r in res_wallets:
            assert r.json()["total"] == 1
            assert r.json()["items"][0]["is_default"] is True

        # Concurrent first use on POST /transactions
        res_txs = await asyncio.gather(
            *[
                client.post(
                    "/api/v1/finance/transactions",
                    headers=h2,
                    json={"tx_type": "expense", "amount": 100 + i, "description": f"Tx {i}"},
                )
                for i in range(6)
            ]
        )
        assert all(r.status_code == 201 for r in res_txs), [r.text for r in res_txs]
        u2_wallets = (await client.get("/api/v1/finance/wallets", headers=h2)).json()["items"]
        assert len([w for w in u2_wallets if w["is_default"]]) == 1

        # DB-level partial unique index rejects a second default wallet for same user
        async with app.state.db_session_factory() as db:
            second_default = FinanceWallet(
                user_id=u1,
                name="Illegal Second Default",
                normalized_name="Illegal Second Default".casefold(),
                wallet_type="cash",
                icon="wallet",
                color="#2563EB",
                currency="IDR",
                initial_balance=Decimal("0.00"),
                sort_order=99,
                is_default=True,
                is_archived=False,
            )
            db.add(second_default)
            with pytest.raises(IntegrityError):
                await db.commit()
            await db.rollback()


@pytest.mark.asyncio
async def test_balance_exact_decimals_and_aggregate_queries(tmp_path: Path) -> None:
    db_path = tmp_path / "balance.db"
    async for client, app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        w_a = (
            await client.post(
                "/api/v1/finance/wallets",
                headers=headers,
                json={"name": "Wallet A", "initial_balance": 0.10},
            )
        ).json()["id"]
        w_b = (
            await client.post(
                "/api/v1/finance/wallets",
                headers=headers,
                json={"name": "Wallet B", "initial_balance": 0.00},
            )
        ).json()["id"]

        # 0.10 + 0.20 == 0.30 exact
        tx_inc = (
            await client.post(
                "/api/v1/finance/transactions",
                headers=headers,
                json={
                    "tx_type": "income",
                    "amount": 0.20,
                    "description": "Decimal income",
                    "wallet_id": w_a,
                },
            )
        ).json()["id"]
        wallets = {
            w["id"]: w["balance"]
            for w in (await client.get("/api/v1/finance/wallets", headers=headers)).json()["items"]
        }
        assert wallets[w_a] == 0.3

        # Expense 0.05 -> 0.25
        tx_exp = (
            await client.post(
                "/api/v1/finance/transactions",
                headers=headers,
                json={
                    "tx_type": "expense",
                    "amount": 0.05,
                    "description": "Decimal expense",
                    "wallet_id": w_a,
                },
            )
        ).json()["id"]

        # Transfers both ways: A->B 0.15, B->A 0.05 => A=0.15, B=0.10
        tr_ab = (
            await client.post(
                "/api/v1/finance/transfers",
                headers=headers,
                json={"from_wallet_id": w_a, "to_wallet_id": w_b, "amount": 0.15},
            )
        ).json()["id"]
        tr_ba = (
            await client.post(
                "/api/v1/finance/transfers",
                headers=headers,
                json={"from_wallet_id": w_b, "to_wallet_id": w_a, "amount": 0.05},
            )
        ).json()["id"]

        wallets = {
            w["id"]: w["balance"]
            for w in (await client.get("/api/v1/finance/wallets", headers=headers)).json()["items"]
        }
        assert wallets[w_a] == 0.15
        assert wallets[w_b] == 0.1

        # Edit income 0.20 -> 0.50 (+0.30 => A=0.45), edit tr_ab 0.15 -> 0.10 (+0.05 A, -0.05 B)
        assert (
            await client.patch(
                f"/api/v1/finance/transactions/{tx_inc}",
                headers=headers,
                json={"amount": 0.50},
            )
        ).status_code == 200
        assert (
            await client.patch(
                f"/api/v1/finance/transfers/{tr_ab}",
                headers=headers,
                json={"amount": 0.10},
            )
        ).status_code == 200
        wallets = {
            w["id"]: w["balance"]
            for w in (await client.get("/api/v1/finance/wallets", headers=headers)).json()["items"]
        }
        assert wallets[w_a] == 0.5
        assert wallets[w_b] == 0.05

        # Delete expense (+0.05 A) and delete tr_ba (-0.05 A, +0.05 B)
        assert (
            await client.delete(f"/api/v1/finance/transactions/{tx_exp}", headers=headers)
        ).status_code == 204
        assert (
            await client.delete(f"/api/v1/finance/transfers/{tr_ba}", headers=headers)
        ).status_code == 204
        wallets = {
            w["id"]: w["balance"]
            for w in (await client.get("/api/v1/finance/wallets", headers=headers)).json()["items"]
        }
        assert wallets[w_a] == 0.5
        assert wallets[w_b] == 0.1

        # Add 10 more wallets and verify GET /wallets uses constant aggregate queries (not N+1)
        for i in range(10):
            assert (
                await client.post(
                    "/api/v1/finance/wallets",
                    headers=headers,
                    json={"name": f"Extra {i}", "initial_balance": i},
                )
            ).status_code == 201

        sql_statements: list[str] = []

        def _count_queries(
            _conn: Any,
            _cursor: Any,
            statement: str,
            *_args: Any,
            _bucket: list[str] = sql_statements,
            **_kwargs: Any,
        ) -> None:
            if statement.lstrip().upper().startswith("SELECT"):
                _bucket.append(statement)

        event.listen(app.state.db_engine.sync_engine, "before_cursor_execute", _count_queries)
        try:
            r_list = await client.get("/api/v1/finance/wallets", headers=headers)
            assert r_list.status_code == 200
            assert r_list.json()["total"] == 13
        finally:
            event.remove(app.state.db_engine.sync_engine, "before_cursor_execute", _count_queries)

        # Auth user lookup + default wallet check + list wallets + 3 aggregates = 6 SELECTs
        assert len(sql_statements) <= 7, f"Expected aggregate queries, got {len(sql_statements)}"


@pytest.mark.asyncio
async def test_transfers_crud_rules_and_summary_unchanged(tmp_path: Path) -> None:
    db_path = tmp_path / "transfers.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        w_main = (await client.get("/api/v1/finance/wallets", headers=headers)).json()["items"][0][
            "id"
        ]
        w_bca = (
            await client.post(
                "/api/v1/finance/wallets",
                headers=headers,
                json={"name": "BCA", "wallet_type": "bank", "currency": "IDR"},
            )
        ).json()["id"]
        w_usd = (
            await client.post(
                "/api/v1/finance/wallets",
                headers=headers,
                json={"name": "USD", "currency": "USD"},
            )
        ).json()["id"]
        w_arch = (
            await client.post(
                "/api/v1/finance/wallets",
                headers=headers,
                json={"name": "Old", "currency": "IDR"},
            )
        ).json()["id"]
        await client.patch(
            f"/api/v1/finance/wallets/{w_arch}",
            headers=headers,
            json={"is_archived": True},
        )

        # Seed transactions & snapshot summary
        await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={"tx_type": "income", "amount": 1000000, "description": "Salary"},
        )
        await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={"tx_type": "expense", "amount": 250000, "description": "Rent"},
        )
        summary_before = (await client.get("/api/v1/finance/summary", headers=headers)).json()

        # Error rules on create
        assert (
            await client.post(
                "/api/v1/finance/transfers",
                headers=headers,
                json={"from_wallet_id": w_main, "to_wallet_id": w_main, "amount": 100},
            )
        ).json()["error"]["code"] == "TRANSFER_SAME_WALLET"
        assert (
            await client.post(
                "/api/v1/finance/transfers",
                headers=headers,
                json={"from_wallet_id": w_main, "to_wallet_id": w_usd, "amount": 100},
            )
        ).json()["error"]["code"] == "WALLET_CURRENCY_MISMATCH"
        assert (
            await client.post(
                "/api/v1/finance/transfers",
                headers=headers,
                json={"from_wallet_id": w_main, "to_wallet_id": w_arch, "amount": 100},
            )
        ).json()["error"]["code"] == "WALLET_ARCHIVED"
        assert (
            await client.post(
                "/api/v1/finance/transfers",
                headers=headers,
                json={"from_wallet_id": w_main, "to_wallet_id": "missing", "amount": 100},
            )
        ).status_code == 404

        # Valid transfers in two months
        t1 = (
            await client.post(
                "/api/v1/finance/transfers",
                headers=headers,
                json={
                    "from_wallet_id": w_main,
                    "to_wallet_id": w_bca,
                    "amount": 200000,
                    "occurred_at": "2026-11-15T10:00:00Z",
                    "notes": "Nov move",
                },
            )
        ).json()
        t2 = (
            await client.post(
                "/api/v1/finance/transfers",
                headers=headers,
                json={
                    "from_wallet_id": w_bca,
                    "to_wallet_id": w_main,
                    "amount": 50000,
                    "occurred_at": "2026-12-10T10:00:00Z",
                    "notes": "Dec move",
                },
            )
        ).json()

        # Summary must be identical after transfers
        summary_after = (await client.get("/api/v1/finance/summary", headers=headers)).json()
        assert summary_after["total_income"] == summary_before["total_income"]
        assert summary_after["total_expense"] == summary_before["total_expense"]
        assert summary_after["net_cashflow"] == summary_before["net_cashflow"]

        # List filters: newest first, wallet_id matches either side, month, offset/limit
        all_tr = (
            await client.get(
                "/api/v1/finance/transfers",
                params={"wallet_id": w_bca, "limit": 1, "offset": 1},
                headers=headers,
            )
        ).json()
        assert all_tr["total"] == 2
        assert len(all_tr["items"]) == 1
        assert all_tr["items"][0]["id"] == t1["id"]

        dec_tr = (
            await client.get(
                "/api/v1/finance/transfers",
                params={"month": "2026-12"},
                headers=headers,
            )
        ).json()
        assert dec_tr["total"] == 1
        assert dec_tr["items"][0]["id"] == t2["id"]

        bad_month = await client.get(
            "/api/v1/finance/transfers",
            params={"month": "2026-13"},
            headers=headers,
        )
        assert bad_month.status_code == 400
        assert bad_month.json()["error"]["code"] == "INVALID_MONTH"

        # PATCH & DELETE
        upd = await client.patch(
            f"/api/v1/finance/transfers/{t2['id']}",
            headers=headers,
            json={"amount": 75000, "notes": "Updated"},
        )
        assert upd.status_code == 200
        assert upd.json()["amount"] == 75000.0
        assert upd.json()["notes"] == "Updated"

        assert (
            await client.patch(
                f"/api/v1/finance/transfers/{t2['id']}",
                headers=headers,
                json={"to_wallet_id": w_arch},
            )
        ).json()["error"]["code"] == "WALLET_ARCHIVED"
        assert (
            await client.patch(
                "/api/v1/finance/transfers/does-not-exist",
                headers=headers,
                json={"amount": 10},
            )
        ).status_code == 404

        assert (
            await client.delete(f"/api/v1/finance/transfers/{t1['id']}", headers=headers)
        ).status_code == 204
        assert (
            await client.delete(f"/api/v1/finance/transfers/{t1['id']}", headers=headers)
        ).status_code == 404


@pytest.mark.asyncio
async def test_transactions_wallet_resolution_search_q_and_offset(tmp_path: Path) -> None:
    db_path = tmp_path / "tx_wallets.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        w_main = (await client.get("/api/v1/finance/wallets", headers=headers)).json()["items"][0][
            "id"
        ]
        w_usd = (
            await client.post(
                "/api/v1/finance/wallets",
                headers=headers,
                json={"name": "USD Bank", "currency": "USD"},
            )
        ).json()["id"]
        w_arch = (
            await client.post(
                "/api/v1/finance/wallets",
                headers=headers,
                json={"name": "Archived Wallet", "currency": "IDR"},
            )
        ).json()["id"]

        # Create tx with wallet_id (no currency) -> inherits wallet currency USD
        tx_usd_1 = (
            await client.post(
                "/api/v1/finance/transactions",
                headers=headers,
                json={
                    "tx_type": "expense",
                    "amount": 12.5,
                    "description": "100% organic coffee",
                    "wallet_id": w_usd,
                },
            )
        ).json()
        assert tx_usd_1["wallet_id"] == w_usd
        assert tx_usd_1["currency"] == "USD"

        # Explicit mismatched currency with wallet_id -> 400 WALLET_CURRENCY_MISMATCH
        bad_cur = await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 10,
                "description": "Mismatch",
                "wallet_id": w_usd,
                "currency": "IDR",
            },
        )
        assert bad_cur.status_code == 400
        assert bad_cur.json()["error"]["code"] == "WALLET_CURRENCY_MISMATCH"

        # Without wallet_id + currency matching existing non-archived wallet (USD)
        tx_usd_2 = (
            await client.post(
                "/api/v1/finance/transactions",
                headers=headers,
                json={
                    "tx_type": "expense",
                    "amount": 20,
                    "currency": "USD",
                    "description": "1000 beans",
                    "notes": "code_alpha note",
                },
            )
        ).json()
        assert tx_usd_2["wallet_id"] == w_usd

        # Without wallet_id + brand new currency JPY -> creates Main Wallet (JPY)
        tx_jpy = (
            await client.post(
                "/api/v1/finance/transactions",
                headers=headers,
                json={
                    "tx_type": "expense",
                    "amount": 900,
                    "currency": "JPY",
                    "description": "Ramen",
                    "notes": "codexalpha",
                },
            )
        ).json()
        wallets_now = (await client.get("/api/v1/finance/wallets", headers=headers)).json()["items"]
        jpy_wallets = [w for w in wallets_now if w["currency"] == "JPY"]
        assert len(jpy_wallets) == 1
        assert jpy_wallets[0]["name"] == "Main Wallet (JPY)"
        assert jpy_wallets[0]["is_default"] is False
        assert tx_jpy["wallet_id"] == jpy_wallets[0]["id"]

        # Create tx in w_arch before archiving, then archive w_arch
        tx_in_arch = (
            await client.post(
                "/api/v1/finance/transactions",
                headers=headers,
                json={
                    "tx_type": "expense",
                    "amount": 5000,
                    "description": "Old tx",
                    "wallet_id": w_arch,
                },
            )
        ).json()
        await client.patch(
            f"/api/v1/finance/wallets/{w_arch}",
            headers=headers,
            json={"is_archived": True},
        )

        # Creating in or moving to archived wallet -> 409 WALLET_ARCHIVED
        assert (
            await client.post(
                "/api/v1/finance/transactions",
                headers=headers,
                json={
                    "tx_type": "expense",
                    "amount": 1000,
                    "description": "Blocked",
                    "wallet_id": w_arch,
                },
            )
        ).json()["error"]["code"] == "WALLET_ARCHIVED"
        assert (
            await client.patch(
                f"/api/v1/finance/transactions/{tx_usd_1['id']}",
                headers=headers,
                json={"wallet_id": w_arch},
            )
        ).json()["error"]["code"] == "WALLET_ARCHIVED"

        # Editing other fields of tx already in archived wallet is allowed
        edit_arch_tx = await client.patch(
            f"/api/v1/finance/transactions/{tx_in_arch['id']}",
            headers=headers,
            json={"description": "Edited old tx"},
        )
        assert edit_arch_tx.status_code == 200
        assert edit_arch_tx.json()["description"] == "Edited old tx"

        # Changing wallet_id alone adopts new wallet's currency; changing currency alone fails
        assert (
            await client.patch(
                f"/api/v1/finance/transactions/{tx_usd_1['id']}",
                headers=headers,
                json={"currency": "IDR"},
            )
        ).json()["error"]["code"] == "WALLET_CURRENCY_MISMATCH"

        moved = await client.patch(
            f"/api/v1/finance/transactions/{tx_usd_1['id']}",
            headers=headers,
            json={"wallet_id": w_main},
        )
        assert moved.status_code == 200
        assert moved.json()["wallet_id"] == w_main
        assert moved.json()["currency"] == "IDR"

        # Search q with literal % and _ (not wildcards), blank q ignored
        q_pct = (
            await client.get(
                "/api/v1/finance/transactions",
                params={"q": "100%"},
                headers=headers,
            )
        ).json()
        assert q_pct["total"] == 1
        assert q_pct["items"][0]["id"] == tx_usd_1["id"]

        q_underscore = (
            await client.get(
                "/api/v1/finance/transactions",
                params={"q": "CODE_ALPHA"},
                headers=headers,
            )
        ).json()
        assert q_underscore["total"] == 1
        assert q_underscore["items"][0]["id"] == tx_usd_2["id"]

        q_blank = (
            await client.get(
                "/api/v1/finance/transactions",
                params={"q": "   "},
                headers=headers,
            )
        ).json()
        assert q_blank["total"] == 4

        # Filter by wallet_id and offset/limit with total unaffected
        by_w = (
            await client.get(
                "/api/v1/finance/transactions",
                params={"wallet_id": w_usd},
                headers=headers,
            )
        ).json()
        assert by_w["total"] == 1
        assert by_w["items"][0]["id"] == tx_usd_2["id"]

        paged = (
            await client.get(
                "/api/v1/finance/transactions",
                params={"limit": 2, "offset": 2},
                headers=headers,
            )
        ).json()
        assert paged["total"] == 4
        assert len(paged["items"]) == 2


@pytest.mark.asyncio
async def test_assistant_tools_wallets_transfers_and_undo(tmp_path: Path) -> None:
    db_path = tmp_path / "tools.db"
    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)

        tool_names = {t["name"] for t in ASSISTANT_TOOLS}
        assert "list_wallets" in tool_names
        assert "transfer_between_wallets" in tool_names

        bca = (
            await client.post(
                "/api/v1/finance/wallets",
                headers=headers,
                json={"name": "BCA", "wallet_type": "bank", "initial_balance": 1000000},
            )
        ).json()

        async with app.state.db_session_factory() as db:
            # list_wallets tool
            lw = await dispatch_tool_call(
                db, uid, tool_name="list_wallets", arguments={}, settings=cfg
            )
            assert lw.state == "completed"
            assert lw.output["total"] == 2

            # record_transaction with unknown wallet -> failed, lists names, no proposal/tx
            bad_rec = await dispatch_tool_call(
                db,
                uid,
                tool_name="record_transaction",
                arguments={
                    "tx_type": "expense",
                    "amount": 25000,
                    "description": "Snack",
                    "wallet": "GoPay",
                },
                settings=cfg,
            )
            assert bad_rec.state == "failed"
            assert "Main Wallet" in bad_rec.summary
            assert "BCA" in bad_rec.summary
            assert bad_rec.proposal is None
            proposals_count = len(
                (await db.execute(select(ActionProposal).where(ActionProposal.user_id == uid)))
                .scalars()
                .all()
            )
            assert proposals_count == 0

            # list_transactions with unknown wallet -> failed with available names
            bad_list = await dispatch_tool_call(
                db,
                uid,
                tool_name="list_transactions",
                arguments={"wallet": "Unknown"},
                settings=cfg,
            )
            assert bad_list.state == "failed"
            assert "BCA" in bad_list.summary

            # record_transaction with wallet name (case-insensitive) -> payload has name + ID
            ok_rec = await dispatch_tool_call(
                db,
                uid,
                tool_name="record_transaction",
                arguments={
                    "tx_type": "expense",
                    "amount": 50000,
                    "description": "Coffee",
                    "wallet": "bca",
                    "category": "food",
                },
                settings=cfg,
            )
            assert ok_rec.state == "completed"
            assert ok_rec.proposal is not None
            assert ok_rec.proposal.payload["wallet_id"] == bca["id"]
            assert ok_rec.proposal.payload["wallet_name"] == "BCA"
            tx_id = ok_rec.output["result"]["transaction_id"]

            # list_transactions filtered by wallet name (case-insensitive)
            ok_list = await dispatch_tool_call(
                db,
                uid,
                tool_name="list_transactions",
                arguments={"wallet": "BCA"},
                settings=cfg,
            )
            assert ok_list.state == "completed"
            assert ok_list.output["total"] == 1
            assert ok_list.output["items"][0]["id"] == tx_id

            # transfer_between_wallets -> risk medium -> pending proposal with names & IDs
            tr_res = await dispatch_tool_call(
                db,
                uid,
                tool_name="transfer_between_wallets",
                arguments={
                    "from_wallet": "bca",
                    "to_wallet": "main wallet",
                    "amount": 200000,
                    "notes": "Top up cash",
                },
                settings=cfg,
            )
            assert tr_res.state == "completed"
            assert tr_res.proposal is not None
            assert tr_res.proposal.status == "pending"
            assert tr_res.proposal.risk_level == "medium"
            assert tr_res.proposal.payload["from_wallet_id"] == bca["id"]
            assert tr_res.proposal.payload["from_wallet_name"] == "BCA"
            assert tr_res.proposal.payload["to_wallet_name"] == "Main Wallet"

            # Approve transfer -> balances update
            approved = await approve_action_proposal(db, uid, tr_res.proposal.id)
            assert approved.status == "executed"
            assert approved.can_undo is True

        wallets_after = {
            w["name"]: w["balance"]
            for w in (await client.get("/api/v1/finance/wallets", headers=headers)).json()["items"]
        }
        assert wallets_after["BCA"] == 750000.0
        assert wallets_after["Main Wallet"] == 200000.0

        # Undo transfer -> transfer removed, balances restored
        async with app.state.db_session_factory() as db:
            undone = await undo_action_proposal(db, uid, tr_res.proposal.id)
            assert undone.status == "undone"

        wallets_undone = {
            w["name"]: w["balance"]
            for w in (await client.get("/api/v1/finance/wallets", headers=headers)).json()["items"]
        }
        assert wallets_undone["BCA"] == 950000.0
        assert wallets_undone["Main Wallet"] == 0.0

        # Undo of delete_transaction restores original wallet
        async with app.state.db_session_factory() as db:
            del_res = await dispatch_tool_call(
                db,
                uid,
                tool_name="delete_transaction",
                arguments={"transaction_id": tx_id},
                settings=cfg,
            )
            assert del_res.proposal is not None
            await approve_action_proposal(db, uid, del_res.proposal.id)
            await undo_action_proposal(db, uid, del_res.proposal.id)

            restored = (
                await db.execute(
                    select(FinanceTransaction).where(FinanceTransaction.id == tx_id)
                )
            ).scalar_one()
            assert restored.wallet_id == bca["id"]

            # Undo of delete_transaction with legacy snapshot (no wallet_id) falls back to section 4
            legacy_tx_id = str(uuid4())
            legacy_prop = ActionProposal(
                user_id=uid,
                action_type="delete_transaction",
                risk_level="high",
                payload_json={"transaction_id": legacy_tx_id},
                status="executed",
                result_json={"deleted_transaction_id": legacy_tx_id},
                undo_payload_json={
                    "undo_action": "recreate_transaction",
                    "transaction": {
                        "id": legacy_tx_id,
                        "tx_type": "expense",
                        "amount": 15.0,
                        "currency": "USD",
                        "category": "food",
                        "description": "Legacy tx",
                        "occurred_at": (datetime.now(UTC) - timedelta(days=1)).isoformat(),
                    },
                },
            )
            db.add(legacy_prop)
            await db.commit()
            await db.refresh(legacy_prop)

            await undo_action_proposal(db, uid, legacy_prop.id)
            restored_legacy = (
                await db.execute(
                    select(FinanceTransaction).where(FinanceTransaction.id == legacy_tx_id)
                )
            ).scalar_one()
            assert restored_legacy.currency == "USD"
            usd_wallet = (
                await db.execute(
                    select(FinanceWallet).where(FinanceWallet.id == restored_legacy.wallet_id)
                )
            ).scalar_one()
            assert usd_wallet.name == "Main Wallet (USD)"

            # Undo when original wallet was deleted falls back to section 4
            missing_w_tx_id = str(uuid4())
            gone_prop = ActionProposal(
                user_id=uid,
                action_type="delete_transaction",
                risk_level="high",
                payload_json={"transaction_id": missing_w_tx_id},
                status="executed",
                result_json={"deleted_transaction_id": missing_w_tx_id},
                undo_payload_json={
                    "undo_action": "recreate_transaction",
                    "transaction": {
                        "id": missing_w_tx_id,
                        "wallet_id": str(uuid4()),
                        "tx_type": "expense",
                        "amount": 10000.0,
                        "currency": "IDR",
                        "category": "food",
                        "description": "Gone wallet tx",
                        "occurred_at": datetime.now(UTC).isoformat(),
                    },
                },
            )
            db.add(gone_prop)
            await db.commit()
            await db.refresh(gone_prop)

            await undo_action_proposal(db, uid, gone_prop.id)
            restored_gone = (
                await db.execute(
                    select(FinanceTransaction).where(FinanceTransaction.id == missing_w_tx_id)
                )
            ).scalar_one()
            default_w = (
                await db.execute(
                    select(FinanceWallet).where(
                        FinanceWallet.user_id == uid, FinanceWallet.is_default.is_(True)
                    )
                )
            ).scalar_one()
            assert restored_gone.wallet_id == default_w.id


@pytest.mark.asyncio
async def test_user_isolation_wallets_transfers_and_transactions(tmp_path: Path) -> None:
    db_path = tmp_path / "isolation.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        h_a, _u_a = await _setup_owner(client)
        h_b, _u_b = await _register_user(client, "bob@example.com", "bob")

        a_main = (await client.get("/api/v1/finance/wallets", headers=h_a)).json()["items"][0]["id"]
        a_bca = (
            await client.post(
                "/api/v1/finance/wallets",
                headers=h_a,
                json={"name": "A BCA"},
            )
        ).json()["id"]
        a_tx = (
            await client.post(
                "/api/v1/finance/transactions",
                headers=h_a,
                json={
                    "tx_type": "expense",
                    "amount": 1000,
                    "description": "A tx",
                    "wallet_id": a_bca,
                },
            )
        ).json()["id"]
        a_tr = (
            await client.post(
                "/api/v1/finance/transfers",
                headers=h_a,
                json={"from_wallet_id": a_main, "to_wallet_id": a_bca, "amount": 500},
            )
        ).json()["id"]

        b_main = (await client.get("/api/v1/finance/wallets", headers=h_b)).json()["items"][0]["id"]
        b_tx = (
            await client.post(
                "/api/v1/finance/transactions",
                headers=h_b,
                json={"tx_type": "expense", "amount": 2000, "description": "B tx"},
            )
        ).json()["id"]

        # B cannot read, edit, delete, or reference A's wallet, transfer, or transaction
        assert (
            await client.patch(
                f"/api/v1/finance/wallets/{a_bca}",
                headers=h_b,
                json={"name": "Stolen"},
            )
        ).status_code == 404
        assert (
            await client.delete(f"/api/v1/finance/wallets/{a_bca}", headers=h_b)
        ).status_code == 404
        assert (
            await client.post(
                "/api/v1/finance/transactions",
                headers=h_b,
                json={
                    "tx_type": "expense",
                    "amount": 100,
                    "description": "Hack",
                    "wallet_id": a_bca,
                },
            )
        ).status_code == 404
        assert (
            await client.patch(
                f"/api/v1/finance/transactions/{a_tx}",
                headers=h_b,
                json={"amount": 1},
            )
        ).status_code == 404
        assert (
            await client.patch(
                f"/api/v1/finance/transactions/{b_tx}",
                headers=h_b,
                json={"wallet_id": a_bca},
            )
        ).status_code == 404
        assert (
            await client.post(
                "/api/v1/finance/transfers",
                headers=h_b,
                json={"from_wallet_id": a_bca, "to_wallet_id": b_main, "amount": 100},
            )
        ).status_code == 404
        assert (
            await client.post(
                "/api/v1/finance/transfers",
                headers=h_b,
                json={"from_wallet_id": b_main, "to_wallet_id": a_bca, "amount": 100},
            )
        ).status_code == 404
        assert (
            await client.patch(
                f"/api/v1/finance/transfers/{a_tr}",
                headers=h_b,
                json={"amount": 1},
            )
        ).status_code == 404
        assert (
            await client.delete(f"/api/v1/finance/transfers/{a_tr}", headers=h_b)
        ).status_code == 404
        assert (
            await client.get("/api/v1/finance/transfers", headers=h_b)
        ).json()["total"] == 0
        assert (
            await client.get("/api/v1/finance/transactions", headers=h_b)
        ).json()["total"] == 1


@pytest.mark.asyncio
async def test_wallet_name_non_ascii_casefold_uniqueness(tmp_path: Path) -> None:
    db_path = tmp_path / "unicode_name.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        first = await client.post(
            "/api/v1/finance/wallets",
            headers=headers,
            json={"name": "École"},
        )
        assert first.status_code == 201, first.text

        dup = await client.post(
            "/api/v1/finance/wallets",
            headers=headers,
            json={"name": "éCOLE"},
        )
        assert dup.status_code == 409, dup.text
        assert dup.json()["error"]["code"] == "WALLET_NAME_EXISTS"

        other = await client.post(
            "/api/v1/finance/wallets",
            headers=headers,
            json={"name": "Savings"},
        )
        assert other.status_code == 201
        rename_dup = await client.patch(
            f"/api/v1/finance/wallets/{other.json()['id']}",
            headers=headers,
            json={"name": "ÉCOLE"},
        )
        assert rename_dup.status_code == 409, rename_dup.text
        assert rename_dup.json()["error"]["code"] == "WALLET_NAME_EXISTS"


@pytest.mark.asyncio
async def test_concurrent_auto_wallet_creation_single_wallet(tmp_path: Path) -> None:
    db_path = tmp_path / "concurrent_usd.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)
        # Ensure default IDR wallet exists first
        assert (await client.get("/api/v1/finance/wallets", headers=headers)).status_code == 200

        responses = await asyncio.gather(
            *[
                client.post(
                    "/api/v1/finance/transactions",
                    headers=headers,
                    json={
                        "tx_type": "expense",
                        "amount": 10 + i,
                        "currency": "USD",
                        "description": f"USD tx {i}",
                    },
                )
                for i in range(6)
            ]
        )
        assert all(r.status_code == 201 for r in responses), [
            (r.status_code, r.text) for r in responses
        ]

        wallets = (await client.get("/api/v1/finance/wallets", headers=headers)).json()["items"]
        usd_wallets = [w for w in wallets if w["currency"] == "USD"]
        assert len(usd_wallets) == 1
        assert usd_wallets[0]["name"] == "Main Wallet (USD)"
        assert all(r.json()["wallet_id"] == usd_wallets[0]["id"] for r in responses)


@pytest.mark.asyncio
async def test_rejects_amounts_exceeding_numeric_14_2_limit(tmp_path: Path) -> None:
    db_path = tmp_path / "max_amount.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)
        w1 = (await client.get("/api/v1/finance/wallets", headers=headers)).json()["items"][0]["id"]
        w2 = (
            await client.post(
                "/api/v1/finance/wallets",
                headers=headers,
                json={"name": "BCA"},
            )
        ).json()["id"]

        for bad_val in (1e13, 1e12, -1e12):
            res_w = await client.post(
                "/api/v1/finance/wallets",
                headers=headers,
                json={"name": f"Overflow {bad_val}", "initial_balance": bad_val},
            )
            assert res_w.status_code == 422, (bad_val, res_w.text)

        res_tx = await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={"tx_type": "expense", "amount": 1e12, "description": "Huge"},
        )
        assert res_tx.status_code == 422, res_tx.text

        res_tr = await client.post(
            "/api/v1/finance/transfers",
            headers=headers,
            json={"from_wallet_id": w1, "to_wallet_id": w2, "amount": 1e12},
        )
        assert res_tr.status_code == 422, res_tr.text


@pytest.mark.asyncio
async def test_rename_that_loses_a_race_returns_conflict(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    async def name_looks_free(*_args: Any, **_kwargs: Any) -> None:
        return None

    async for client, _, _ in _make_app_client(tmp_path / "rename_race.db"):
        headers, _ = await _setup_owner(client)
        url = "/api/v1/finance/wallets"
        await client.post(url, headers=headers, json={"name": "BCA"})
        other = (await client.post(url, headers=headers, json={"name": "Cash"})).json()["id"]

        monkeypatch.setattr(finance_wallets, "_check_unique_wallet_name", name_looks_free)
        res = await client.patch(f"{url}/{other}", headers=headers, json={"name": "bca"})
        assert res.status_code == 409, res.text
        assert "WALLET_NAME_EXISTS" in res.text


@pytest.mark.asyncio
async def test_concurrent_default_switches_leave_one_default(tmp_path: Path) -> None:
    async for client, _, _ in _make_app_client(tmp_path / "default_race.db"):
        headers, _ = await _setup_owner(client)
        url = "/api/v1/finance/wallets"
        ids = [
            (await client.post(url, headers=headers, json={"name": f"Wallet {i}"})).json()["id"]
            for i in range(5)
        ]
        results = await asyncio.gather(
            *[
                client.patch(f"{url}/{wallet_id}", headers=headers, json={"is_default": True})
                for wallet_id in ids
            ]
        )
        assert {r.status_code for r in results} == {200}, [r.text for r in results]
        items = (await client.get(url, headers=headers)).json()["items"]
        assert sum(w["is_default"] for w in items) == 1


def test_normalized_wallet_name_column_fits_longest_casefold() -> None:
    longest = "\u0390" * 60  # casefold() expands each character to three
    column = FinanceWallet.__table__.c.normalized_name
    assert len(longest.casefold()) <= column.type.length


@pytest.mark.asyncio
async def test_default_wallet_race_preserves_caller_pending_changes(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "default_wallet_race_caller_tx.db"
    async for client, app, _cfg in _make_app_client(db_path):
        _headers, user_id = await _setup_owner(client)
        session_factory = app.state.db_session_factory

        async with session_factory(autoflush=False) as db1:
            pending_proposal = ActionProposal(
                user_id=user_id,
                action_type="create_transaction",
                payload_json={
                    "tx_type": "expense",
                    "amount": 25000,
                    "description": "Lunch",
                },
                status="pending",
            )
            db1.add(pending_proposal)

            real_execute = db1.execute
            raced = False

            async def racing_execute(
                statement: Any,
                *args: Any,
                _real_execute: Any = real_execute,
                _session_factory: Any = session_factory,
                _user_id: str = user_id,
                **kwargs: Any,
            ) -> Any:
                nonlocal raced
                result = await _real_execute(statement, *args, **kwargs)
                if not raced:
                    raced = True
                    async with _session_factory() as db2:
                        await finance_wallets.ensure_default_wallet(
                            db2, _user_id, commit=True
                        )
                return result

            db1.execute = racing_execute  # type: ignore[method-assign]
            wallet = await finance_wallets.ensure_default_wallet(
                db1, user_id, commit=False
            )
            assert wallet.is_default is True
            assert raced is True
            await db1.commit()

        async with session_factory() as verify_db:
            wallets = (
                await verify_db.execute(
                    select(FinanceWallet).where(FinanceWallet.user_id == user_id)
                )
            ).scalars().all()
            proposals = (
                await verify_db.execute(
                    select(ActionProposal).where(ActionProposal.user_id == user_id)
                )
            ).scalars().all()
            assert len(wallets) == 1
            assert wallets[0].is_default is True
            assert len(proposals) == 1
            assert proposals[0].id == pending_proposal.id


@pytest.mark.asyncio
async def test_currency_wallet_race_preserves_caller_pending_changes(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "currency_wallet_race_caller_tx.db"
    async for client, app, _cfg in _make_app_client(db_path):
        headers, user_id = await _setup_owner(client)
        assert (
            await client.get("/api/v1/finance/wallets", headers=headers)
        ).status_code == 200
        session_factory = app.state.db_session_factory

        async with session_factory(autoflush=False) as db1:
            pending_proposal = ActionProposal(
                user_id=user_id,
                action_type="create_transaction",
                payload_json={
                    "tx_type": "expense",
                    "amount": 15,
                    "currency": "USD",
                    "description": "Cloud bill",
                },
                status="pending",
            )
            db1.add(pending_proposal)

            real_execute = db1.execute
            raced = False
            select_count = 0

            async def racing_execute(
                statement: Any,
                *args: Any,
                _real_execute: Any = real_execute,
                _session_factory: Any = session_factory,
                _user_id: str = user_id,
                **kwargs: Any,
            ) -> Any:
                nonlocal raced, select_count
                result = await _real_execute(statement, *args, **kwargs)
                select_count += 1
                # SELECTs: 1=ensure_default_wallet, 2=matching currency,
                # 3=existing_named, 4=_next_sort_order; race right before insert.
                if not raced and select_count == 4:
                    raced = True
                    async with _session_factory() as db2:
                        await finance_wallets.resolve_wallet_for_transaction(
                            db2,
                            _user_id,
                            wallet_id=None,
                            currency="USD",
                            currency_explicit=True,
                        )
                        await db2.commit()
                return result

            db1.execute = racing_execute  # type: ignore[method-assign]
            wallet, resolved_currency = (
                await finance_wallets.resolve_wallet_for_transaction(
                    db1,
                    user_id,
                    wallet_id=None,
                    currency="USD",
                    currency_explicit=True,
                )
            )
            assert resolved_currency == "USD"
            assert wallet.name == "Main Wallet (USD)"
            assert raced is True
            await db1.commit()

        async with session_factory() as verify_db:
            usd_wallets = (
                await verify_db.execute(
                    select(FinanceWallet).where(
                        FinanceWallet.user_id == user_id,
                        FinanceWallet.currency == "USD",
                    )
                )
            ).scalars().all()
            proposals = (
                await verify_db.execute(
                    select(ActionProposal).where(ActionProposal.user_id == user_id)
                )
            ).scalars().all()
            assert len(usd_wallets) == 1
            assert usd_wallets[0].name == "Main Wallet (USD)"
            assert len(proposals) == 1
            assert proposals[0].id == pending_proposal.id


@pytest.mark.asyncio
async def test_approve_create_transaction_proposal_concurrent_with_first_wallet(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "approve_proposal_wallet_race.db"
    async for client, app, _cfg in _make_app_client(db_path):
        headers, user_id = await _setup_owner(client)
        session_factory = app.state.db_session_factory

        async with session_factory() as setup_db:
            proposal = ActionProposal(
                user_id=user_id,
                action_type="record_transaction",
                payload_json={
                    "tx_type": "expense",
                    "amount": 42000,
                    "description": "Coffee",
                },
                status="pending",
            )
            setup_db.add(proposal)
            await setup_db.commit()
            proposal_id = proposal.id

        approve_res, wallets_res = await asyncio.gather(
            client.post(f"/api/v1/actions/{proposal_id}/approve", headers=headers),
            client.get("/api/v1/finance/wallets", headers=headers),
        )
        assert approve_res.status_code == 200, approve_res.text
        assert wallets_res.status_code == 200, wallets_res.text
        assert approve_res.json()["status"] == "executed"

        async with session_factory() as verify_db:
            wallets = (
                await verify_db.execute(
                    select(FinanceWallet).where(FinanceWallet.user_id == user_id)
                )
            ).scalars().all()
            txs = (
                await verify_db.execute(
                    select(FinanceTransaction).where(
                        FinanceTransaction.user_id == user_id
                    )
                )
            ).scalars().all()
            saved_proposal = (
                await verify_db.execute(
                    select(ActionProposal).where(ActionProposal.id == proposal_id)
                )
            ).scalar_one()
            assert len(wallets) == 1
            assert wallets[0].is_default is True
            assert len(txs) == 1
            assert txs[0].wallet_id == wallets[0].id
            assert saved_proposal.status == "executed"
