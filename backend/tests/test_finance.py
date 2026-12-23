import os
import subprocess
import sys
from collections.abc import AsyncGenerator
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

import pytest
from cryptography.fernet import Fernet
from httpx import ASGITransport, AsyncClient

from app.core.config import Settings
from app.main import create_app
from app.services.tools import ASSISTANT_TOOLS, dispatch_tool_call

BACKEND_DIR = Path(__file__).resolve().parents[1]
ALEMBIC_INI = BACKEND_DIR / "alembic.ini"


def _run_alembic_upgrade(db_path: Path) -> None:
    env = os.environ.copy()
    env["DATABASE_URL"] = f"sqlite+aiosqlite:///{db_path.as_posix()}"
    res = subprocess.run(
        [sys.executable, "-m", "alembic", "-c", str(ALEMBIC_INI), "upgrade", "head"],
        cwd=str(BACKEND_DIR),
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )
    assert res.returncode == 0, f"alembic upgrade failed:\n{res.stdout}\n{res.stderr}"


async def _make_app_client(
    db_path: Path,
) -> AsyncGenerator[tuple[AsyncClient, Any, Settings], None]:
    _run_alembic_upgrade(db_path)
    cfg = Settings(
        jarvis_env="test",
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="finance-test-jwt-secret-minimum-32-chars!",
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


@pytest.mark.asyncio
async def test_finance_transaction_crud_and_auto_categorization(tmp_path: Path) -> None:
    db_path = tmp_path / "fin_tx.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        # Create expense with auto-categorization from description
        c1 = await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 45000,
                "currency": "IDR",
                "description": "Kopi susu dan makan siang",
            },
        )
        assert c1.status_code == 201, c1.text
        tx1 = c1.json()
        assert tx1["category"] == "food"
        assert tx1["amount"] == 45000.0
        assert tx1["currency"] == "IDR"

        # Create income with explicit category
        c2 = await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={
                "tx_type": "income",
                "amount": 5000000,
                "currency": "IDR",
                "category": "salary",
                "description": "Monthly salary",
            },
        )
        assert c2.status_code == 201, c2.text

        # Filter by tx_type
        listed = await client.get(
            "/api/v1/finance/transactions",
            params={"tx_type": "expense"},
            headers=headers,
        )
        assert listed.status_code == 200
        assert listed.json()["total"] == 1
        assert listed.json()["items"][0]["id"] == tx1["id"]

        # Update amount & category
        upd = await client.patch(
            f"/api/v1/finance/transactions/{tx1['id']}",
            headers=headers,
            json={"amount": 55000, "category": "dining"},
        )
        assert upd.status_code == 200, upd.text
        assert upd.json()["amount"] == 55000.0
        assert upd.json()["category"] == "dining"

        # Delete transaction
        dl = await client.delete(
            f"/api/v1/finance/transactions/{tx1['id']}",
            headers=headers,
        )
        assert dl.status_code == 204
        after = await client.get(
            "/api/v1/finance/transactions",
            params={"tx_type": "expense"},
            headers=headers,
        )
        assert after.json()["total"] == 0


@pytest.mark.asyncio
async def test_finance_transaction_rejects_invalid_amount_and_blank_description(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "fin_val.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        bad_zero = await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={"tx_type": "expense", "amount": 0, "description": "Coffee"},
        )
        assert bad_zero.status_code == 422

        bad_neg = await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={"tx_type": "expense", "amount": -100, "description": "Coffee"},
        )
        assert bad_neg.status_code == 422

        bad_desc = await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={"tx_type": "expense", "amount": 10000, "description": "   "},
        )
        assert bad_desc.status_code == 422

        bad_bool = await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={"tx_type": "expense", "amount": True, "description": "Bool amount"},
        )
        assert bad_bool.status_code == 422


@pytest.mark.asyncio
async def test_finance_budgets_upsert_summary_and_over_budget_detection(tmp_path: Path) -> None:
    db_path = tmp_path / "fin_budget.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        # Upsert food budget and overall budget
        b1 = await client.put(
            "/api/v1/finance/budgets",
            headers=headers,
            json={"category": "Food", "monthly_limit": 100000, "currency": "IDR"},
        )
        assert b1.status_code == 200, b1.text
        assert b1.json()["category"] == "food"

        # Upsert same category updates existing row instead of duplicating
        b1_upd = await client.put(
            "/api/v1/finance/budgets",
            headers=headers,
            json={"category": "food", "monthly_limit": 120000, "currency": "IDR"},
        )
        assert b1_upd.status_code == 200
        assert b1_upd.json()["id"] == b1.json()["id"]
        assert b1_upd.json()["monthly_limit"] == 120000.0

        b_all = await client.put(
            "/api/v1/finance/budgets",
            headers=headers,
            json={"category": "overall", "monthly_limit": 500000, "currency": "IDR"},
        )
        assert b_all.status_code == 200

        # Add transactions this month: 150k food (over 120k food budget), 50k transport, 1M income
        for payload in (
            {"tx_type": "expense", "amount": 150000, "category": "food", "description": "Dinner"},
            {
                "tx_type": "expense",
                "amount": 50000,
                "category": "transport",
                "description": "Grab",
            },
            {"tx_type": "income", "amount": 1000000, "category": "salary", "description": "Bonus"},
        ):
            r = await client.post("/api/v1/finance/transactions", headers=headers, json=payload)
            assert r.status_code == 201

        summ = await client.get("/api/v1/finance/summary", headers=headers)
        assert summ.status_code == 200, summ.text
        data = summ.json()
        assert data["total_income"] == 1000000.0
        assert data["total_expense"] == 200000.0
        assert data["net_cashflow"] == 800000.0
        assert data["by_category"][0]["category"] == "food"
        assert data["by_category"][0]["total"] == 150000.0

        budgets_by_cat = {b["category"]: b for b in data["budgets"]}
        assert budgets_by_cat["food"]["spent"] == 150000.0
        assert budgets_by_cat["food"]["is_over_budget"] is True
        assert budgets_by_cat["food"]["percent_used"] == 125.0
        assert budgets_by_cat["overall"]["spent"] == 200000.0
        assert budgets_by_cat["overall"]["is_over_budget"] is False
        assert budgets_by_cat["overall"]["percent_used"] == 40.0


@pytest.mark.asyncio
async def test_finance_savings_goals_crud_and_progress(tmp_path: Path) -> None:
    db_path = tmp_path / "fin_goals.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        g_res = await client.post(
            "/api/v1/finance/goals",
            headers=headers,
            json={
                "name": "Emergency Fund",
                "target_amount": 10000000,
                "current_amount": 2500000,
                "currency": "IDR",
            },
        )
        assert g_res.status_code == 201, g_res.text
        goal = g_res.json()
        assert goal["progress_percent"] == 25.0
        assert goal["status"] == "active"

        # Update current_amount to reach target -> auto-completes or shows 100%
        upd = await client.patch(
            f"/api/v1/finance/goals/{goal['id']}",
            headers=headers,
            json={"current_amount": 10000000},
        )
        assert upd.status_code == 200, upd.text
        assert upd.json()["progress_percent"] == 100.0
        assert upd.json()["status"] == "completed"

        listed = await client.get("/api/v1/finance/goals", headers=headers)
        assert listed.status_code == 200
        assert listed.json()["total"] == 1

        dl = await client.delete(f"/api/v1/finance/goals/{goal['id']}", headers=headers)
        assert dl.status_code == 204


@pytest.mark.asyncio
async def test_finance_autonomy_record_transaction_auto_executes_and_undoes(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "fin_auto.db"
    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)

        async with app.state.db_session_factory() as db:
            res = await dispatch_tool_call(
                db,
                uid,
                tool_name="record_transaction",
                arguments={
                    "tx_type": "expense",
                    "amount": 32000,
                    "description": "Beli kopi sore",
                },
                settings=cfg,
            )
            assert res.state == "completed"
            assert res.proposal is not None
            assert res.proposal.status == "executed"
            assert res.proposal.can_undo is True
            proposal_id = res.proposal.id

        txs = await client.get("/api/v1/finance/transactions", headers=headers)
        assert txs.json()["total"] == 1
        assert txs.json()["items"][0]["category"] == "food"

        undo = await client.post(f"/api/v1/actions/{proposal_id}/undo", headers=headers)
        assert undo.status_code == 200, undo.text
        assert undo.json()["status"] == "undone"

        txs_after = await client.get("/api/v1/finance/transactions", headers=headers)
        assert txs_after.json()["total"] == 0


@pytest.mark.asyncio
async def test_finance_autonomy_budget_goal_and_delete_require_approval(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "fin_approve.db"
    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)

        tx_res = await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={"tx_type": "expense", "amount": 80000, "category": "food", "description": "Test"},
        )
        tx_id = tx_res.json()["id"]

        async with app.state.db_session_factory() as db:
            b_prop = await dispatch_tool_call(
                db,
                uid,
                tool_name="set_budget",
                arguments={"category": "food", "monthly_limit": 250000, "currency": "IDR"},
                settings=cfg,
            )
            assert b_prop.state == "completed"
            assert b_prop.proposal is not None
            assert b_prop.proposal.status == "pending"
            b_prop_id = b_prop.proposal.id

            d_prop = await dispatch_tool_call(
                db,
                uid,
                tool_name="delete_transaction",
                arguments={"transaction_id": tx_id},
                settings=cfg,
            )
            assert d_prop.state == "completed"
            assert d_prop.proposal is not None
            assert d_prop.proposal.status == "pending"
            d_prop_id = d_prop.proposal.id

        # Budget not created yet; tx still exists before approval
        assert (await client.get("/api/v1/finance/budgets", headers=headers)).json()["total"] == 0
        assert (
            await client.get("/api/v1/finance/transactions", headers=headers)
        ).json()["total"] == 1

        # Approve both
        a1 = await client.post(f"/api/v1/actions/{b_prop_id}/approve", headers=headers)
        assert a1.status_code == 200, a1.text
        assert a1.json()["status"] == "executed"
        assert (await client.get("/api/v1/finance/budgets", headers=headers)).json()["total"] == 1

        a2 = await client.post(f"/api/v1/actions/{d_prop_id}/approve", headers=headers)
        assert a2.status_code == 200, a2.text
        assert (
            await client.get("/api/v1/finance/transactions", headers=headers)
        ).json()["total"] == 0

        # Undo delete restores transaction cleanly
        u2 = await client.post(f"/api/v1/actions/{d_prop_id}/undo", headers=headers)
        assert u2.status_code == 200, u2.text
        assert (
            await client.get("/api/v1/finance/transactions", headers=headers)
        ).json()["total"] == 1


@pytest.mark.asyncio
async def test_finance_read_tools_work_level_0_via_dispatcher(tmp_path: Path) -> None:
    db_path = tmp_path / "fin_tools.db"
    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 60000,
                "category": "transport",
                "description": "Grab to office",
            },
        )

        async with app.state.db_session_factory() as db:
            r_list = await dispatch_tool_call(
                db,
                uid,
                tool_name="list_transactions",
                arguments={"category": "transport"},
                settings=cfg,
            )
            assert r_list.state == "completed" and r_list.proposal is None
            assert r_list.output["total"] == 1

            r_sum = await dispatch_tool_call(
                db,
                uid,
                tool_name="get_finance_summary",
                arguments={},
                settings=cfg,
            )
            assert r_sum.state == "completed" and r_sum.proposal is None
            assert r_sum.output["total_expense"] == 60000.0


@pytest.mark.asyncio
async def test_finance_briefing_emits_budget_exceeded_insight(tmp_path: Path) -> None:
    db_path = tmp_path / "fin_briefing.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)
        await client.put(
            "/api/v1/finance/budgets",
            headers=headers,
            json={"category": "food", "monthly_limit": 50000, "currency": "IDR"},
        )
        await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 75000,
                "category": "food",
                "description": "Steak lunch",
            },
        )

        b_res = await client.get("/api/v1/briefings/today", headers=headers)
        assert b_res.status_code == 200, b_res.text
        insights = b_res.json()["insights"]
        assert any(i["code"] == "budget_exceeded" and i["severity"] == "high" for i in insights)


@pytest.mark.asyncio
async def test_finance_summary_supports_days_and_month_filters(tmp_path: Path) -> None:
    db_path = tmp_path / "fin_period.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)
        now = datetime.now(UTC)
        old_dt = (now - timedelta(days=45)).isoformat()
        recent_dt = now.isoformat()

        await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 90000,
                "category": "food",
                "description": "Old dinner",
                "occurred_at": old_dt,
            },
        )
        await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 25000,
                "category": "food",
                "description": "Today coffee",
                "occurred_at": recent_dt,
            },
        )

        res_7d = await client.get("/api/v1/finance/summary", params={"days": 7}, headers=headers)
        assert res_7d.status_code == 200
        assert res_7d.json()["total_expense"] == 25000.0

        res_60d = await client.get("/api/v1/finance/summary", params={"days": 60}, headers=headers)
        assert res_60d.status_code == 200
        assert res_60d.json()["total_expense"] == 115000.0


@pytest.mark.asyncio
async def test_finance_enforces_strict_multi_user_isolation(tmp_path: Path) -> None:
    db_path = tmp_path / "fin_iso.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers_a, _uid_a = await _setup_owner(client)
        tx = await client.post(
            "/api/v1/finance/transactions",
            headers=headers_a,
            json={"tx_type": "expense", "amount": 40000, "category": "food", "description": "A"},
        )
        tx_id = tx.json()["id"]
        b = await client.put(
            "/api/v1/finance/budgets",
            headers=headers_a,
            json={"category": "food", "monthly_limit": 200000},
        )
        b_id = b.json()["id"]
        g = await client.post(
            "/api/v1/finance/goals",
            headers=headers_a,
            json={"name": "Laptop", "target_amount": 15000000},
        )
        g_id = g.json()["id"]

        reg_b = await client.post(
            "/api/v1/auth/register",
            json={
                "email": "userb@example.com",
                "username": "userb",
                "password": "StrongPassword123!",
            },
        )
        headers_b = {"Authorization": f"Bearer {reg_b.json()['access_token']}"}

        assert (
            await client.get("/api/v1/finance/transactions", headers=headers_b)
        ).json()["total"] == 0
        assert (
            await client.patch(
                f"/api/v1/finance/transactions/{tx_id}",
                headers=headers_b,
                json={"amount": 1},
            )
        ).status_code == 404
        assert (
            await client.delete(f"/api/v1/finance/budgets/{b_id}", headers=headers_b)
        ).status_code == 404
        assert (
            await client.patch(
                f"/api/v1/finance/goals/{g_id}",
                headers=headers_b,
                json={"current_amount": 1},
            )
        ).status_code == 404


@pytest.mark.asyncio
async def test_holdout_finance_goal_add_amount_negative_floor_and_autonomy_undo(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "fin_holdout_goal.db"
    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        g_res = await client.post(
            "/api/v1/finance/goals",
            headers=headers,
            json={"name": "Trip", "target_amount": 5000000, "current_amount": 1000000},
        )
        assert g_res.status_code == 201
        goal_id = g_res.json()["id"]

        # Negative add_amount below 0 rejected cleanly with 400
        bad = await client.patch(
            f"/api/v1/finance/goals/{goal_id}",
            headers=headers,
            json={"add_amount": -2000000},
        )
        assert bad.status_code == 400
        assert bad.json()["error"]["code"] == "INVALID_AMOUNT"

        # Autonomy update_savings_goal requires approval and Undo restores previous amount
        async with app.state.db_session_factory() as db:
            prop = await dispatch_tool_call(
                db,
                uid,
                tool_name="update_savings_goal",
                arguments={"goal_id": goal_id, "add_amount": 500000},
                settings=cfg,
            )
            assert prop.state == "completed"
            assert prop.proposal is not None
            assert prop.proposal.status == "pending"
            prop_id = prop.proposal.id

        a = await client.post(f"/api/v1/actions/{prop_id}/approve", headers=headers)
        assert a.status_code == 200, a.text
        goals = (await client.get("/api/v1/finance/goals", headers=headers)).json()["items"]
        assert goals[0]["current_amount"] == 1500000.0

        u = await client.post(f"/api/v1/actions/{prop_id}/undo", headers=headers)
        assert u.status_code == 200, u.text
        goals_after = (await client.get("/api/v1/finance/goals", headers=headers)).json()["items"]
        assert goals_after[0]["current_amount"] == 1000000.0


@pytest.mark.asyncio
async def test_holdout_finance_set_budget_undo_restores_previous_and_briefing_warning(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "fin_holdout_warn.db"
    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        await client.put(
            "/api/v1/finance/budgets",
            headers=headers,
            json={"category": "food", "monthly_limit": 100000, "currency": "IDR"},
        )

        async with app.state.db_session_factory() as db:
            prop = await dispatch_tool_call(
                db,
                uid,
                tool_name="set_budget",
                arguments={"category": "food", "monthly_limit": 200000, "currency": "IDR"},
                settings=cfg,
            )
            assert prop.proposal is not None
            prop_id = prop.proposal.id

        a = await client.post(f"/api/v1/actions/{prop_id}/approve", headers=headers)
        assert a.status_code == 200
        assert (
            await client.get("/api/v1/finance/budgets", headers=headers)
        ).json()["items"][0]["monthly_limit"] == 200000.0

        u = await client.post(f"/api/v1/actions/{prop_id}/undo", headers=headers)
        assert u.status_code == 200
        assert (
            await client.get("/api/v1/finance/budgets", headers=headers)
        ).json()["items"][0]["monthly_limit"] == 100000.0

        # Spend 85% -> briefing emits medium budget_warning (not budget_exceeded)
        await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={"tx_type": "expense", "amount": 85000, "category": "food", "description": "Meal"},
        )
        b_res = await client.get("/api/v1/briefings/today", headers=headers)
        assert b_res.status_code == 200
        insights = b_res.json()["insights"]
        assert any(i["code"] == "budget_warning" and i["severity"] == "medium" for i in insights)
        assert not any(i["code"] == "budget_exceeded" for i in insights)


@pytest.mark.asyncio
async def test_holdout_finance_summary_month_validation_and_exact_filtering(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "fin_holdout_month.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        bad = await client.get(
            "/api/v1/finance/summary", params={"month": "2026-13"}, headers=headers
        )
        assert bad.status_code == 400
        assert bad.json()["error"]["code"] == "INVALID_MONTH"

        await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 50000,
                "category": "food",
                "description": "May lunch",
                "occurred_at": "2025-05-15T12:00:00Z",
            },
        )
        await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 70000,
                "category": "food",
                "description": "June lunch",
                "occurred_at": "2025-06-02T12:00:00Z",
            },
        )

        may = await client.get(
            "/api/v1/finance/summary", params={"month": "2025-05"}, headers=headers
        )
        assert may.status_code == 200
        assert may.json()["total_expense"] == 50000.0


@pytest.mark.asyncio
async def test_finance_transactions_month_filter_invalid_month_rejected(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "fin_tx_month_invalid.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        for bad_month in ("2026-13", "2026-00", "2026/05", "abc", ""):
            res = await client.get(
                "/api/v1/finance/transactions",
                params={"month": bad_month},
                headers=headers,
            )
            assert res.status_code == 400, f"expected 400 for {bad_month!r}, got {res.status_code}"
            assert res.json()["error"]["code"] == "INVALID_MONTH"


@pytest.mark.asyncio
async def test_finance_transactions_month_filter_combined_filters_total_and_order(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "fin_tx_month_combo.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        payloads = [
            {
                "tx_type": "expense",
                "amount": 30000,
                "category": "food",
                "description": "May lunch",
                "occurred_at": "2026-05-20T12:00:00Z",
            },
            {
                "tx_type": "expense",
                "amount": 40000,
                "category": "food",
                "description": "June breakfast",
                "occurred_at": "2026-06-05T08:00:00Z",
            },
            {
                "tx_type": "expense",
                "amount": 55000,
                "category": "food",
                "description": "June dinner",
                "occurred_at": "2026-06-18T19:00:00Z",
            },
            {
                "tx_type": "expense",
                "amount": 25000,
                "category": "transport",
                "description": "June grab",
                "occurred_at": "2026-06-20T09:00:00Z",
            },
            {
                "tx_type": "income",
                "amount": 5000000,
                "category": "salary",
                "description": "June salary",
                "occurred_at": "2026-06-25T10:00:00Z",
            },
            {
                "tx_type": "expense",
                "amount": 60000,
                "category": "food",
                "description": "July lunch",
                "occurred_at": "2026-07-02T12:00:00Z",
            },
        ]
        created: dict[str, str] = {}
        for payload in payloads:
            r = await client.post("/api/v1/finance/transactions", headers=headers, json=payload)
            assert r.status_code == 201, r.text
            created[str(payload["description"])] = r.json()["id"]

        june_all = await client.get(
            "/api/v1/finance/transactions",
            params={"month": "2026-06"},
            headers=headers,
        )
        assert june_all.status_code == 200, june_all.text
        june_data = june_all.json()
        assert june_data["total"] == 4
        assert [item["id"] for item in june_data["items"]] == [
            created["June salary"],
            created["June grab"],
            created["June dinner"],
            created["June breakfast"],
        ]

        june_food_limited = await client.get(
            "/api/v1/finance/transactions",
            params={
                "month": "2026-06",
                "tx_type": "expense",
                "category": "food",
                "limit": 1,
            },
            headers=headers,
        )
        assert june_food_limited.status_code == 200, june_food_limited.text
        limited_data = june_food_limited.json()
        assert limited_data["total"] == 2
        assert len(limited_data["items"]) == 1
        assert limited_data["items"][0]["id"] == created["June dinner"]

        june_window = await client.get(
            "/api/v1/finance/transactions",
            params={
                "month": "2026-06",
                "start_date": "2026-06-10T00:00:00Z",
                "end_date": "2026-06-21T00:00:00Z",
            },
            headers=headers,
        )
        assert june_window.status_code == 200, june_window.text
        window_data = june_window.json()
        assert window_data["total"] == 2
        assert [item["id"] for item in window_data["items"]] == [
            created["June grab"],
            created["June dinner"],
        ]


@pytest.mark.asyncio
async def test_finance_transactions_month_filter_respects_non_utc_timezone(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "fin_tx_month_tz.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        pref = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"timezone": "Asia/Jakarta"},
        )
        assert pref.status_code == 200, pref.text

        # 2026-05-31T18:30:00Z == 2026-06-01 01:30 WIB (belongs to 2026-06)
        r_june = await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 45000,
                "category": "food",
                "description": "Late night WIB June 1",
                "occurred_at": "2026-05-31T18:30:00Z",
            },
        )
        assert r_june.status_code == 201, r_june.text
        tx_june_id = r_june.json()["id"]

        # 2026-05-31T16:30:00Z == 2026-05-31 23:30 WIB (belongs to 2026-05)
        r_may = await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 35000,
                "category": "food",
                "description": "Late night WIB May 31",
                "occurred_at": "2026-05-31T16:30:00Z",
            },
        )
        assert r_may.status_code == 201, r_may.text
        tx_may_id = r_may.json()["id"]

        res_june = await client.get(
            "/api/v1/finance/transactions",
            params={"month": "2026-06"},
            headers=headers,
        )
        assert res_june.status_code == 200, res_june.text
        assert res_june.json()["total"] == 1
        assert [item["id"] for item in res_june.json()["items"]] == [tx_june_id]

        res_may = await client.get(
            "/api/v1/finance/transactions",
            params={"month": "2026-05"},
            headers=headers,
        )
        assert res_may.status_code == 200, res_may.text
        assert res_may.json()["total"] == 1
        assert [item["id"] for item in res_may.json()["items"]] == [tx_may_id]


@pytest.mark.asyncio
async def test_holdout_finance_transactions_december_rollover_and_trimmed_month(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "fin_tx_dec_rollover.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)
        pref = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"timezone": "Asia/Jakarta"},
        )
        assert pref.status_code == 200, pref.text

        # 2026-12-31T16:59:59Z == 2026-12-31 23:59:59 WIB (belongs to 2026-12)
        r_dec = await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 99000,
                "category": "food",
                "description": "New Year Eve WIB",
                "occurred_at": "2026-12-31T16:59:59Z",
            },
        )
        assert r_dec.status_code == 201, r_dec.text
        tx_dec_id = r_dec.json()["id"]

        # 2026-12-31T17:00:00Z == 2027-01-01 00:00:00 WIB (exact boundary -> 2027-01)
        r_jan = await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 120000,
                "category": "food",
                "description": "New Year Midnight WIB",
                "occurred_at": "2026-12-31T17:00:00Z",
            },
        )
        assert r_jan.status_code == 201, r_jan.text
        tx_jan_id = r_jan.json()["id"]

        res_dec = await client.get(
            "/api/v1/finance/transactions",
            params={"month": " 2026-12 "},
            headers=headers,
        )
        assert res_dec.status_code == 200, res_dec.text
        assert res_dec.json()["total"] == 1
        assert [item["id"] for item in res_dec.json()["items"]] == [tx_dec_id]

        res_jan = await client.get(
            "/api/v1/finance/transactions",
            params={"month": "2027-01"},
            headers=headers,
        )
        assert res_jan.status_code == 200, res_jan.text
        assert res_jan.json()["total"] == 1
        assert [item["id"] for item in res_jan.json()["items"]] == [tx_jan_id]


def test_assistant_list_transactions_tool_schema_includes_month() -> None:
    tool_schema = next(t for t in ASSISTANT_TOOLS if t["name"] == "list_transactions")
    props = tool_schema["parameters"]["properties"]
    assert "month" in props
    assert props["month"]["type"] == "string"
    assert "YYYY-MM" in props["month"]["description"]


@pytest.mark.asyncio
async def test_assistant_list_transactions_tool_month_filter_timezone_and_composition(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "fin_tool_month.db"
    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        pref = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"timezone": "Asia/Jakarta"},
        )
        assert pref.status_code == 200, pref.text

        payloads = [
            {
                "tx_type": "expense",
                "amount": 30000,
                "category": "food",
                "description": "Late night WIB May 31",
                "occurred_at": "2026-05-31T16:30:00Z",
            },
            {
                "tx_type": "expense",
                "amount": 45000,
                "category": "food",
                "description": "Late night WIB June 1",
                "occurred_at": "2026-05-31T18:30:00Z",
            },
            {
                "tx_type": "expense",
                "amount": 60000,
                "category": "food",
                "description": "June mid-month lunch",
                "occurred_at": "2026-06-15T10:00:00Z",
            },
            {
                "tx_type": "expense",
                "amount": 25000,
                "category": "transport",
                "description": "June ride",
                "occurred_at": "2026-06-20T09:00:00Z",
            },
            {
                "tx_type": "income",
                "amount": 5000000,
                "category": "salary",
                "description": "June salary",
                "occurred_at": "2026-06-25T10:00:00Z",
            },
        ]
        created: dict[str, str] = {}
        for payload in payloads:
            r = await client.post("/api/v1/finance/transactions", headers=headers, json=payload)
            assert r.status_code == 201, r.text
            created[str(payload["description"])] = r.json()["id"]

        async with app.state.db_session_factory() as db:
            res_june = await dispatch_tool_call(
                db,
                uid,
                tool_name="list_transactions",
                arguments={"month": "2026-06"},
                settings=cfg,
            )
            assert res_june.state == "completed"
            assert res_june.output["total"] == 4
            assert [item["id"] for item in res_june.output["items"]] == [
                created["June salary"],
                created["June ride"],
                created["June mid-month lunch"],
                created["Late night WIB June 1"],
            ]

            res_composed = await dispatch_tool_call(
                db,
                uid,
                tool_name="list_transactions",
                arguments={
                    "month": "2026-06",
                    "tx_type": "expense",
                    "category": "food",
                    "limit": 1,
                },
                settings=cfg,
            )
            assert res_composed.state == "completed"
            assert res_composed.output["total"] == 2
            assert len(res_composed.output["items"]) == 1
            assert res_composed.output["items"][0]["id"] == created["June mid-month lunch"]


@pytest.mark.asyncio
async def test_assistant_list_transactions_tool_invalid_month_returns_failed(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "fin_tool_month_invalid.db"
    async for client, app, cfg in _make_app_client(db_path):
        _headers, uid = await _setup_owner(client)

        async with app.state.db_session_factory() as db:
            for bad_month in ("2026-13", ""):
                res = await dispatch_tool_call(
                    db,
                    uid,
                    tool_name="list_transactions",
                    arguments={"month": bad_month},
                    settings=cfg,
                )
                assert res.state == "failed"
                assert "YYYY-MM" in res.summary
                assert "YYYY-MM" in str(res.output.get("error", ""))


@pytest.mark.asyncio
async def test_holdout_assistant_list_transactions_tool_trimmed_month_and_null_month(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "fin_tool_month_holdout.db"
    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        pref = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"timezone": "Asia/Jakarta"},
        )
        assert pref.status_code == 200, pref.text

        # 2026-12-31T16:59:59Z == 2026-12-31 23:59:59 WIB (Dec)
        r_dec = await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 80000,
                "category": "food",
                "description": "Dec Eve WIB",
                "occurred_at": "2026-12-31T16:59:59Z",
            },
        )
        # 2026-12-31T17:00:00Z == 2027-01-01 00:00:00 WIB (Jan)
        r_jan = await client.post(
            "/api/v1/finance/transactions",
            headers=headers,
            json={
                "tx_type": "expense",
                "amount": 90000,
                "category": "food",
                "description": "Jan Start WIB",
                "occurred_at": "2026-12-31T17:00:00Z",
            },
        )
        assert r_dec.status_code == 201 and r_jan.status_code == 201

        async with app.state.db_session_factory() as db:
            res_dec = await dispatch_tool_call(
                db,
                uid,
                tool_name="list_transactions",
                arguments={"month": " 2026-12 "},
                settings=cfg,
            )
            assert res_dec.state == "completed"
            assert res_dec.output["total"] == 1
            assert [item["id"] for item in res_dec.output["items"]] == [r_dec.json()["id"]]

            res_all = await dispatch_tool_call(
                db,
                uid,
                tool_name="list_transactions",
                arguments={"month": None},
                settings=cfg,
            )
            assert res_all.state == "completed"
            assert res_all.output["total"] == 2
