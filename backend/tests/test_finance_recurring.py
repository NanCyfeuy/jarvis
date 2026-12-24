import asyncio
import csv
import io
import os
import shutil
import sqlite3
import subprocess
import sys
from collections.abc import AsyncGenerator
from datetime import UTC, date, datetime
from decimal import Decimal
from pathlib import Path
from typing import Any

import pytest
from cryptography.fernet import Fernet
from fastapi import HTTPException
from httpx import ASGITransport, AsyncClient
from sqlalchemy import event, select

from app.core.config import Settings
from app.main import create_app
from app.models.finance import (
    FinanceRecurringTransaction,
    FinanceTransaction,
    FinanceWallet,
)
from app.models.user import UserPreference
from app.schemas.finance import RecurringUpdate
from app.services import finance_recurring as finance_recurring_service
from app.services import routine_scheduler as routine_scheduler_service
from app.services.finance_recurring import (
    next_occurrence_after,
    run_due_recurring_transactions,
    update_recurring_transaction,
)
from app.services.routine_scheduler import routine_scheduler_loop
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


@pytest.fixture(scope="module")
def migrated_template_db(tmp_path_factory: pytest.TempPathFactory) -> Path:
    db_path = tmp_path_factory.mktemp("finance_recurring_tpl") / "template.db"
    res = _run_alembic(db_path, "upgrade", "head")
    assert res.returncode == 0, f"alembic upgrade failed:\n{res.stdout}\n{res.stderr}"
    return db_path


async def _make_app_client(
    template_db: Path,
    tmp_path: Path,
    *,
    name: str = "test.db",
) -> AsyncGenerator[tuple[AsyncClient, Any, Settings], None]:
    db_path = tmp_path / name
    shutil.copy2(template_db, db_path)
    cfg = Settings(
        jarvis_env="test",
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="finance-recurring-test-jwt-secret-32-chars!",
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


async def _set_user_timezone(
    app: Any,
    user_id: str,
    tz_name: str,
    *,
    quiet_hours: dict[str, Any] | None = None,
) -> None:
    async with app.state.db_session_factory() as db:
        pref = (
            await db.execute(
                select(UserPreference).where(UserPreference.user_id == user_id)
            )
        ).scalar_one_or_none()
        if pref is None:
            pref = UserPreference(
                user_id=user_id,
                timezone=tz_name,
                quiet_hours_json=quiet_hours,
            )
            db.add(pref)
        else:
            pref.timezone = tz_name
            if quiet_hours is not None:
                pref.quiet_hours_json = quiet_hours
        await db.commit()


def test_migration_0008_reversible_and_alembic_check_clean(tmp_path: Path) -> None:
    db_path = tmp_path / "mig0008.db"
    up = _run_alembic(db_path, "upgrade", "head")
    assert up.returncode == 0, f"{up.stdout}\n{up.stderr}"

    chk = _run_alembic(db_path, "check")
    assert chk.returncode == 0, f"alembic check failed:\n{chk.stdout}\n{chk.stderr}"

    con = sqlite3.connect(str(db_path))
    try:
        con.execute("PRAGMA foreign_keys = ON")
        tables = {
            r[0]
            for r in con.execute(
                "SELECT name FROM sqlite_master WHERE type='table'"
            ).fetchall()
        }
        assert "finance_recurring_transactions" in tables

        tx_cols = {
            r[1] for r in con.execute("PRAGMA table_info(finance_transactions)").fetchall()
        }
        assert "recurring_id" in tx_cols
        assert "recurring_occurrence_date" in tx_cols

        now = "2026-12-24T00:00:00+00:00"
        con.execute(
            "INSERT INTO users (id, email, username, password_hash, role, is_active, "
            "created_at, updated_at) VALUES (?, ?, ?, ?, 'owner', 1, ?, ?)",
            ("u1", "u1@example.com", "u1", "hash", now, now),
        )
        con.execute(
            "INSERT INTO finance_wallets (id, user_id, name, normalized_name, wallet_type, "
            "icon, color, currency, initial_balance, sort_order, is_default, is_archived, "
            "created_at, updated_at) VALUES (?, ?, ?, ?, 'cash', 'wallet', '#2563EB', "
            "'IDR', 0, 0, 1, 0, ?, ?)",
            ("w1", "u1", "Main Wallet", "main wallet", now, now),
        )
        con.execute(
            "INSERT INTO finance_recurring_transactions (id, user_id, wallet_id, tx_type, "
            "amount, currency, category, description, notes, frequency, interval, start_date, "
            "end_date, next_due_date, last_run_date, is_active, created_at, updated_at) "
            "VALUES (?, ?, ?, 'expense', 100.00, 'IDR', 'bills', 'Internet', NULL, "
            "'monthly', 1, '2026-12-01', NULL, '2026-12-01', NULL, 1, ?, ?)",
            ("r1", "u1", "w1", now, now),
        )
        con.execute(
            "INSERT INTO finance_transactions (id, user_id, wallet_id, recurring_id, "
            "recurring_occurrence_date, tx_type, amount, currency, category, description, "
            "occurred_at, notes, created_at, updated_at) VALUES "
            "(?, 'u1', 'w1', 'r1', '2026-12-01', 'expense', 100.00, 'IDR', 'bills', "
            "'Internet', ?, NULL, ?, ?)",
            ("t1", now, now, now),
        )
        with pytest.raises(sqlite3.IntegrityError):
            con.execute(
                "INSERT INTO finance_transactions (id, user_id, wallet_id, recurring_id, "
                "recurring_occurrence_date, tx_type, amount, currency, category, description, "
                "occurred_at, notes, created_at, updated_at) VALUES "
                "(?, 'u1', 'w1', 'r1', '2026-12-01', 'expense', 100.00, 'IDR', 'bills', "
                "'Internet dup', ?, NULL, ?, ?)",
                ("t2", now, now, now),
            )
        # Multiple manual transactions with NULL recurring_id are allowed.
        for tid in ("m1", "m2"):
            con.execute(
                "INSERT INTO finance_transactions (id, user_id, wallet_id, recurring_id, "
                "recurring_occurrence_date, tx_type, amount, currency, category, description, "
                "occurred_at, notes, created_at, updated_at) VALUES "
                "(?, 'u1', 'w1', NULL, NULL, 'expense', 50.00, 'IDR', 'food', 'Lunch', "
                "?, NULL, ?, ?)",
                (tid, now, now, now),
            )
        con.execute("DELETE FROM finance_recurring_transactions WHERE id = 'r1'")
        kept = con.execute(
            "SELECT recurring_id FROM finance_transactions WHERE id = 't1'"
        ).fetchone()
        assert kept == (None,)
        con.commit()
    finally:
        con.close()

    down = _run_alembic(db_path, "downgrade", "0007")
    assert down.returncode == 0, f"downgrade 0007 failed:\n{down.stdout}\n{down.stderr}"

    up2 = _run_alembic(db_path, "upgrade", "head")
    assert up2.returncode == 0, f"re-upgrade failed:\n{up2.stdout}\n{up2.stderr}"

    pg_sql = _run_alembic(
        None,
        "upgrade",
        "0007:0008",
        "--sql",
        database_url="postgresql+asyncpg://user:pass@localhost/jarvis",
    )
    assert pg_sql.returncode == 0, f"postgres sql failed:\n{pg_sql.stdout}\n{pg_sql.stderr}"
    assert "CREATE TABLE finance_recurring_transactions" in pg_sql.stdout
    assert "ON DELETE SET NULL" in pg_sql.stdout
    assert "uq_finance_transactions_recurring_occurrence" in pg_sql.stdout


@pytest.mark.asyncio
async def test_deleting_recurring_rule_keeps_created_transactions(
    migrated_template_db: Path, tmp_path: Path
) -> None:
    async for client, app, _ in _make_app_client(migrated_template_db, tmp_path):
        headers, user_id = await _setup_owner(client)
        await _set_user_timezone(app, user_id, "UTC")

        create_res = await client.post(
            "/api/v1/finance/recurring",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 350000,
                "description": "Internet Fiber",
                "frequency": "monthly",
                "start_date": "2026-12-01",
            },
        )
        assert create_res.status_code == 201, create_res.text
        rule_id = create_res.json()["id"]

        async with app.state.db_session_factory() as db:
            run_out = await run_due_recurring_transactions(
                db, user_id=user_id, now_utc=datetime(2026, 12, 5, 12, 0, tzinfo=UTC)
            )
        assert run_out.created == 1
        tx_id = run_out.transactions[0].id
        assert run_out.transactions[0].recurring_id == rule_id

        del_res = await client.delete(
            f"/api/v1/finance/recurring/{rule_id}", headers=headers
        )
        assert del_res.status_code == 204

        txs = await client.get("/api/v1/finance/transactions", headers=headers)
        assert txs.status_code == 200
        items = txs.json()["items"]
        assert len(items) == 1
        assert items[0]["id"] == tx_id
        assert items[0]["recurring_id"] is None


@pytest.mark.asyncio
async def test_recurring_crud_wallet_resolution_and_ordering(
    migrated_template_db: Path, tmp_path: Path
) -> None:
    async for client, app, _ in _make_app_client(migrated_template_db, tmp_path):
        headers, user_id = await _setup_owner(client)

        usd_wallet_res = await client.post(
            "/api/v1/finance/wallets",
            headers=headers,
            json={"name": "USD Card", "wallet_type": "bank", "currency": "USD"},
        )
        assert usd_wallet_res.status_code == 201
        usd_wallet_id = usd_wallet_res.json()["id"]

        archived_wallet_res = await client.post(
            "/api/v1/finance/wallets",
            headers=headers,
            json={"name": "Old Wallet", "wallet_type": "cash", "currency": "IDR"},
        )
        archived_wallet_id = archived_wallet_res.json()["id"]
        arch = await client.patch(
            f"/api/v1/finance/wallets/{archived_wallet_id}",
            headers=headers,
            json={"is_archived": True},
        )
        assert arch.status_code == 200

        # Archived wallet rejected on create.
        bad_arch = await client.post(
            "/api/v1/finance/recurring",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 50000,
                "description": "Archived test",
                "frequency": "monthly",
                "start_date": "2026-12-01",
                "wallet_id": archived_wallet_id,
            },
        )
        assert bad_arch.status_code == 409
        assert bad_arch.json()["error"]["code"] == "WALLET_ARCHIVED"

        # Year bounds 1900-2199 enforced.
        for bad_date in ("0001-01-01", "9999-12-31"):
            bad = await client.post(
                "/api/v1/finance/recurring",
                headers=headers,
                json={
                    "tx_type": "expense",
                    "amount": 100,
                    "description": "Out of bounds",
                    "frequency": "monthly",
                    "start_date": bad_date,
                },
            )
            assert bad.status_code == 422

        # Default wallet resolution + auto category inference.
        r1 = await client.post(
            "/api/v1/finance/recurring",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 350000,
                "description": "Internet Wifi",
                "frequency": "monthly",
                "start_date": "2027-02-01",
            },
        )
        assert r1.status_code == 201, r1.text
        r1_data = r1.json()
        assert r1_data["currency"] == "IDR"
        assert r1_data["category"] == "bills"
        assert r1_data["next_due_date"] == "2027-02-01"
        assert r1_data["is_active"] is True

        # Explicit USD wallet + earlier due date.
        r2 = await client.post(
            "/api/v1/finance/recurring",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 15.99,
                "description": "Cloud Server",
                "frequency": "monthly",
                "start_date": "2027-01-15",
                "end_date": "2027-06-15",
                "wallet_id": usd_wallet_id,
                "category": "  Cloud  ",
            },
        )
        assert r2.status_code == 201
        r2_data = r2.json()
        assert r2_data["currency"] == "USD"
        assert r2_data["category"] == "cloud"

        # Pause r2 so it sorts after active r1.
        p2 = await client.patch(
            f"/api/v1/finance/recurring/{r2_data['id']}",
            headers=headers,
            json={"is_active": False},
        )
        assert p2.status_code == 200
        assert p2.json()["is_active"] is False

        lst = await client.get("/api/v1/finance/recurring", headers=headers)
        assert lst.status_code == 200
        assert lst.json()["total"] == 2
        assert [i["id"] for i in lst.json()["items"]] == [r1_data["id"], r2_data["id"]]

        # PATCH wallet changes currency, PATCH unknown ID returns 404 RECURRING_NOT_FOUND.
        upd = await client.patch(
            f"/api/v1/finance/recurring/{r1_data['id']}",
            headers=headers,
            json={"wallet_id": usd_wallet_id, "amount": 25.0},
        )
        assert upd.status_code == 200
        assert upd.json()["currency"] == "USD"
        assert upd.json()["amount"] == 25.0

        not_found = await client.patch(
            "/api/v1/finance/recurring/nonexistent-id",
            headers=headers,
            json={"amount": 10},
        )
        assert not_found.status_code == 404
        assert not_found.json()["error"]["code"] == "RECURRING_NOT_FOUND"

        # Race condition: concurrent delete before flush raises 404 RECURRING_NOT_FOUND.
        async with app.state.db_session_factory() as db_upd:
            deleted = False
            race_db_path = str(tmp_path / "test.db")
            race_rule_id = r1_data["id"]

            def _delete_before_flush(
                session: Any,
                flush_context: Any,
                instances: Any,
                *,
                _db_path: str = race_db_path,
                _rule_id: str = race_rule_id,
            ) -> None:
                nonlocal deleted
                if deleted:
                    return
                deleted = True
                con = sqlite3.connect(_db_path)
                try:
                    con.execute(
                        "DELETE FROM finance_recurring_transactions WHERE id = ?",
                        (_rule_id,),
                    )
                    con.commit()
                finally:
                    con.close()

            event.listen(db_upd.sync_session, "before_flush", _delete_before_flush)
            try:
                with pytest.raises(HTTPException) as exc_info:
                    await update_recurring_transaction(
                        db_upd,
                        user_id,
                        r1_data["id"],
                        RecurringUpdate(description="Race Edit"),
                    )
                assert exc_info.value.status_code == 404
                assert exc_info.value.detail["code"] == "RECURRING_NOT_FOUND"
            finally:
                event.remove(db_upd.sync_session, "before_flush", _delete_before_flush)


@pytest.mark.asyncio
async def test_recurring_pause_and_reactivate_skips_missed_dates(
    migrated_template_db: Path, tmp_path: Path
) -> None:
    async for client, app, _ in _make_app_client(migrated_template_db, tmp_path):
        headers, user_id = await _setup_owner(client)
        await _set_user_timezone(app, user_id, "UTC")

        res = await client.post(
            "/api/v1/finance/recurring",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 100000,
                "description": "Gym",
                "frequency": "monthly",
                "start_date": "2026-10-01",
            },
        )
        rule_id = res.json()["id"]

        # Run October occurrence.
        async with app.state.db_session_factory() as db:
            run1 = await run_due_recurring_transactions(
                db, user_id=user_id, now_utc=datetime(2026, 10, 2, 0, 0, tzinfo=UTC)
            )
        assert run1.created == 1

        # Pause rule.
        p = await client.patch(
            f"/api/v1/finance/recurring/{rule_id}",
            headers=headers,
            json={"is_active": False},
        )
        assert p.status_code == 200

        # Reactivate on 2027-01-15: Nov, Dec, Jan 1 were missed and must be skipped.
        async with app.state.db_session_factory() as db:
            reactivated = await update_recurring_transaction(
                db,
                user_id,
                rule_id,
                RecurringUpdate(is_active=True),
                now_utc=datetime(2027, 1, 15, 10, 0, tzinfo=UTC),
            )
        assert reactivated.is_active is True
        assert reactivated.next_due_date == date(2027, 2, 1)

        # Running due on 2027-01-15 creates nothing (no backfill).
        async with app.state.db_session_factory() as db:
            run2 = await run_due_recurring_transactions(
                db, user_id=user_id, now_utc=datetime(2027, 1, 15, 12, 0, tzinfo=UTC)
            )
        assert run2.created == 0


@pytest.mark.asyncio
async def test_wallet_archive_blocked_by_active_recurring_rule(
    migrated_template_db: Path, tmp_path: Path
) -> None:
    async for client, _, _ in _make_app_client(migrated_template_db, tmp_path):
        headers, _ = await _setup_owner(client)
        w = await client.post(
            "/api/v1/finance/wallets",
            headers=headers,
            json={"name": "BCA", "wallet_type": "bank", "currency": "IDR"},
        )
        wallet_id = w.json()["id"]

        rule = await client.post(
            "/api/v1/finance/recurring",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 200000,
                "description": "Electricity",
                "frequency": "monthly",
                "start_date": "2027-01-01",
                "wallet_id": wallet_id,
            },
        )
        rule_id = rule.json()["id"]

        arch_fail = await client.patch(
            f"/api/v1/finance/wallets/{wallet_id}",
            headers=headers,
            json={"is_archived": True},
        )
        assert arch_fail.status_code == 409
        assert arch_fail.json()["error"]["code"] == "WALLET_HAS_ACTIVE_RECURRING"

        # Pause rule -> wallet can now be archived.
        await client.patch(
            f"/api/v1/finance/recurring/{rule_id}",
            headers=headers,
            json={"is_active": False},
        )
        arch_ok = await client.patch(
            f"/api/v1/finance/wallets/{wallet_id}",
            headers=headers,
            json={"is_archived": True},
        )
        assert arch_ok.status_code == 200
        assert arch_ok.json()["is_archived"] is True

        # Reactivating rule on archived wallet is rejected.
        react_fail = await client.patch(
            f"/api/v1/finance/recurring/{rule_id}",
            headers=headers,
            json={"is_active": True},
        )
        assert react_fail.status_code == 409
        assert react_fail.json()["error"]["code"] == "WALLET_ARCHIVED"


@pytest.mark.asyncio
async def test_category_in_use_and_move_to_for_recurring_rules(
    migrated_template_db: Path, tmp_path: Path
) -> None:
    async for client, _, _ in _make_app_client(migrated_template_db, tmp_path):
        headers, _ = await _setup_owner(client)
        cat = await client.post(
            "/api/v1/finance/categories",
            headers=headers,
            json={"name": "Subscriptions", "kind": "expense"},
        )
        assert cat.status_code == 201
        cat_id = cat.json()["id"]

        rule = await client.post(
            "/api/v1/finance/recurring",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 55000,
                "description": "Music Plan",
                "frequency": "monthly",
                "start_date": "2027-01-01",
                "category": "subscriptions",
            },
        )
        assert rule.status_code == 201
        rule_id = rule.json()["id"]

        del_conflict = await client.delete(
            f"/api/v1/finance/categories/{cat_id}", headers=headers
        )
        assert del_conflict.status_code == 409
        assert del_conflict.json()["error"]["code"] == "CATEGORY_IN_USE"

        del_move = await client.delete(
            f"/api/v1/finance/categories/{cat_id}?move_to=bills", headers=headers
        )
        assert del_move.status_code == 204

        rules = await client.get("/api/v1/finance/recurring", headers=headers)
        assert rules.status_code == 200
        matched = [r for r in rules.json()["items"] if r["id"] == rule_id]
        assert len(matched) == 1
        assert matched[0]["category"] == "bills"


def test_monthly_31st_over_february_leap_and_non_leap() -> None:
    # Non-leap 2027
    start_2027 = date(2027, 1, 31)
    d1 = next_occurrence_after(start_2027, "monthly", 1, start_2027, None)
    assert d1 == date(2027, 2, 28)
    d2 = next_occurrence_after(start_2027, "monthly", 1, d1, None)
    assert d2 == date(2027, 3, 31)
    d3 = next_occurrence_after(start_2027, "monthly", 1, d2, None)
    assert d3 == date(2027, 4, 30)
    d4 = next_occurrence_after(start_2027, "monthly", 1, d3, None)
    assert d4 == date(2027, 5, 31)

    # Leap 2028
    start_2028 = date(2028, 1, 31)
    l1 = next_occurrence_after(start_2028, "monthly", 1, start_2028, None)
    assert l1 == date(2028, 2, 29)
    l2 = next_occurrence_after(start_2028, "monthly", 1, l1, None)
    assert l2 == date(2028, 3, 31)


def test_yearly_feb_29_and_intervals_and_end_date_inclusive() -> None:
    start_leap = date(2024, 2, 29)
    y1 = next_occurrence_after(start_leap, "yearly", 1, start_leap, None)
    assert y1 == date(2025, 2, 28)
    y2 = next_occurrence_after(start_leap, "yearly", 1, y1, None)
    assert y2 == date(2026, 2, 28)
    y3 = next_occurrence_after(start_leap, "yearly", 1, y2, None)
    assert y3 == date(2027, 2, 28)
    y4 = next_occurrence_after(start_leap, "yearly", 1, y3, None)
    assert y4 == date(2028, 2, 29)

    # Daily interval > 1 with inclusive end_date
    d_start = date(2026, 12, 1)
    d_end = date(2026, 12, 7)
    assert next_occurrence_after(d_start, "daily", 3, date(2026, 12, 1), d_end) == date(
        2026, 12, 4
    )
    assert next_occurrence_after(d_start, "daily", 3, date(2026, 12, 4), d_end) == date(
        2026, 12, 7
    )
    assert next_occurrence_after(d_start, "daily", 3, date(2026, 12, 7), d_end) is None

    # Weekly interval > 1
    w_start = date(2026, 12, 1)
    assert next_occurrence_after(w_start, "weekly", 2, w_start, None) == date(2026, 12, 15)


@pytest.mark.asyncio
async def test_recurring_local_day_boundaries_jakarta_and_new_york(
    migrated_template_db: Path, tmp_path: Path
) -> None:
    async for client, app, _ in _make_app_client(migrated_template_db, tmp_path):
        jkt_headers, jkt_id = await _setup_owner(client)
        ny_headers, ny_id = await _register_user(client, "ny@example.com", "nyuser")
        await _set_user_timezone(app, jkt_id, "Asia/Jakarta")
        await _set_user_timezone(app, ny_id, "America/New_York")

        for hdr in (jkt_headers, ny_headers):
            res = await client.post(
                "/api/v1/finance/recurring",
                headers=hdr,
                json={
                    "tx_type": "expense",
                    "amount": 100,
                    "description": "Holiday Fee",
                    "frequency": "daily",
                    "start_date": "2026-12-25",
                    "end_date": "2026-12-25",
                },
            )
            assert res.status_code == 201

        # 2026-12-24 20:00 UTC: Jakarta is Dec 25 03:00 (due), NY is Dec 24 15:00 (not due)
        check_time = datetime(2026, 12, 24, 20, 0, tzinfo=UTC)
        async with app.state.db_session_factory() as db:
            run_out = await run_due_recurring_transactions(db, now_utc=check_time)

        assert run_out.created == 1
        tx = run_out.transactions[0]
        assert tx.user_id == jkt_id
        # Start of local day 2026-12-25 00:00+07:00 == 2026-12-24 17:00:00Z
        assert tx.occurred_at == datetime(2026, 12, 24, 17, 0, tzinfo=UTC)

        # Now at 2026-12-25 06:00 UTC -> NY is 2026-12-25 01:00 EST (due!)
        async with app.state.db_session_factory() as db:
            run_ny = await run_due_recurring_transactions(
                db, now_utc=datetime(2026, 12, 25, 6, 0, tzinfo=UTC)
            )
        assert run_ny.created == 1
        ny_tx = run_ny.transactions[0]
        assert ny_tx.user_id == ny_id
        # Start of local day 2026-12-25 00:00-05:00 == 2026-12-25 05:00:00Z
        assert ny_tx.occurred_at == datetime(2026, 12, 25, 5, 0, tzinfo=UTC)


@pytest.mark.asyncio
async def test_run_due_creates_missed_dates_one_by_one_and_deleted_tx_stays_deleted(
    migrated_template_db: Path, tmp_path: Path
) -> None:
    async for client, app, _ in _make_app_client(migrated_template_db, tmp_path):
        headers, user_id = await _setup_owner(client)
        await _set_user_timezone(app, user_id, "UTC")

        res = await client.post(
            "/api/v1/finance/recurring",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 25000,
                "description": "Daily Coffee",
                "frequency": "daily",
                "interval": 1,
                "start_date": "2026-12-01",
                "end_date": "2026-12-03",
            },
        )
        rule_id = res.json()["id"]

        async with app.state.db_session_factory() as db:
            run_out = await run_due_recurring_transactions(
                db, user_id=user_id, now_utc=datetime(2026, 12, 5, 12, 0, tzinfo=UTC)
            )
        assert run_out.created == 3
        occ_dates = sorted(tx.occurred_at.date() for tx in run_out.transactions)
        assert occ_dates == [date(2026, 12, 1), date(2026, 12, 2), date(2026, 12, 3)]

        # Rule reached end_date -> next_due_date is null and inactive.
        rules = (await client.get("/api/v1/finance/recurring", headers=headers)).json()["items"]
        assert rules[0]["id"] == rule_id
        assert rules[0]["next_due_date"] is None
        assert rules[0]["is_active"] is False
        assert rules[0]["last_run_date"] == "2026-12-03"

        # Delete one created transaction and run again -> must not recreate it.
        del_tx = await client.delete(
            f"/api/v1/finance/transactions/{run_out.transactions[0].id}", headers=headers
        )
        assert del_tx.status_code == 204

        again = await client.post("/api/v1/finance/recurring/run-due", headers=headers)
        assert again.status_code == 200
        assert again.json()["created"] == 0
        txs = (await client.get("/api/v1/finance/transactions", headers=headers)).json()
        assert txs["total"] == 2


@pytest.mark.asyncio
async def test_concurrent_run_due_creates_no_duplicates_and_loses_nothing(
    migrated_template_db: Path, tmp_path: Path
) -> None:
    async for client, app, _ in _make_app_client(migrated_template_db, tmp_path):
        headers, user_id = await _setup_owner(client)
        await _set_user_timezone(app, user_id, "UTC")

        res = await client.post(
            "/api/v1/finance/recurring",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 10000,
                "description": "Concurrent Daily",
                "frequency": "daily",
                "start_date": "2026-12-01",
                "end_date": "2026-12-04",
            },
        )
        assert res.status_code == 201
        now_t = datetime(2026, 12, 4, 12, 0, tzinfo=UTC)

        async def _worker(
            _sf: Any = app.state.db_session_factory,
            _uid: str = user_id,
            _now: datetime = now_t,
        ) -> int:
            async with _sf() as db:
                out = await run_due_recurring_transactions(db, user_id=_uid, now_utc=_now)
                return out.created

        c1, c2 = await asyncio.gather(_worker(), _worker())
        assert c1 + c2 == 4

        async with app.state.db_session_factory() as db:
            rows = (
                (
                    await db.execute(
                        select(FinanceTransaction).where(FinanceTransaction.user_id == user_id)
                    )
                )
                .scalars()
                .all()
            )
        assert len(rows) == 4
        assert sorted(r.recurring_occurrence_date for r in rows) == [
            date(2026, 12, 1),
            date(2026, 12, 2),
            date(2026, 12, 3),
            date(2026, 12, 4),
        ]


@pytest.mark.asyncio
async def test_failing_recurring_rule_does_not_block_other_rules(
    migrated_template_db: Path, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, app, _ in _make_app_client(migrated_template_db, tmp_path):
        headers, user_id = await _setup_owner(client)
        await _set_user_timezone(app, user_id, "UTC")

        r1 = await client.post(
            "/api/v1/finance/recurring",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 100,
                "description": "Will Fail",
                "frequency": "daily",
                "start_date": "2026-12-01",
            },
        )
        r2 = await client.post(
            "/api/v1/finance/recurring",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 200,
                "description": "Will Succeed",
                "frequency": "daily",
                "start_date": "2026-12-01",
            },
        )
        bad_id = r1.json()["id"]
        good_id = r2.json()["id"]

        orig_single = finance_recurring_service._run_single_rule_due

        async def _patched_single(
            db: Any,
            rule_id: str,
            *args: Any,
            _bad_id: str = bad_id,
            _orig: Any = orig_single,
            **kwargs: Any,
        ) -> list[Any]:
            if rule_id == _bad_id:
                raise RuntimeError("Simulated rule failure")
            return await _orig(db, rule_id, *args, **kwargs)

        monkeypatch.setattr(
            finance_recurring_service, "_run_single_rule_due", _patched_single
        )

        async with app.state.db_session_factory() as db:
            run_out = await run_due_recurring_transactions(
                db, user_id=user_id, now_utc=datetime(2026, 12, 1, 12, 0, tzinfo=UTC)
            )
        assert run_out.created == 1
        assert run_out.transactions[0].recurring_id == good_id


@pytest.mark.asyncio
async def test_scheduler_loop_runs_recurring_during_quiet_hours_for_all_users(
    migrated_template_db: Path, tmp_path: Path
) -> None:
    async for client, app, cfg in _make_app_client(migrated_template_db, tmp_path):
        h1, u1 = await _setup_owner(client)
        h2, u2 = await _register_user(client, "u2@example.com", "user2")
        quiet_all_day = {"enabled": True, "start": "00:00", "end": "23:59"}
        await _set_user_timezone(app, u1, "UTC", quiet_hours=quiet_all_day)
        await _set_user_timezone(app, u2, "Asia/Jakarta", quiet_hours=quiet_all_day)

        for hdr, desc in ((h1, "Owner Rent"), (h2, "User2 Rent")):
            res = await client.post(
                "/api/v1/finance/recurring",
                headers=hdr,
                json={
                    "tx_type": "expense",
                    "amount": 500000,
                    "description": desc,
                    "frequency": "monthly",
                    "start_date": "2026-01-01",
                    "end_date": "2026-01-01",
                },
            )
            assert res.status_code == 201

        stop_event = asyncio.Event()

        async def _stop_after_tick(_ev: asyncio.Event = stop_event) -> None:
            await asyncio.sleep(0.3)
            _ev.set()

        await asyncio.gather(
            routine_scheduler_loop(app.state.db_session_factory, cfg, stop_event),
            _stop_after_tick(),
        )

        tx1 = (await client.get("/api/v1/finance/transactions", headers=h1)).json()
        tx2 = (await client.get("/api/v1/finance/transactions", headers=h2)).json()
        assert tx1["total"] == 1
        assert tx2["total"] == 1


@pytest.mark.asyncio
async def test_scheduler_loop_isolates_routine_and_recurring_failures(
    migrated_template_db: Path, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, app, cfg in _make_app_client(migrated_template_db, tmp_path):
        headers, user_id = await _setup_owner(client)
        await _set_user_timezone(app, user_id, "UTC")

        await client.post(
            "/api/v1/finance/recurring",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 100000,
                "description": "Isolated Rule",
                "frequency": "monthly",
                "start_date": "2026-01-01",
                "end_date": "2026-01-01",
            },
        )

        # Part A: routine scheduler raises -> recurring still executes.
        orig_routines = routine_scheduler_service.run_due_scheduled_routines

        async def _failing_routines(*args: Any, **kwargs: Any) -> list[Any]:
            raise RuntimeError("routine boom")

        monkeypatch.setattr(
            routine_scheduler_service, "run_due_scheduled_routines", _failing_routines
        )
        stop_a = asyncio.Event()

        async def _stop_a(_ev: asyncio.Event = stop_a) -> None:
            await asyncio.sleep(0.25)
            _ev.set()

        await asyncio.gather(
            routine_scheduler_loop(app.state.db_session_factory, cfg, stop_a),
            _stop_a(),
        )
        txs = (await client.get("/api/v1/finance/transactions", headers=headers)).json()
        assert txs["total"] == 1

        # Part B: recurring scheduler raises -> routines still execute.
        routine_calls = 0

        async def _counting_routines(*args: Any, **kwargs: Any) -> list[Any]:
            nonlocal routine_calls
            routine_calls += 1
            return []

        async def _failing_recurring(*args: Any, **kwargs: Any) -> Any:
            raise RuntimeError("recurring boom")

        monkeypatch.setattr(
            routine_scheduler_service, "run_due_scheduled_routines", _counting_routines
        )
        monkeypatch.setattr(
            routine_scheduler_service, "run_due_recurring_transactions", _failing_recurring
        )
        stop_b = asyncio.Event()

        async def _stop_b(_ev: asyncio.Event = stop_b) -> None:
            await asyncio.sleep(0.25)
            _ev.set()

        await asyncio.gather(
            routine_scheduler_loop(app.state.db_session_factory, cfg, stop_b),
            _stop_b(),
        )
        assert routine_calls >= 1
        monkeypatch.setattr(
            routine_scheduler_service, "run_due_scheduled_routines", orig_routines
        )


@pytest.mark.asyncio
async def test_export_csv_bom_formula_protection_quoting_and_transfers(
    migrated_template_db: Path, tmp_path: Path
) -> None:
    async for client, app, _ in _make_app_client(migrated_template_db, tmp_path):
        headers, user_id = await _setup_owner(client)
        await _set_user_timezone(app, user_id, "UTC")

        w2 = await client.post(
            "/api/v1/finance/wallets",
            headers=headers,
            json={"name": "BCA", "wallet_type": "bank", "currency": "IDR"},
        )
        w2_id = w2.json()["id"]
        wallets = (await client.get("/api/v1/finance/wallets", headers=headers)).json()["items"]
        default_id = next(w["id"] for w in wallets if w["is_default"])

        # Transactions covering formula prefixes, quotes, commas, and line breaks.
        payloads = [
            {
                "tx_type": "expense",
                "amount": 12000.5,
                "description": '=SUM(A1:A2), "quoted"\nline2',
                "notes": "+cmd|' /C calc'!A0",
                "category": "food",
                "occurred_at": "2026-12-10T09:15:00Z",
            },
            {
                "tx_type": "income",
                "amount": 50000,
                "description": "@mention",
                "notes": "-negative",
                "category": "salary",
                "occurred_at": "2026-12-11T10:00:00Z",
            },
            {
                "tx_type": "expense",
                "amount": 7500,
                "description": "Tab note",
                "notes": "\ttab_start",
                "category": "other",
                "occurred_at": "2026-12-12T11:00:00Z",
            },
            {
                "tx_type": "expense",
                "amount": 8500,
                "description": "CR note",
                "notes": "\rcr_start",
                "category": "other",
                "occurred_at": "2026-12-12T12:00:00Z",
            },
        ]
        for body in payloads:
            r = await client.post("/api/v1/finance/transactions", headers=headers, json=body)
            assert r.status_code == 201, r.text

        # Transfer
        tr = await client.post(
            "/api/v1/finance/transfers",
            headers=headers,
            json={
                "from_wallet_id": default_id,
                "to_wallet_id": w2_id,
                "amount": 100000,
                "occurred_at": "2026-12-13T12:00:00Z",
                "notes": "=transfer_formula",
            },
        )
        assert tr.status_code == 201

        # Invalid export date range / year out of bounds -> 400 INVALID_PERIOD.
        bad_year = await client.get(
            "/api/v1/finance/export.csv?start_date=0001-01-01", headers=headers
        )
        assert bad_year.status_code == 400
        assert bad_year.json()["error"]["code"] == "INVALID_PERIOD"

        bad_order = await client.get(
            "/api/v1/finance/export.csv?start_date=2026-12-20&end_date=2026-12-10",
            headers=headers,
        )
        assert bad_order.status_code == 400
        assert bad_order.json()["error"]["code"] == "INVALID_PERIOD"

        # Full export with BOM and transfers.
        exp = await client.get(
            "/api/v1/finance/export.csv?start_date=2026-12-01&end_date=2026-12-31",
            headers=headers,
        )
        assert exp.status_code == 200
        assert exp.headers["content-type"].startswith("text/csv; charset=utf-8")
        assert (
            exp.headers["content-disposition"]
            == 'attachment; filename="finance-2026-12-01-2026-12-31.csv"'
        )
        assert exp.content.startswith(b"\xef\xbb\xbf")

        text = exp.content.decode("utf-8-sig")
        rows = list(csv.reader(io.StringIO(text)))
        assert rows[0] == [
            "date",
            "time",
            "type",
            "amount",
            "currency",
            "category",
            "wallet",
            "to_wallet",
            "description",
            "notes",
        ]
        assert len(rows) == 6  # header + 4 txs + 1 transfer

        # Newest first: transfer, cr note, tab note, @/-, =/+
        assert rows[1][2] == "transfer"
        assert rows[1][3] == "100000.00"
        assert rows[1][6] == "Main Wallet"
        assert rows[1][7] == "BCA"
        assert rows[1][9] == "'=transfer_formula"

        assert rows[2][9] == "'\rcr_start"
        assert rows[3][9] == "'\ttab_start"

        assert rows[4][8] == "'@mention"
        assert rows[4][9] == "'-negative"

        assert rows[5][3] == "12000.50"
        assert rows[5][8] == '\'=SUM(A1:A2), "quoted"\nline2'
        assert rows[5][9] == "'+cmd|' /C calc'!A0"

        # Transfers omitted when tx_type, category, or include_transfers=false is set.
        no_tr = await client.get(
            "/api/v1/finance/export.csv?include_transfers=false", headers=headers
        )
        assert len(list(csv.reader(io.StringIO(no_tr.content.decode("utf-8-sig"))))) == 5

        by_type = await client.get(
            "/api/v1/finance/export.csv?tx_type=expense", headers=headers
        )
        by_type_rows = list(csv.reader(io.StringIO(by_type.content.decode("utf-8-sig"))))
        assert len(by_type_rows) == 4
        assert all(r[2] == "expense" for r in by_type_rows[1:])

        by_cat = await client.get(
            "/api/v1/finance/export.csv?category=food", headers=headers
        )
        by_cat_rows = list(csv.reader(io.StringIO(by_cat.content.decode("utf-8-sig"))))
        assert len(by_cat_rows) == 2
        assert by_cat_rows[1][5] == "food"


@pytest.mark.asyncio
async def test_export_csv_local_date_boundaries_and_over_500_rows(
    migrated_template_db: Path, tmp_path: Path
) -> None:
    async for client, app, _ in _make_app_client(migrated_template_db, tmp_path):
        headers, user_id = await _setup_owner(client)
        await _set_user_timezone(app, user_id, "Asia/Jakarta")

        # 2026-12-23 16:30 UTC == 2026-12-23 23:30 WIB (outside Dec 24)
        # 2026-12-23 17:30 UTC == 2026-12-24 00:30 WIB (inside Dec 24)
        await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 1000,
                "description": "Before Midnight WIB",
                "occurred_at": "2026-12-23T16:30:00Z",
            },
        )
        await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 2000,
                "description": "After Midnight WIB",
                "occurred_at": "2026-12-23T17:30:00Z",
            },
        )

        day_exp = await client.get(
            "/api/v1/finance/export.csv?start_date=2026-12-24&end_date=2026-12-24",
            headers=headers,
        )
        assert day_exp.status_code == 200
        day_rows = list(csv.reader(io.StringIO(day_exp.content.decode("utf-8-sig"))))
        assert len(day_rows) == 2
        assert day_rows[1][0] == "2026-12-24"
        assert day_rows[1][1] == "00:30:00"
        assert day_rows[1][8] == "After Midnight WIB"

        # Insert 520 more rows directly and verify > 500 rows are exported without truncation.
        async with app.state.db_session_factory() as db:
            wallet = (
                await db.execute(
                    select(FinanceWallet).where(FinanceWallet.user_id == user_id)
                )
            ).scalar_one()
            db.add_all(
                [
                    FinanceTransaction(
                        user_id=user_id,
                        wallet_id=wallet.id,
                        tx_type="expense",
                        amount=Decimal("100.00"),
                        currency="IDR",
                        category="food",
                        description=f"Bulk row {i}",
                        occurred_at=datetime(2026, 11, 1, 12, 0, tzinfo=UTC),
                    )
                    for i in range(520)
                ]
            )
            await db.commit()

        all_exp = await client.get("/api/v1/finance/export.csv", headers=headers)
        assert all_exp.status_code == 200
        assert (
            all_exp.headers["content-disposition"]
            == 'attachment; filename="finance-all-all.csv"'
        )
        all_rows = list(csv.reader(io.StringIO(all_exp.content.decode("utf-8-sig"))))
        assert len(all_rows) == 523  # header + 2 + 520


@pytest.mark.asyncio
async def test_assistant_list_and_create_recurring_with_approval_and_undo(
    migrated_template_db: Path, tmp_path: Path
) -> None:
    tool_names = {t["name"] for t in ASSISTANT_TOOLS}
    assert "list_recurring_transactions" in tool_names
    assert "create_recurring_transaction" in tool_names

    async for client, app, _ in _make_app_client(migrated_template_db, tmp_path):
        headers, user_id = await _setup_owner(client)
        w = await client.post(
            "/api/v1/finance/wallets",
            headers=headers,
            json={"name": "GoPay", "wallet_type": "ewallet", "currency": "IDR"},
        )
        wallet_id = w.json()["id"]

        async with app.state.db_session_factory() as db:
            create_res = await dispatch_tool_call(
                db,
                user_id,
                tool_name="create_recurring_transaction",
                arguments={
                    "tx_type": "expense",
                    "amount": 150000,
                    "description": "Cloud Storage",
                    "frequency": "monthly",
                    "start_date": "2027-01-01",
                    "wallet": "gopay",
                    "category": "bills",
                },
            )
        assert create_res.state == "completed"
        assert create_res.proposal is not None
        assert create_res.proposal.risk_level == "medium"
        assert create_res.proposal.status == "pending"
        proposal_id = create_res.proposal.id

        # Approve proposal -> creates recurring rule.
        approve = await client.post(
            f"/api/v1/actions/{proposal_id}/approve", headers=headers
        )
        assert approve.status_code == 200, approve.text
        approved_data = approve.json()
        assert approved_data["status"] == "executed"
        assert approved_data["can_undo"] is True
        rec_id = approved_data["result"]["recurring_id"]
        assert approved_data["result"]["recurring"]["wallet_id"] == wallet_id

        # Read tool lists the created rule.
        async with app.state.db_session_factory() as db:
            list_res = await dispatch_tool_call(
                db,
                user_id,
                tool_name="list_recurring_transactions",
                arguments={},
            )
        assert list_res.state == "completed"
        assert list_res.output["total"] == 1
        assert list_res.output["items"][0]["id"] == rec_id

        # Undo proposal deletes the recurring rule.
        undo = await client.post(
            f"/api/v1/actions/{proposal_id}/undo", headers=headers
        )
        assert undo.status_code == 200, undo.text

        after = (await client.get("/api/v1/finance/recurring", headers=headers)).json()
        assert after["total"] == 0


@pytest.mark.asyncio
async def test_recurring_and_export_user_isolation(
    migrated_template_db: Path, tmp_path: Path
) -> None:
    async for client, app, _ in _make_app_client(migrated_template_db, tmp_path):
        h_a, u_a = await _setup_owner(client)
        h_b, u_b = await _register_user(client, "b@example.com", "userb")
        await _set_user_timezone(app, u_a, "UTC")
        await _set_user_timezone(app, u_b, "UTC")

        w_a = (
            await client.post(
                "/api/v1/finance/wallets",
                headers=h_a,
                json={"name": "Secret Vault", "wallet_type": "bank", "currency": "IDR"},
            )
        ).json()["id"]

        r_a = (
            await client.post(
                "/api/v1/finance/recurring",
                headers=h_a,
                json={
                    "tx_type": "expense",
                    "amount": 999000,
                    "description": "User A Secret Rule",
                    "frequency": "monthly",
                    "start_date": "2026-01-01",
                    "wallet_id": w_a,
                },
            )
        ).json()["id"]

        # User B cannot see, edit, delete, or run User A's recurring rule.
        assert (await client.get("/api/v1/finance/recurring", headers=h_b)).json()[
            "total"
        ] == 0
        patch_b = await client.patch(
            f"/api/v1/finance/recurring/{r_a}", headers=h_b, json={"amount": 1}
        )
        assert patch_b.status_code == 404
        assert patch_b.json()["error"]["code"] == "RECURRING_NOT_FOUND"

        del_b = await client.delete(f"/api/v1/finance/recurring/{r_a}", headers=h_b)
        assert del_b.status_code == 404

        run_b = await client.post("/api/v1/finance/recurring/run-due", headers=h_b)
        assert run_b.status_code == 200
        assert run_b.json()["created"] == 0

        # User A's rule was not touched by User B's run-due.
        async with app.state.db_session_factory() as db:
            a_rule = (
                await db.execute(
                    select(FinanceRecurringTransaction).where(
                        FinanceRecurringTransaction.id == r_a
                    )
                )
            ).scalar_one()
        assert a_rule.last_run_date is None

        # User B cannot export User A's transactions or use User A's wallet_id.
        await client.post(
            "/api/v1/finance/transactions",
            headers=h_a,
            json={
                "tx_type": "expense",
                "amount": 50000,
                "description": "User A Private Tx",
                "wallet_id": w_a,
            },
        )
        exp_b = await client.get("/api/v1/finance/export.csv", headers=h_b)
        assert exp_b.status_code == 200
        assert "User A Private Tx" not in exp_b.content.decode("utf-8-sig")

        exp_b_wallet = await client.get(
            f"/api/v1/finance/export.csv?wallet_id={w_a}", headers=h_b
        )
        assert exp_b_wallet.status_code == 404
        assert exp_b_wallet.json()["error"]["code"] == "WALLET_NOT_FOUND"


async def _create_daily_rule(client: AsyncClient, headers: dict[str, str], start: str) -> Any:
    return await client.post(
        "/api/v1/finance/recurring",
        headers=headers,
        json={
            "tx_type": "expense",
            "amount": 5,
            "description": "Daily",
            "frequency": "daily",
            "start_date": start,
        },
    )


@pytest.mark.asyncio
async def test_run_due_moves_past_a_date_that_already_has_a_transaction(
    migrated_template_db: Path, tmp_path: Path
) -> None:
    async for client, app, _ in _make_app_client(migrated_template_db, tmp_path):
        headers, user_id = await _setup_owner(client)
        rule = (await _create_daily_rule(client, headers, "2026-12-01")).json()
        async with app.state.db_session_factory() as db:
            db.add(
                FinanceTransaction(
                    user_id=user_id,
                    wallet_id=rule["wallet_id"],
                    recurring_id=rule["id"],
                    recurring_occurrence_date=date(2026, 12, 1),
                    tx_type="expense",
                    amount=Decimal("5.00"),
                    currency="IDR",
                    category="other",
                    description="Already there",
                    occurred_at=datetime(2026, 12, 1, tzinfo=UTC),
                )
            )
            await db.commit()
            out = await asyncio.wait_for(
                run_due_recurring_transactions(
                    db, user_id=user_id, now_utc=datetime(2026, 12, 3, 12, 0, tzinfo=UTC)
                ),
                timeout=20,
            )
        assert out.created == 2


@pytest.mark.asyncio
async def test_editing_a_paused_rule_updates_its_next_due_date(
    migrated_template_db: Path, tmp_path: Path
) -> None:
    async for client, _, _ in _make_app_client(migrated_template_db, tmp_path):
        headers, _ = await _setup_owner(client)
        rule = (await _create_daily_rule(client, headers, "2026-12-01")).json()
        res = await client.patch(
            f"/api/v1/finance/recurring/{rule['id']}",
            headers=headers,
            json={"is_active": False, "start_date": "2027-03-01"},
        )
        assert res.status_code == 200, res.text
        assert res.json()["next_due_date"] == "2027-03-01"
        assert res.json()["is_active"] is False


@pytest.mark.asyncio
async def test_rule_with_too_many_past_dates_is_rejected(
    migrated_template_db: Path, tmp_path: Path
) -> None:
    async for client, _, _ in _make_app_client(migrated_template_db, tmp_path):
        headers, _ = await _setup_owner(client)
        res = await _create_daily_rule(client, headers, "1926-12-01")
        assert res.status_code == 400
        assert res.json()["error"]["code"] == "TOO_MANY_PAST_DATES"

        rule = (await _create_daily_rule(client, headers, "2199-01-01")).json()
        url = f"/api/v1/finance/recurring/{rule['id']}"
        res = await client.patch(url, headers=headers, json={"start_date": "1926-12-01"})
        assert res.status_code == 400
        assert res.json()["error"]["code"] == "TOO_MANY_PAST_DATES"
        rules = (await client.get("/api/v1/finance/recurring", headers=headers)).json()
        assert rules["items"][0]["start_date"] == "2199-01-01"


@pytest.mark.asyncio
async def test_undoing_a_deleted_transaction_restores_its_rule(
    migrated_template_db: Path, tmp_path: Path
) -> None:
    async for client, app, _ in _make_app_client(migrated_template_db, tmp_path):
        headers, user_id = await _setup_owner(client)
        rule = (await _create_daily_rule(client, headers, "2026-12-01")).json()
        async with app.state.db_session_factory() as db:
            out = await run_due_recurring_transactions(
                db, user_id=user_id, now_utc=datetime(2026, 12, 1, 12, 0, tzinfo=UTC)
            )
            tx_id = out.transactions[0].id
            res = await dispatch_tool_call(
                db, user_id, tool_name="delete_transaction", arguments={"transaction_id": tx_id}
            )
        assert res.proposal is not None
        url = f"/api/v1/actions/{res.proposal.id}"
        assert (await client.post(f"{url}/approve", headers=headers)).status_code == 200
        undo = await client.post(f"{url}/undo", headers=headers)
        assert undo.status_code == 200, undo.text
        async with app.state.db_session_factory() as db:
            tx = (
                await db.execute(select(FinanceTransaction).where(FinanceTransaction.id == tx_id))
            ).scalar_one()
        assert tx.recurring_id == rule["id"]
        assert tx.recurring_occurrence_date == date(2026, 12, 1)
