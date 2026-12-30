import sqlite3
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Any

import pytest
from httpx import AsyncClient

from app.services.autonomy import approve_action_proposal, undo_action_proposal
from app.services.tools import dispatch_tool_call
from tests.test_finance_wallets import _make_app_client, _run_alembic, _setup_owner

BASE = "/api/v1/finance"
_open = asynccontextmanager(_make_app_client)


async def _wallet(client: AsyncClient, headers: dict[str, str], name: str, **more: Any) -> str:
    res = await client.post(f"{BASE}/wallets", headers=headers, json={"name": name, **more})
    assert res.status_code == 201, res.text
    return str(res.json()["id"])


async def _spend(
    client: AsyncClient, headers: dict[str, str], wallet: str | None, amount: float, category: str
) -> None:
    body = {
        "tx_type": "expense",
        "amount": amount,
        "description": "Something",
        "category": category,
        "wallet_id": wallet,
    }
    res = await client.post(f"{BASE}/transactions", headers=headers, json=body)
    assert res.status_code == 201, res.text


async def _budget(
    client: AsyncClient, headers: dict[str, str], limit: float, category: str, **more: Any
) -> dict[str, Any]:
    body = {"category": category, "monthly_limit": limit, **more}
    res = await client.put(f"{BASE}/budgets", headers=headers, json=body)
    assert res.status_code == 200, res.text
    return dict(res.json())


async def _spent(client: AsyncClient, headers: dict[str, str]) -> dict[tuple[Any, str], float]:
    summary = (await client.get(f"{BASE}/summary", headers=headers)).json()
    return {(b["wallet_name"], b["category"]): b["spent"] for b in summary["budgets"]}


@pytest.mark.anyio
async def test_a_budget_of_a_wallet_counts_only_that_wallet(tmp_path: Path) -> None:
    async with _open(tmp_path / "budgets.db") as (client, _app, _cfg):
        headers, _uid = await _setup_owner(client)
        gopay = await _wallet(client, headers, "GoPay")
        bank = await _wallet(client, headers, "Bank", initial_balance=1000)
        for wallet, amount, category in [
            (gopay, 10, "food"),
            (gopay, 5, "transport"),
            (bank, 100, "food"),
        ]:
            await _spend(client, headers, wallet, amount, category)
        moved = await client.post(
            f"{BASE}/transfers",
            headers=headers,
            json={"from_wallet_id": gopay, "to_wallet_id": bank, "amount": 40},
        )
        assert moved.status_code == 201

        shared = await _budget(client, headers, 200, "food")
        own = await _budget(client, headers, 20, "food", wallet_id=gopay)
        await _budget(client, headers, 12, "overall", wallet_id=gopay)
        assert (shared["wallet_id"], own["wallet_id"]) == (None, gopay)
        assert await _spent(client, headers) == {
            (None, "food"): 110,
            ("GoPay", "food"): 10,
            ("GoPay", "overall"): 15,
        }

        again = await _budget(client, headers, 30, "food", wallet_id=gopay)
        assert (again["id"], again["monthly_limit"]) == (own["id"], 30)
        budgets = (await client.get(f"{BASE}/budgets", headers=headers)).json()
        assert {(b["wallet_id"], b["category"], b["monthly_limit"]) for b in budgets["items"]} == {
            (None, "food", 200),
            (gopay, "food", 30),
            (gopay, "overall", 12),
        }

        url = f"{BASE}/wallets/{gopay}"
        await client.patch(url, headers=headers, json={"is_archived": True})
        assert await _spent(client, headers) == {(None, "food"): 110}
        await client.patch(url, headers=headers, json={"is_archived": False})
        assert len(await _spent(client, headers)) == 3


@pytest.mark.anyio
async def test_a_budget_takes_the_currency_of_its_wallet(tmp_path: Path) -> None:
    async with _open(tmp_path / "currency.db") as (client, _app, _cfg):
        headers, _uid = await _setup_owner(client)
        dollars = await _wallet(client, headers, "Dollars", currency="USD")
        assert (await _budget(client, headers, 5, "food", wallet_id=dollars))["currency"] == "USD"

        async def refused(**body: Any) -> tuple[int, str]:
            res = await client.put(
                f"{BASE}/budgets",
                headers=headers,
                json={"category": "food", "monthly_limit": 5, **body},
            )
            return res.status_code, res.json()["error"]["code"]

        assert await refused(wallet_id=dollars, currency="IDR") == (400, "WALLET_CURRENCY_MISMATCH")
        assert await refused(wallet_id="nothing") == (404, "WALLET_NOT_FOUND")

        url = f"{BASE}/wallets/{dollars}"
        await client.patch(url, headers=headers, json={"currency": "EUR"})
        budgets = (await client.get(f"{BASE}/budgets", headers=headers)).json()["items"]
        assert [b["currency"] for b in budgets] == ["EUR"]
        await client.patch(url, headers=headers, json={"is_archived": True})
        assert await refused(wallet_id=dollars) == (409, "WALLET_ARCHIVED")
        assert (await client.delete(url, headers=headers)).status_code == 204
        assert (await client.get(f"{BASE}/budgets", headers=headers)).json()["total"] == 0


@pytest.mark.anyio
async def test_budgets_of_wallets_follow_a_merged_category(tmp_path: Path) -> None:
    async with _open(tmp_path / "merge.db") as (client, _app, _cfg):
        headers, _uid = await _setup_owner(client)
        gopay = await _wallet(client, headers, "GoPay")
        bank = await _wallet(client, headers, "Bank")
        created = await client.post(
            f"{BASE}/categories", headers=headers, json={"name": "Snacks", "kind": "expense"}
        )
        category = created.json()
        for wallet, limit in [(None, 1), (gopay, 2), (bank, 3)]:
            await _budget(client, headers, limit, category["key"], wallet_id=wallet)
        await _budget(client, headers, 9, "food", wallet_id=gopay)
        gone = await client.delete(
            f"{BASE}/categories/{category['id']}", headers=headers, params={"move_to": "food"}
        )
        assert gone.status_code == 204, gone.text
        budgets = (await client.get(f"{BASE}/budgets", headers=headers)).json()["items"]
        assert {(b["wallet_id"], b["category"], b["monthly_limit"]) for b in budgets} == {
            (None, "food", 1),
            (gopay, "food", 9),
            (bank, "food", 3),
        }


@pytest.mark.anyio
async def test_a_wallet_can_have_a_target(tmp_path: Path) -> None:
    async with _open(tmp_path / "target.db") as (client, _app, _cfg):
        headers, _uid = await _setup_owner(client)
        savings = await _wallet(
            client,
            headers,
            "Laptop",
            wallet_type="savings",
            initial_balance=250,
            target_amount=1000,
            target_date="2027-06-30",
        )
        url = f"{BASE}/wallets/{savings}"

        async def change(**body: Any) -> tuple[Any, Any]:
            res = await client.patch(url, headers=headers, json=body)
            assert res.status_code == 200, res.text
            return res.json()["target_amount"], res.json()["target_date"]

        listed = (await client.get(f"{BASE}/wallets", headers=headers)).json()["items"][-1]
        assert (listed["balance"], listed["target_amount"]) == (250, 1000)
        assert await change(name="New laptop") == (1000, "2027-06-30")
        assert await change(target_date=None) == (1000, None)
        assert await change(target_amount=None) == (None, None)
        for wrong in (0, -5, True):
            res = await client.patch(url, headers=headers, json={"target_amount": wrong})
            assert res.status_code == 422


@pytest.mark.anyio
async def test_the_assistant_sets_the_budget_of_a_wallet(tmp_path: Path) -> None:
    async with _open(tmp_path / "assistant.db") as (client, app, cfg):
        headers, uid = await _setup_owner(client)
        gopay = await _wallet(client, headers, "GoPay")
        await _budget(client, headers, 100, "food")
        async with app.state.db_session_factory() as db:

            async def ask(**args: Any) -> Any:
                return await dispatch_tool_call(
                    db, uid, tool_name="set_budget", arguments=args, settings=cfg
                )

            unknown = await ask(category="food", monthly_limit=20, wallet="Dana")
            assert (unknown.state, unknown.output["error"]) == ("failed", "WALLET_NOT_FOUND")
            asked = await ask(category="food", monthly_limit=20, wallet="gopay")
            proposal = asked.proposal
            assert proposal is not None
            assert proposal.payload["wallet_name"] == "GoPay"
            if proposal.status == "pending":
                await approve_action_proposal(db, uid, proposal.id, settings=cfg)
            limits = {(None, "food"): 100, (gopay, "food"): 20}
            budgets = (await client.get(f"{BASE}/budgets", headers=headers)).json()["items"]
            assert {(b["wallet_id"], b["category"]): b["monthly_limit"] for b in budgets} == limits
            await undo_action_proposal(db, uid, proposal.id)
        budgets = (await client.get(f"{BASE}/budgets", headers=headers)).json()["items"]
        assert [(b["wallet_id"], b["monthly_limit"]) for b in budgets] == [(None, 100)]


def test_the_migration_keeps_the_budgets(tmp_path: Path) -> None:
    path = tmp_path / "migration.db"

    def run(*args: str) -> None:
        result = _run_alembic(path, *args)
        assert result.returncode == 0, result.stderr

    def query(sql: str) -> list[tuple[Any, ...]]:
        with sqlite3.connect(path) as db:
            rows = db.execute(sql).fetchall()
        db.close()
        return rows

    run("upgrade", "0012")
    now = "2026-12-01 00:00:00"
    query(
        "INSERT INTO users (id, username, email, password_hash, role, is_active, created_at,"
        f" updated_at) VALUES ('u', 'u', 'u@x.test', 'h', 'owner', 1, '{now}', '{now}')"
    )
    query(
        "INSERT INTO finance_wallets (id, user_id, name, normalized_name, wallet_type, icon,"
        " color, currency, initial_balance, sort_order, is_default, is_archived, created_at,"
        f" updated_at) VALUES ('w', 'u', 'W', 'w', 'cash', 'wallet', '#2563EB', 'IDR', 0, 0, 1,"
        f" 0, '{now}', '{now}')"
    )
    insert = (
        "INSERT INTO finance_budgets (id, user_id, category, monthly_limit, currency, created_at,"
        " updated_at{column}) VALUES ('{id}', 'u', 'food', 5, 'IDR',"
        f" '{now}', '{now}'" + "{value})"
    )
    query(insert.format(id="b1", column="", value=""))
    run("upgrade", "head")
    query(insert.format(id="b2", column=", wallet_id", value=", 'w'"))
    for column, value in [("", ""), (", wallet_id", ", 'w'")]:
        with pytest.raises(sqlite3.IntegrityError):
            query(insert.format(id="b3", column=column, value=value))
    run("downgrade", "0012")
    assert query("SELECT id FROM finance_budgets") == [("b1",)]
    run("upgrade", "head")
    assert query("SELECT id, wallet_id FROM finance_budgets") == [("b1", None)]
