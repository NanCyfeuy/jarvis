"""Subscriptions: their dates, payments, reminders and totals, and the tools."""

import asyncio
import sqlite3
from contextlib import asynccontextmanager
from datetime import UTC, date, datetime, timedelta, tzinfo
from pathlib import Path
from typing import Any
from uuid import uuid4

import pytest
from httpx import AsyncClient

from app.core.database import build_engine, build_session_factory
from app.services import common
from app.services import subscription as subscription_service
from app.services.autonomy import undo_action_proposal
from app.services.tools import dispatch_tool_call
from tests.test_core_crud import _make_client, _register_user, _setup_owner
from tests.test_finance_wallet_budgets import _run_alembic

BASE = "/api/v1/subscriptions"
FINANCE = "/api/v1/finance"
Headers = dict[str, str]
_client = asynccontextmanager(_make_client)


def _day(days: int = 0) -> str:
    return (datetime.now(UTC).date() + timedelta(days=days)).isoformat()


async def _add(client: AsyncClient, headers: Headers, **changes: Any) -> Any:
    body = {"name": "Internet", "amount": 300_000, "next_due_on": _day(3), **changes}
    response = await client.post(BASE, headers=headers, json=body)
    assert response.status_code == 201, response.text
    return response.json()


async def _do(client: AsyncClient, headers: Headers, item: Any, what: str, due_on: str) -> Any:
    path = f"{BASE}/{item['id']}/{what}"
    return await client.post(path, headers=headers, json={"due_on": due_on})


async def _list(client: AsyncClient, headers: Headers) -> dict[str, Any]:
    response = await client.get(BASE, headers=headers)
    assert response.status_code == 200, response.text
    return response.json()


async def _transactions(client: AsyncClient, headers: Headers) -> list[dict[str, Any]]:
    response = await client.get(f"{FINANCE}/transactions", headers=headers)
    return response.json()["items"]


async def _reminders(client: AsyncClient, headers: Headers) -> list[dict[str, Any]]:
    response = await client.get("/api/v1/reminders", headers=headers)
    return [item for item in response.json()["items"] if item["recurring_id"]]


def _code(response: Any) -> tuple[int, str]:
    return response.status_code, response.json()["error"]["code"]


def _stand_on(monkeypatch: pytest.MonkeyPatch, day: date) -> None:
    async def today(db: Any, user_id: str) -> tuple[date, tzinfo]:
        return day, UTC

    monkeypatch.setattr(subscription_service, "_today", today)


async def test_a_date_is_paid_once_and_can_be_taken_back(tmp_path: Path) -> None:
    async with _client(tmp_path / "subs.db") as (client, _):
        headers, _ = await _setup_owner(client)
        empty = await _list(client, headers)
        assert (empty["items"], empty["totals"], empty["candidates"]) == ([], [], [])

        request_id = str(uuid4())
        item = await _add(client, headers, id=request_id, name="  Internet ")
        assert (await _add(client, headers, id=request_id))["id"] == item["id"] == request_id
        assert (item["name"], item["category"], item["interval"]) == ("Internet", "bills", 1)

        due = item["next_due_on"]
        first, second = await asyncio.gather(
            _do(client, headers, item, "paid", due), _do(client, headers, item, "paid", due)
        )
        assert (first.status_code, second.status_code) == (200, 200), first.text + second.text
        following = first.json()["next_due_on"]
        assert second.json()["next_due_on"] == following > due
        [paid] = await _transactions(client, headers)
        assert (paid["amount"], paid["description"], paid["tx_type"]) == (
            300_000,
            "Internet",
            "expense",
        )
        # It is paid before its date, so the money left today.
        assert paid["occurred_at"][:10] == _day()

        ahead = await _do(client, headers, item, "paid", "2099-01-01")
        assert _code(ahead) == (409, "SUBSCRIPTION_CHANGED")
        skipped = await _do(client, headers, item, "skipped", following)
        assert skipped.json()["next_due_on"] > following
        assert len(await _transactions(client, headers)) == 1

        # Only the last one can be taken back, and a second tap changes nothing.
        path = f"{BASE}/{item['id']}/periods"
        assert _code(await client.delete(f"{path}/{due}", headers=headers))[0] == 409
        for _ in range(2):
            back = await client.delete(f"{path}/{following}", headers=headers)
            assert back.json()["next_due_on"] == following
        assert len(await _transactions(client, headers)) == 1
        back = await client.delete(f"{path}/{due}", headers=headers)
        assert back.json()["next_due_on"] == due
        assert await _transactions(client, headers) == []
        assert (await _do(client, headers, item, "paid", due)).status_code == 200
        assert len(await _transactions(client, headers)) == 1


@pytest.mark.parametrize(("query", "left"), [("", 1), ("?delete_transactions=false", 1),
                                             ("?delete_transactions=true", 0)])
async def test_deleting_keeps_the_payments_unless_asked(
    tmp_path: Path, query: str, left: int
) -> None:
    async with _client(tmp_path / "subs.db") as (client, _):
        headers, _ = await _setup_owner(client)

        async def balance() -> float:
            wallets = await client.get(f"{FINANCE}/wallets", headers=headers)
            return float(wallets.json()["items"][0]["balance"])

        before = await balance()
        item = await _add(client, headers)
        assert item["payment_count"] == 0
        paid = await _do(client, headers, item, "paid", item["next_due_on"])
        assert paid.json()["payment_count"] == 1
        assert (await _list(client, headers))["items"][0]["payment_count"] == 1
        gone = await client.delete(f"{BASE}/{item['id']}{query}", headers=headers)
        assert gone.status_code == 204, gone.text
        assert len(await _transactions(client, headers)) == left
        assert await balance() == before - 300_000 * left


async def test_nothing_is_recorded_by_itself(tmp_path: Path) -> None:
    async with _client(tmp_path / "subs.db") as (client, _):
        headers, _ = await _setup_owner(client)
        item = await _add(client, headers, next_due_on=_day(-3))
        ran = await client.post(f"{FINANCE}/recurring/run-due", headers=headers)
        assert ran.status_code == 200
        assert await _transactions(client, headers) == []
        assert (await _list(client, headers))["items"][0]["next_due_on"] == _day(-3)
        recurring = (await client.get(f"{FINANCE}/recurring", headers=headers)).json()
        assert recurring["items"] == []
        # It was due three days ago and is recorded on that day.
        await _do(client, headers, item, "paid", _day(-3))
        assert (await _transactions(client, headers))[0]["occurred_at"][:10] == _day(-3)


async def test_a_recurring_expense_becomes_a_subscription(tmp_path: Path) -> None:
    async with _client(tmp_path / "subs.db") as (client, _):
        headers, _ = await _setup_owner(client)

        async def rule(**changes: Any) -> str:
            body = {
                "description": "Musik",
                "amount": 55_000,
                "tx_type": "expense",
                "frequency": "monthly",
                "start_date": _day(5),
                **changes,
            }
            made = await client.post(f"{FINANCE}/recurring", headers=headers, json=body)
            assert made.status_code == 201, made.text
            return made.json()["id"]

        expense = await rule()
        salary = await rule(tx_type="income", description="Gaji")
        assert [c["name"] for c in (await _list(client, headers))["candidates"]] == ["Musik"]
        refused = await client.post(f"{BASE}/adopt", headers=headers, json={"recurring_id": salary})
        assert _code(refused) == (400, "NOT_AN_EXPENSE")
        for _ in range(2):
            body = {"recurring_id": expense, "remind_days": 1}
            taken = await client.post(f"{BASE}/adopt", headers=headers, json=body)
            assert taken.json()["next_due_on"] == _day(5), taken.text
        found = await _list(client, headers)
        assert ([item["id"] for item in found["items"]], found["candidates"]) == ([expense], [])
        assert len(await _reminders(client, headers)) == 1


async def test_totals_convert_every_period(tmp_path: Path) -> None:
    async with _client(tmp_path / "subs.db") as (client, _):
        headers, _ = await _setup_owner(client)
        for name, amount, frequency, interval in (
            ("Bulan", 100_000, "monthly", 1),
            ("Triwulan", 300_000, "monthly", 3),
            ("Tahun", 120_000, "yearly", 1),
            ("Minggu", 7_000, "weekly", 1),
            ("Hari", 1_000, "daily", 2),
        ):
            await _add(
                client, headers, name=name, amount=amount, frequency=frequency, interval=interval
            )
        year = 1_200_000 + 1_200_000 + 120_000 + 365_000 + 182_500
        [totals] = (await _list(client, headers))["totals"]
        assert totals == {
            "currency": "IDR",
            "per_year": year,
            "per_month": round(year / 12),
            "count": 5,
        }
        paused = next(
            item for item in (await _list(client, headers))["items"] if item["name"] == "Bulan"
        )
        path = f"{BASE}/{paused['id']}"
        await client.patch(path, headers=headers, json={"is_active": False})
        found = await _list(client, headers)
        assert found["totals"][0]["per_year"] == year - 1_200_000
        assert found["items"][-1]["name"] == "Bulan"
        refused = await _do(client, headers, paused, "paid", paused["next_due_on"])
        assert _code(refused) == (409, "SUBSCRIPTION_PAUSED")
        await client.patch(path, headers=headers, json={"is_active": True})
        assert (await _list(client, headers))["totals"][0]["per_year"] == year

        dollars = await client.post(
            f"{FINANCE}/wallets", headers=headers, json={"name": "USD", "currency": "USD"}
        )
        await _add(client, headers, amount=9.99, frequency="yearly", wallet_id=dollars.json()["id"])
        assert (await _list(client, headers))["totals"][1] == {
            "currency": "USD",
            "per_year": 9.99,
            "per_month": 0.83,
            "count": 1,
        }


async def test_the_31st_and_a_leap_day_stay(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async with _client(tmp_path / "subs.db") as (client, _):
        headers, _ = await _setup_owner(client)
        _stand_on(monkeypatch, date(2028, 1, 15))
        item = await _add(client, headers, next_due_on="2028-01-31")
        leap = await _add(client, headers, next_due_on="2028-02-29", frequency="yearly")

        async def dates(what: Any, count: int) -> list[str]:
            found = [what["next_due_on"]]
            for _ in range(count):
                done = await _do(client, headers, what, "skipped", found[-1])
                found.append(done.json()["next_due_on"])
            return found

        assert await dates(item, 3) == ["2028-01-31", "2028-02-29", "2028-03-31", "2028-04-30"]
        # A new amount leaves the days alone. So does the same date sent again with it.
        path = f"{BASE}/{item['id']}"
        changed = await client.patch(path, headers=headers, json={"amount": 5})
        assert changed.json()["next_due_on"] == "2028-04-30"
        done = await _do(client, headers, item, "skipped", "2028-04-30")
        assert done.json()["next_due_on"] == "2028-05-31"
        assert (await dates(leap, 4))[-1] == "2032-02-29"

        # Another period goes on from the next date.
        moved = await client.patch(path, headers=headers, json={"frequency": "weekly"})
        assert moved.json()["next_due_on"] == "2028-05-31"
        done = await _do(client, headers, item, "skipped", "2028-05-31")
        assert done.json()["next_due_on"] == "2028-06-07"
        moved = await client.patch(path, headers=headers, json={"next_due_on": "2028-06-10"})
        done = await _do(client, headers, item, "paid", "2028-06-10")
        assert done.json()["next_due_on"] == "2028-06-17"
        refused = await client.patch(path, headers=headers, json={"next_due_on": "2028-06-10"})
        assert _code(refused) == (409, "SUBSCRIPTION_DAY_PAID")


async def test_the_reminder_follows_the_date(tmp_path: Path) -> None:
    async with _client(tmp_path / "subs.db") as (client, _):
        headers, _ = await _setup_owner(client)
        zone = {"timezone": "Asia/Jakarta", "language": "id"}
        await client.patch("/api/v1/preferences", headers=headers, json=zone)
        item = await _add(client, headers, next_due_on=_day(10), remind_days=1)
        [reminder] = await _reminders(client, headers)
        assert reminder["title"] == "Internet ditagih besok"
        # Nine in the morning in Jakarta.
        assert reminder["remind_at"].startswith(f"{_day(9)}T02:00")

        paid = (await _do(client, headers, item, "paid", _day(10))).json()
        [later] = await _reminders(client, headers)
        before = date.fromisoformat(paid["next_due_on"]) - timedelta(days=1)
        assert later["remind_at"].startswith(f"{before}T02:00")

        path = f"{BASE}/{item['id']}"
        for change, count in (
            ({"is_active": False}, 0),
            ({"is_active": True}, 1),
            ({"remind_days": None}, 0),
            ({"remind_days": 0}, 1),
        ):
            await client.patch(path, headers=headers, json=change)
            assert len(await _reminders(client, headers)) == count, change
        assert (await _reminders(client, headers))[0]["title"] == "Internet ditagih hari ini"
        assert (await client.delete(path, headers=headers)).status_code == 204
        assert await _reminders(client, headers) == []
        # What was paid stays.
        assert len(await _transactions(client, headers)) == 1


async def test_it_asks_only_after_two_months_without_a_mark(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async with _client(tmp_path / "subs.db") as (client, _):
        headers, _ = await _setup_owner(client)
        item = await _add(client, headers)
        today = datetime.now(UTC).date()

        async def asks(days: int) -> bool:
            _stand_on(monkeypatch, today + timedelta(days=days))
            return (await _list(client, headers))["items"][0]["needs_look"]

        assert [await asks(days) for days in (0, 59, 60)] == [False, False, True]
        used = await client.post(f"{BASE}/{item['id']}/used", headers=headers)
        assert used.json()["last_used_on"] == (today + timedelta(days=60)).isoformat()
        assert [await asks(days) for days in (60, 119, 120)] == [False, False, True]
        path = f"{BASE}/{item['id']}"
        await client.patch(path, headers=headers, json={"is_active": False})
        assert not await asks(200)


async def test_limits(tmp_path: Path) -> None:
    async with _client(tmp_path / "subs.db") as (client, _):
        headers, _ = await _setup_owner(client)
        for changes in (
            {"name": " "},
            {"name": "x" * 121},
            {"amount": 0},
            {"amount": True},
            {"interval": 0},
            {"interval": 366},
            {"frequency": "hourly"},
            {"remind_days": 31},
            {"remind_days": -1},
            {"next_due_on": "1000-01-01"},
        ):
            body = {"name": "A", "amount": 1, "next_due_on": _day(), **changes}
            response = await client.post(BASE, headers=headers, json=body)
            assert response.status_code == 422, changes
        body = {"name": "A", "amount": 1, "next_due_on": _day(-400)}
        response = await client.post(BASE, headers=headers, json=body)
        assert _code(response) == (400, "DUE_DATE_TOO_OLD")


@pytest.mark.parametrize("zone", ["Pacific/Kiritimati", "Pacific/Pago_Pago"])
async def test_today_is_the_day_of_the_user(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, zone: str
) -> None:
    class Clock(datetime):
        @classmethod
        def now(cls, tz: Any = None) -> datetime:
            return datetime(2028, 2, 29, 10, 30, tzinfo=UTC).astimezone(tz)

    async with _client(tmp_path / "subs.db") as (client, _):
        headers, _ = await _setup_owner(client)
        await client.patch("/api/v1/preferences", headers=headers, json={"timezone": zone})
        monkeypatch.setattr(subscription_service, "datetime", Clock)
        monkeypatch.setattr(common, "datetime", Clock)
        item = await _add(client, headers, next_due_on="2028-03-10")
        # 14 hours ahead the leap day is over, and 11 behind it has not begun.
        day = {"Pacific/Kiritimati": "2028-03-01", "Pacific/Pago_Pago": "2028-02-28"}[zone]
        assert (await _list(client, headers))["today"] == day
        await _do(client, headers, item, "paid", "2028-03-10")
        assert (await _transactions(client, headers))[0]["occurred_at"].startswith(
            "2028-02-29T10:30"
        )


async def test_another_user_reaches_nothing(tmp_path: Path) -> None:
    async with _client(tmp_path / "subs.db", allow_signup=True) as (client, _):
        headers, _ = await _setup_owner(client)
        item = await _add(client, headers)
        other, _ = await _register_user(client, "other@example.com", "other")
        path = f"{BASE}/{item['id']}"
        due = {"due_on": item["next_due_on"]}
        for response in (
            await client.get(path, headers=other),
            await client.patch(path, headers=other, json={"amount": 1}),
            await client.post(f"{path}/paid", headers=other, json=due),
            await client.post(f"{path}/skipped", headers=other, json=due),
            await client.post(f"{path}/used", headers=other),
            await client.delete(f"{path}/periods/{item['next_due_on']}", headers=other),
            await client.delete(path, headers=other),
        ):
            assert _code(response) == (404, "SUBSCRIPTION_NOT_FOUND")
        adopt = await client.post(f"{BASE}/adopt", headers=other, json={"recurring_id": item["id"]})
        assert _code(adopt) == (404, "RECURRING_NOT_FOUND")
        body = {"name": "A", "amount": 1, "next_due_on": _day(), "id": item["id"]}
        taken = await client.post(BASE, headers=other, json=body)
        assert _code(taken) == (409, "ID_IN_USE")
        assert (await _list(client, other))["items"] == []
        assert (await _list(client, headers))["items"] == [item]
        for who, count in ((headers, 1), (other, 0)):
            found = await client.get("/api/v1/search", headers=who, params={"q": "inter"})
            assert found.json()["subscriptions"]["total"] == count


async def test_the_assistant_keeps_subscriptions(tmp_path: Path) -> None:
    async with _client(tmp_path / "subs.db") as (client, cfg):
        headers, user_id = await _setup_owner(client)
        engine = build_engine(cfg)
        async with build_session_factory(engine)() as db:

            async def call(tool: str, **arguments: Any) -> Any:
                return await dispatch_tool_call(db, user_id, tool_name=tool, arguments=arguments)

            made = await call(
                "create_subscription",
                name="Film",
                amount=60,
                frequency="monthly",
                next_due_on=_day(2),
                remind_days=1,
            )
            assert made.output["executed"], made.output
            assert made.proposal.payload["currency"] == "IDR"
            wanted = {"subscription_id": made.output["result"]["subscription_id"]}
            paid = await call("mark_subscription", **wanted, action="paid")
            assert paid.proposal.payload["subscription_name"] == "Film"
            assert paid.proposal.payload["due_on"] == _day(2)
            assert len(await _transactions(client, headers)) == 1
            await undo_action_proposal(db, user_id, paid.proposal.id)
            assert await _transactions(client, headers) == []

            for action in ("used", "paused"):
                mark = await call("mark_subscription", **wanted, action=action)
                [item] = (await call("list_subscriptions")).output["items"]
                assert (item["last_used_on"] == _day()) == (action == "used")
                assert item["is_active"] == (action == "used")
                await undo_action_proposal(db, user_id, mark.proposal.id)
            [item] = (await call("list_subscriptions")).output["items"]
            assert (item["last_used_on"], item["is_active"], item["next_due_on"]) == (
                None,
                True,
                _day(2),
            )
            missing = await call("mark_subscription", subscription_id="nope", action="paid")
            assert missing.state == "failed"
            await undo_action_proposal(db, user_id, made.proposal.id)
            assert (await call("list_subscriptions")).output["items"] == []
        await engine.dispose()


def test_the_migration_keeps_the_payments(tmp_path: Path) -> None:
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
    run("upgrade", "0019")
    query(
        "INSERT INTO users (id, username, email, password_hash, role, is_active, created_at,"
        f" updated_at) VALUES ('u', 'u', 'u@x.test', 'h', 'owner', 1, {times})",
        "INSERT INTO finance_wallets (id, user_id, name, normalized_name, wallet_type, icon,"
        " color, currency, initial_balance, sort_order, is_default, is_archived, created_at,"
        " updated_at) VALUES ('w', 'u', 'W', 'w', 'cash', 'wallet', '#2563EB', 'IDR', 0, 0, 1,"
        f" 0, {times})",
        "INSERT INTO finance_recurring_transactions (id, user_id, wallet_id, tx_type, amount,"
        " currency, category, description, frequency, interval, start_date, is_active,"
        " created_at, updated_at) VALUES ('s', 'u', 'w', 'expense', 5, 'IDR', 'bills', 'S',"
        f" 'monthly', 1, '2026-12-01', 1, {times})",
        "INSERT INTO finance_transactions (id, user_id, wallet_id, recurring_id,"
        " recurring_occurrence_date, tx_type, amount, currency, category, description,"
        " occurred_at, created_at, updated_at) VALUES ('t', 'u', 'w', 's', '2026-12-01',"
        f" 'expense', 5, 'IDR', 'bills', 'S', '{now}', {times})",
        "INSERT INTO reminders (id, user_id, title, remind_at, status, created_at, updated_at)"
        f" VALUES ('r', 'u', 'R', '{now}', 'scheduled', {times})",
    )
    paid = "SELECT id, recurring_id FROM finance_transactions"
    run("upgrade", "0020")
    assert query(paid) == [("t", "s")]
    assert query("SELECT is_subscription FROM finance_recurring_transactions") == [(0,)]
    query(
        "UPDATE finance_recurring_transactions SET is_subscription = 1, remind_days = 1",
        "UPDATE reminders SET recurring_id = 's'",
    )
    run("downgrade", "0019")
    assert query(paid) == [("t", "s")]
    assert query("SELECT id FROM reminders") == [("r",)]
    run("upgrade", "head")
    assert query("SELECT id, recurring_id FROM reminders") == [("r", None)]
