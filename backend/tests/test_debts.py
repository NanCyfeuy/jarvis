"""Debts, payments, shared bills, what they do to wallets and statistics, and the tools."""

import asyncio
import sqlite3
from contextlib import asynccontextmanager
from datetime import UTC, datetime, timedelta
from decimal import Decimal
from pathlib import Path
from typing import Any
from uuid import uuid4

import pytest
from httpx import AsyncClient

from app.core.database import build_engine, build_session_factory
from app.services import debt as debt_service
from app.services.autonomy import approve_action_proposal, undo_action_proposal
from app.services.debt import split_evenly
from app.services.tools import dispatch_tool_call
from tests.test_core_crud import _make_client, _register_user, _setup_owner
from tests.test_finance_wallet_budgets import _run_alembic

BASE = "/api/v1/debts"
FINANCE = "/api/v1/finance"
Headers = dict[str, str]
_client = asynccontextmanager(_make_client)


def _day(days: int = 0) -> str:
    return (datetime.now(UTC).date() + timedelta(days=days)).isoformat()


async def _post(client: AsyncClient, headers: Headers, path: str = "", **body: Any) -> Any:
    response = await client.post(f"{BASE}{path}", headers=headers, json=body)
    assert response.status_code == 201, response.text
    return response.json()


def _code(response: Any) -> tuple[int, str]:
    return response.status_code, response.json()["error"]["code"]


async def _list(client: AsyncClient, headers: Headers) -> dict[str, Any]:
    response = await client.get(BASE, headers=headers)
    assert response.status_code == 200, response.text
    return response.json()


async def _wallet(client: AsyncClient, headers: Headers, balance: float = 500_000) -> str:
    response = await client.post(
        f"{FINANCE}/wallets", headers=headers, json={"name": "Bank", "initial_balance": balance}
    )
    assert response.status_code == 201, response.text
    return response.json()["id"]


async def _balance(client: AsyncClient, headers: Headers, wallet_id: str) -> float:
    wallets = (await client.get(f"{FINANCE}/wallets", headers=headers)).json()["items"]
    return next(wallet["balance"] for wallet in wallets if wallet["id"] == wallet_id)


async def _spending(client: AsyncClient, headers: Headers) -> tuple[float, ...]:
    """Income and spending as every page that adds them up tells them."""
    day = _day()
    period = {"start_date": day, "end_date": day}
    stats = (await client.get(f"{FINANCE}/stats", headers=headers, params=period)).json()
    summary = (await client.get(f"{FINANCE}/summary", headers=headers)).json()
    calendar = await client.get(f"{FINANCE}/calendar", headers=headers, params={"month": day[:7]})
    found = calendar.json()
    days = [entry for entry in found["days"] if entry["date"] == day]
    assert stats["total_income"] == summary["total_income"]
    assert stats["total_expense"] == summary["total_expense"]
    if days:
        assert (days[0]["income"], days[0]["expense"]) == (
            stats["total_income"],
            stats["total_expense"],
        )
    else:
        assert (stats["total_income"], stats["total_expense"]) == (0, 0)
    return stats["total_income"], stats["total_expense"]


async def test_a_debt_is_paid_in_parts(tmp_path: Path) -> None:
    async with _client(tmp_path / "debts.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        empty = await _list(client, headers)
        assert (empty["items"], empty["bills"], empty["totals"]) == ([], [], [])

        lent = await _post(
            client,
            headers,
            person=" Dina ",
            direction="lent",
            amount=120_000,
            note="Tiket kereta",
            occurred_on=_day(-12),
        )
        owed = await _post(
            client,
            headers,
            person="Bagas",
            direction="borrowed",
            amount=60_000,
            promised_on=_day(5),
        )
        assert (lent["person"], lent["remaining"]) == ("Dina", 120_000)
        assert lent["transaction_id"] is None
        found = await _list(client, headers)
        # The one with a promised day comes first.
        assert [debt["id"] for debt in found["items"]] == [owed["id"], lent["id"]]
        assert found["totals"] == [{"currency": "IDR", "lent": 120_000, "borrowed": 60_000}]

        part = await _post(client, headers, f"/{lent['id']}/payments", amount=50_000)
        assert (part["paid"], part["remaining"]) == (50_000, 70_000)
        url = f"{BASE}/{lent['id']}/payments"
        too_much = await client.post(url, headers=headers, json={"amount": 70_001})
        assert _code(too_much) == (400, "PAYMENT_TOO_HIGH")
        assert too_much.json()["error"]["details"]["remaining"] == 70_000

        rest = await _post(client, headers, f"/{lent['id']}/payments")
        assert (rest["paid"], rest["remaining"], len(rest["payments"])) == (120_000, 0, 2)
        assert _code(await client.post(url, headers=headers, json={})) == (
            409,
            "DEBT_SETTLED",
        )
        found = await _list(client, headers)
        assert found["items"][-1]["id"] == lent["id"]
        assert found["totals"] == [{"currency": "IDR", "lent": 0, "borrowed": 60_000}]

        gone = await client.delete(f"{url}/{rest['payments'][1]['id']}", headers=headers)
        assert gone.json()["remaining"] == 70_000


async def test_a_debt_is_changed_within_its_limits(tmp_path: Path) -> None:
    async with _client(tmp_path / "debts.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        debt = await _post(client, headers, person="Dina", direction="lent", amount=100_000)
        await _post(client, headers, f"/{debt['id']}/payments", amount=40_000)
        url = f"{BASE}/{debt['id']}"

        async def patch(**body: Any) -> Any:
            return await client.patch(url, headers=headers, json=body)

        changed = await patch(person="Dina S", note="Buku", amount=40_000, promised_on=_day(3))
        assert changed.status_code == 200
        assert (changed.json()["person"], changed.json()["remaining"]) == ("Dina S", 0)
        assert (await patch(promised_on=None, note="")).json()["promised_on"] is None
        assert (await client.get(url, headers=headers)).json()["note"] is None
        assert _code(await patch(amount=39_999)) == (400, "DEBT_BELOW_PAID")
        assert _code(await patch(occurred_on=_day(2))) == (400, "DATE_IN_FUTURE")
        assert _code(await patch(promised_on=_day(-1))) == (400, "PROMISE_BEFORE_DEBT")
        for bad in ({"amount": 0}, {"amount": -5}, {"amount": True}, {"person": "  "}):
            assert (await patch(**bad)).status_code == 422
        for bad in ({"direction": "gift"}, {"amount": 1e13}, {"person": "x" * 101}):
            body = {"person": "A", "direction": "lent", "amount": 1, **bad}
            response = await client.post(BASE, headers=headers, json=body)
            assert response.status_code == 422, bad


@pytest.mark.parametrize("direction", ["lent", "borrowed"])
async def test_a_wallet_moves_only_when_chosen_and_never_counts_as_spending(
    tmp_path: Path, direction: str
) -> None:
    async with _client(tmp_path / "debts.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        wallet = await _wallet(client, headers)
        await _post(client, headers, person="A", direction=direction, amount=10_000)
        assert await _balance(client, headers, wallet) == 500_000

        debt = await _post(
            client, headers, person="B", direction=direction, amount=100_000, wallet_id=wallet
        )
        sign = -1 if direction == "lent" else 1
        assert await _balance(client, headers, wallet) == 500_000 + sign * 100_000
        await _post(client, headers, f"/{debt['id']}/payments", amount=30_000, wallet_id=wallet)
        assert await _balance(client, headers, wallet) == 500_000 + sign * 70_000
        assert await _spending(client, headers) == (0, 0)

        rows = (await client.get(f"{FINANCE}/transactions", headers=headers)).json()["items"]
        assert [row["is_loan"] for row in rows] == [True, True]
        for query in ({"tx_type": "expense"}, {"tx_type": "income"}, {"category": "other"}):
            shown = await client.get(f"{FINANCE}/transactions", headers=headers, params=query)
            assert shown.json()["total"] == 0
        sheet = (await client.get(f"{FINANCE}/export.csv", headers=headers)).text
        assert "debt_out" in sheet and "debt_in" in sheet
        assert ",expense," not in sheet and ",income," not in sheet

        transaction = f"{FINANCE}/transactions/{debt['transaction_id']}"
        refused = await client.patch(transaction, headers=headers, json={"amount": 5})
        assert _code(refused) == (409, "TRANSACTION_OF_DEBT")
        renamed = await client.patch(transaction, headers=headers, json={"notes": "cash"})
        assert renamed.status_code == 200

        # The transaction follows the debt.
        url = f"{BASE}/{debt['id']}"
        await client.patch(url, headers=headers, json={"amount": 80_000})
        assert await _balance(client, headers, wallet) == 500_000 + sign * 50_000


async def test_deleting_asks_what_happens_with_the_transactions(tmp_path: Path) -> None:
    async with _client(tmp_path / "debts.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        wallet = await _wallet(client, headers)

        async def make() -> str:
            debt = await _post(
                client, headers, person="B", direction="lent", amount=100_000, wallet_id=wallet
            )
            path = f"/{debt['id']}/payments"
            await _post(client, headers, path, amount=30_000, wallet_id=wallet)
            return f"{BASE}/{debt['id']}"

        url = await make()
        undecided = await client.delete(url, headers=headers)
        assert _code(undecided) == (409, "DEBT_HAS_TRANSACTIONS")
        assert undecided.json()["error"]["details"]["count"] == 2
        kept = await client.delete(url, headers=headers, params={"delete_transactions": False})
        assert kept.status_code == 204
        assert await _balance(client, headers, wallet) == 430_000
        # A kept transaction is still no spending, and it can now be changed.
        assert await _spending(client, headers) == (0, 0)
        row = (await client.get(f"{FINANCE}/transactions", headers=headers)).json()["items"][0]
        changed = await client.patch(
            f"{FINANCE}/transactions/{row['id']}", headers=headers, json={"amount": 30_001}
        )
        assert changed.status_code == 200

        before = await _balance(client, headers, wallet)
        url = await make()
        gone = await client.delete(url, headers=headers, params={"delete_transactions": True})
        assert gone.status_code == 204
        assert await _balance(client, headers, wallet) == before

        plain = await _post(client, headers, person="C", direction="lent", amount=1)
        assert (await client.delete(f"{BASE}/{plain['id']}", headers=headers)).status_code == 204


async def test_a_transaction_that_is_deleted_leaves_the_debt(tmp_path: Path) -> None:
    async with _client(tmp_path / "debts.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        wallet = await _wallet(client, headers)
        debt = await _post(
            client, headers, person="B", direction="lent", amount=9, wallet_id=wallet
        )
        url = f"{FINANCE}/transactions/{debt['transaction_id']}"
        assert (await client.delete(url, headers=headers)).status_code == 204
        found = (await _list(client, headers))["items"][0]
        assert (found["remaining"], found["transaction_id"]) == (9, None)


@pytest.mark.parametrize(
    ("total", "people", "currency", "own", "each"),
    [
        ("180000", 4, "IDR", "45000", "45000"),
        ("100000", 3, "IDR", "33334", "33333"),
        ("100", 3, "USD", "33.34", "33.33"),
        ("10001", 2, "IDR", "5001", "5000"),
        ("2", 3, "IDR", "2", "0"),
        ("99.50", 2, "IDR", "50.50", "49"),
    ],
)
def test_the_user_carries_what_is_left_over(
    total: str, people: int, currency: str, own: str, each: str
) -> None:
    mine, others = split_evenly(Decimal(total), people, currency)
    assert (mine, others) == (Decimal(own), Decimal(each))
    assert mine + others * (people - 1) == Decimal(total)


async def test_a_bill_is_split(tmp_path: Path) -> None:
    async with _client(tmp_path / "debts.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        wallet = await _wallet(client, headers)
        people = [{"person": "Raka"}, {"person": "Dina"}]
        bill = await _post(
            client,
            headers,
            "/bills",
            title="Makan malam",
            total=100_000,
            shares=people,
            wallet_id=wallet,
        )
        assert (bill["own_amount"], [s["amount"] for s in bill["shares"]]) == (
            33_334,
            [33_333, 33_333],
        )
        # Only the own part is spending, and it has the category of its name.
        assert await _balance(client, headers, wallet) == 400_000
        assert await _spending(client, headers) == (0, 33_334)
        rows = (await client.get(f"{FINANCE}/transactions", headers=headers)).json()["items"]
        assert [row["category"] for row in rows if not row["is_loan"]] == ["food"]

        share = f"{BASE}/{bill['shares'][0]['id']}"
        changed = await client.patch(share, headers=headers, json={"amount": 1})
        assert _code(changed) == (409, "PART_OF_BILL")
        assert _code(await client.delete(share, headers=headers)) == (409, "PART_OF_BILL")
        await _post(client, headers, f"/{bill['shares'][0]['id']}/payments")

        found = await _list(client, headers)
        assert [b["id"] for b in found["bills"]] == [bill["id"]]
        assert found["totals"][0]["lent"] == 33_333
        url = f"{BASE}/bills/{bill['id']}"
        assert _code(await client.delete(url, headers=headers)) == (
            409,
            "DEBT_HAS_TRANSACTIONS",
        )
        gone = await client.delete(url, headers=headers, params={"delete_transactions": True})
        assert gone.status_code == 204
        found = await _list(client, headers)
        assert (found["items"], found["bills"]) == ([], [])
        assert await _balance(client, headers, wallet) == 500_000


async def test_the_parts_of_a_bill_must_add_up(tmp_path: Path) -> None:
    async with _client(tmp_path / "debts.db") as (client, _):
        headers, _uid = await _setup_owner(client)

        async def split(**body: Any) -> Any:
            return await client.post(
                f"{BASE}/bills", headers=headers, json={"title": "Kos", "total": 100, **body}
            )

        parts = [{"person": "A", "amount": 60}, {"person": "B", "amount": 30}]
        assert (await split(shares=parts, own_amount=10)).status_code == 201
        short = await split(shares=parts, own_amount=9)
        assert _code(short) == (400, "BILL_PARTS_DIFFER")
        assert short.json()["error"]["details"]["missing"] == 1
        over = await split(shares=parts, own_amount=11)
        assert over.json()["error"]["details"]["missing"] == -1
        # The user need not have a part.
        full = [{"person": "A", "amount": 100}]
        assert (await split(shares=full, own_amount=0)).json()["own_amount"] == 0
        assert (await split(shares=parts)).status_code == 422
        assert (await split(shares=[{"person": "A"}], own_amount=10)).status_code == 422
        assert (await split(shares=[])).status_code == 422
        many = [{"person": "A"}, {"person": "B"}, {"person": "C"}]
        assert _code(await split(total=3, shares=many)) == (400, "BILL_TOO_SMALL")
        assert len((await _list(client, headers))["bills"]) == 2


async def test_two_taps_at_once_count_once(tmp_path: Path) -> None:
    async with _client(tmp_path / "debts.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        wallet = await _wallet(client, headers)

        async def twice(path: str, **body: Any) -> list[Any]:
            sent = {**body, "id": str(uuid4()), "wallet_id": wallet}
            return await asyncio.gather(
                *(client.post(f"{BASE}{path}", headers=headers, json=sent) for _ in range(2))
            )

        made = await twice("", person="A", direction="lent", amount=100)
        assert [response.status_code for response in made] == [201, 201]
        debt_id = made[0].json()["id"]
        paid = await twice(f"/{debt_id}/payments", amount=60)
        assert [response.json()["remaining"] for response in paid] == [40, 40]
        # Two different payments at once cannot pay more than is left.
        both = await asyncio.gather(
            *(
                client.post(f"{BASE}/{debt_id}/payments", headers=headers, json={"amount": 30})
                for _ in range(2)
            )
        )
        assert sorted(response.status_code for response in both) == [201, 400]
        bills = await twice("/bills", title="B", total=10, shares=[{"person": "A"}])
        assert {response.status_code for response in bills} == {201}
        found = await _list(client, headers)
        assert (len(found["items"]), len(found["bills"])) == (2, 1)
        assert await _balance(client, headers, wallet) == 500_000 - 100 + 60 - 10


async def test_debts_are_private(tmp_path: Path) -> None:
    async with _client(tmp_path / "debts.db", allow_signup=True) as (client, _):
        headers, _uid = await _setup_owner(client)
        wallet = await _wallet(client, headers)
        debt = await _post(client, headers, person="A", direction="lent", amount=5)
        payment = await _post(client, headers, f"/{debt['id']}/payments", amount=1)
        bill = await _post(client, headers, "/bills", title="B", total=9, shares=[{"person": "A"}])
        other, _uid = await _register_user(client, "other@example.com", "other")
        assert (await _list(client, other))["items"] == []
        url = f"{BASE}/{debt['id']}"
        paid = f"{url}/payments"
        for response in (
            await client.get(url, headers=other),
            await client.patch(url, headers=other, json={"amount": 1}),
            await client.delete(url, headers=other),
            await client.post(paid, headers=other, json={}),
            await client.delete(f"{paid}/{payment['payments'][0]['id']}", headers=other),
            await client.get(f"{BASE}/bills/{bill['id']}", headers=other),
            await client.delete(f"{BASE}/bills/{bill['id']}", headers=other),
            await client.post(
                BASE,
                headers=other,
                json={"person": "A", "direction": "lent", "amount": 1, "wallet_id": wallet},
            ),
            await client.post(
                "/api/v1/reminders",
                headers=other,
                json={"title": "R", "remind_at": _day(2) + "T00:00:00Z", "debt_id": debt["id"]},
            ),
        ):
            assert response.status_code == 404, response.text
        taken = {"person": "A", "direction": "lent", "amount": 1, "id": debt["id"]}
        assert (await client.post(BASE, headers=other, json=taken)).status_code == 409
        assert (await client.get(url, headers=headers)).json()["remaining"] == 4


async def test_a_paid_debt_no_longer_rings(tmp_path: Path) -> None:
    async with _client(tmp_path / "debts.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        debt = await _post(client, headers, person="A", direction="lent", amount=5)
        reminder = await client.post(
            "/api/v1/reminders",
            headers=headers,
            json={"title": "R", "remind_at": _day(2) + "T02:00:00Z", "debt_id": debt["id"]},
        )
        assert reminder.json()["debt_id"] == debt["id"]
        url = f"/api/v1/reminders/{reminder.json()['id']}"
        await _post(client, headers, f"/{debt['id']}/payments", amount=1)
        assert (await client.get(url, headers=headers)).json()["status"] == "scheduled"
        await _post(client, headers, f"/{debt['id']}/payments")
        assert (await client.get(url, headers=headers)).json()["status"] == "completed"
        await client.delete(f"{BASE}/{debt['id']}", headers=headers)
        assert (await client.get(url, headers=headers)).status_code == 404


@pytest.mark.parametrize("zone", ["Pacific/Kiritimati", "Pacific/Pago_Pago"])
async def test_today_is_the_day_of_the_user(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, zone: str
) -> None:
    class Clock(datetime):
        @classmethod
        def now(cls, tz: Any = None) -> datetime:
            return datetime(2028, 2, 29, 10, 30, tzinfo=UTC).astimezone(tz)

    async with _client(tmp_path / "debts.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        await client.patch("/api/v1/preferences", headers=headers, json={"timezone": zone})
        monkeypatch.setattr(debt_service, "datetime", Clock)
        debt = await _post(client, headers, person="A", direction="lent", amount=5)
        # 14 hours ahead the leap day is over, and 11 behind it has not begun.
        expected = {"Pacific/Kiritimati": "2028-03-01", "Pacific/Pago_Pago": "2028-02-28"}
        assert debt["occurred_on"] == expected[zone]
        assert (await _list(client, headers))["today"] == debt["occurred_on"]


async def test_debts_are_found(tmp_path: Path) -> None:
    async with _client(tmp_path / "debts.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        await _post(client, headers, person="Dina", direction="lent", amount=5, note="100%")
        await _post(client, headers, person="Raka", direction="lent", amount=5)

        async def find(q: str) -> list[str]:
            found = await client.get("/api/v1/search", headers=headers, params={"q": q})
            return [debt["person"] for debt in found.json()["debts"]["items"]]

        assert await find("dINA") == ["Dina"]
        assert await find("%") == ["Dina"]
        assert await find("_") == []


async def test_the_assistant_keeps_debts(tmp_path: Path) -> None:
    async with _client(tmp_path / "debts.db") as (client, cfg):
        headers, user_id = await _setup_owner(client)
        wallet = await _wallet(client, headers)
        engine = build_engine(cfg)
        async with build_session_factory(engine)() as db:

            async def call(tool: str, **arguments: Any) -> Any:
                return await dispatch_tool_call(
                    db, user_id, tool_name=tool, arguments=arguments
                )

            made = await call(
                "create_debt", person="Dina", direction="lent", amount=100, wallet="bank"
            )
            assert made.output["executed"], made.output
            assert await _balance(client, headers, wallet) == 499_900
            debt_id = made.output["result"]["debt_id"]
            paid = await call("record_debt_payment", debt_id=debt_id, amount=40)
            assert paid.output["result"]["debt"]["remaining"] == 60
            assert paid.proposal.payload["debt_person"] == "Dina"
            assert (await call("list_debts")).output["totals"][0]["lent"] == 60

            # The debt has a payment by now, so its undo would lose something.
            refused = await client.post(
                f"/api/v1/actions/{made.proposal.id}/undo", headers=headers
            )
            assert _code(refused) == (409, "DEBT_HAS_PAYMENTS")
            await undo_action_proposal(db, user_id, paid.proposal.id)
            await undo_action_proposal(db, user_id, made.proposal.id)
            assert (await call("list_debts")).output["items"] == []
            assert await _balance(client, headers, wallet) == 500_000

            bill = await call("split_bill", title="Makan", total=90, shares=[{"person": "A"}])
            share = bill.output["result"]["bill"]["shares"][0]
            assert share["amount"] == 45
            await undo_action_proposal(db, user_id, bill.proposal.id)
            assert (await call("list_debts", include_settled=True)).output["bills"] == []

            again = await call(
                "create_debt", person="Raka", direction="borrowed", amount=7, wallet="Bank"
            )
            debt_id = again.output["result"]["debt_id"]
            undecided = await call("delete_debt", debt_id=debt_id)
            assert undecided.state == "failed"
            asked = await call("delete_debt", debt_id=debt_id, delete_transactions=True)
            assert asked.output["requires_user_approval"]
            assert asked.proposal.payload["transaction_count"] == 1
            await approve_action_proposal(db, user_id, asked.proposal.id)
            assert await _balance(client, headers, wallet) == 500_000
            missing = await call("record_debt_payment", debt_id="nope")
            assert missing.state == "failed"
        await engine.dispose()


def test_the_migration_keeps_transactions_and_reminders(tmp_path: Path) -> None:
    path = tmp_path / "migration.db"

    def run(*args: str) -> None:
        result = _run_alembic(path, *args)
        assert result.returncode == 0, result.stderr

    def query(*statements: str) -> list[tuple[Any, ...]]:
        with sqlite3.connect(path) as db:
            for statement in statements:
                rows = db.execute(statement).fetchall()
        db.close()
        return rows

    now = "2026-12-01 00:00:00"
    times = f"'{now}', '{now}'"
    run("upgrade", "0015")
    query(
        "INSERT INTO users (id, username, email, password_hash, role, is_active, created_at,"
        f" updated_at) VALUES ('u', 'u', 'u@x.test', 'h', 'owner', 1, {times})",
        "INSERT INTO finance_wallets (id, user_id, name, normalized_name, wallet_type, icon,"
        " color, currency, initial_balance, sort_order, is_default, is_archived, created_at,"
        " updated_at) VALUES ('w', 'u', 'W', 'w', 'cash', 'wallet', '#2563EB', 'IDR', 0, 0, 1,"
        f" 0, {times})",
        "INSERT INTO finance_transactions (id, user_id, wallet_id, tx_type, amount, currency,"
        " category, description, occurred_at, created_at, updated_at) VALUES ('t', 'u', 'w',"
        f" 'expense', 5, 'IDR', 'food', 'D', '{now}', {times})",
        "INSERT INTO reminders (id, user_id, title, remind_at, status, created_at, updated_at)"
        f" VALUES ('r', 'u', 'R', '{now}', 'scheduled', {times})",
    )
    run("upgrade", "0017")
    assert query("SELECT id, is_loan FROM finance_transactions") == [("t", 0)]
    query(
        "INSERT INTO debts (id, user_id, person, direction, amount, currency, occurred_on,"
        f" transaction_id, created_at, updated_at) VALUES ('d', 'u', 'A', 'lent', 5, 'IDR',"
        f" '2026-12-01', 't', {times})",
        "INSERT INTO debt_payments (id, debt_id, amount, paid_on, created_at)"
        f" VALUES ('p', 'd', 1, '2026-12-01', '{now}')",
        "UPDATE reminders SET debt_id = 'd'",
    )
    run("downgrade", "0015")
    assert query("SELECT id, amount FROM finance_transactions") == [("t", 5)]
    assert query("SELECT id FROM reminders") == [("r",)]
    run("upgrade", "head")
    assert query("SELECT id, debt_id FROM reminders") == [("r", None)]
    assert query("SELECT count(*) FROM debts") == [(0,)]
