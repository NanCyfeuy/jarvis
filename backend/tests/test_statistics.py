"""Statistics: two kinds of days side by side, missing days, local days, money, and privacy."""

import re
from datetime import UTC, date, datetime, timedelta
from decimal import Decimal
from pathlib import Path
from typing import Any

import pytest
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.class_schedule import Semester
from app.models.finance import FinanceTransaction, FinanceWallet
from app.models.habit import Habit, HabitCheck
from app.models.health import SleepEntry
from app.models.journal import JournalEntry
from app.models.productivity import Task
from app.models.workout import WorkoutSession
from app.schemas.statistics import ComparisonOut, StatisticsOut
from app.services.statistics import COMPARISONS, LEAST_DAYS, get_statistics, rank_test
from app.services.tools import ASSISTANT_TOOLS, dispatch_tool_call
from tests.test_achievements import _focus, _owner
from tests.test_core_crud import _register_user

URL = "/api/v1/statistics"
# A Wednesday.
NOON = datetime(2026, 12, 30, 12, tzinfo=UTC)
TODAY = NOON.date()
LONG, SHORT = 7 * 60, 7 * 60 - 1


def _ago(days: int) -> date:
    return TODAY - timedelta(days=days)


def _night(user_id: str, day: date, minutes: int) -> SleepEntry:
    return SleepEntry(
        user_id=user_id, day=day, start_time="23:00", end_time="06:00", minutes=minutes
    )


def _mood(user_id: str, day: date, mood: int | None, text: str = "") -> JournalEntry:
    return JournalEntry(user_id=user_id, day=day, mood=mood, text=text)


def _workout(user_id: str, day: date) -> WorkoutSession:
    return WorkoutSession(user_id=user_id, workout_name="Run", day=day)


def _task(user_id: str, done: datetime, **more: Any) -> Task:
    return Task(
        user_id=user_id,
        title="T",
        status="done",
        completed_at=done,
        created_at=datetime(2026, 1, 1, tzinfo=UTC),
        **more,
    )


def _at_noon(day: date) -> datetime:
    return datetime(day.year, day.month, day.day, 12, tzinfo=UTC)


async def _store(db: AsyncSession, rows: list[Any]) -> None:
    db.add_all(rows)
    await db.commit()


def _find(out: StatisticsOut, measure: str, split: str) -> ComparisonOut:
    return next(c for c in out.comparisons if (c.measure, c.split) == (measure, split))


def _sides(item: ComparisonOut) -> tuple[tuple[int, float | None], tuple[int, float | None]]:
    return (item.first.days, item.first.value), (item.second.days, item.second.value)


def test_the_rank_test_against_known_values() -> None:
    # Without ties: U = 25 of 25 pairs, so (25 - 12.5) / sqrt(25 * 11 / 12).
    assert rank_test([6, 7, 8, 9, 10], [1, 2, 3, 4, 5]) == pytest.approx(2.611, abs=0.001)
    assert rank_test([1, 2, 3, 4, 5], [6, 7, 8, 9, 10]) == pytest.approx(-2.611, abs=0.001)
    # With ties: (13.5 - 8) / sqrt(16 / 12 * (9 - 36 / 56)).
    assert rank_test([2, 3, 3, 4], [1, 1, 2, 3]) == pytest.approx(1.648, abs=0.001)
    assert rank_test([3, 3], [3, 3, 3]) == 0


def test_a_very_large_value_counts_as_any_high_one() -> None:
    low = [float(value) for value in range(7)]
    assert rank_test([*low, 9.0], low) == rank_test([*low, 1e9], low)


async def test_without_data_everything_is_missing_and_not_zero(tmp_path: Path) -> None:
    async with _owner(tmp_path / "s.db") as (client, headers, _db, _uid):
        assert (await client.get(URL)).status_code == 401
        response = await client.get(URL, headers=headers)
        assert response.status_code == 200
        out = response.json()
        assert len(out["comparisons"]) == len(COMPARISONS)
        for item in out["comparisons"]:
            for side in ("first", "second"):
                assert item[side] == {"days": 0, "value": None}
            assert item["is_clear"] is False
        assert (await client.get(URL, headers=headers, params={"period": "x"})).status_code == 422


async def test_tasks_after_long_and_short_nights(tmp_path: Path) -> None:
    async with _owner(tmp_path / "s.db") as (_client, _headers, db, uid):
        rows: list[Any] = []
        for back in range(1, 15):
            is_long = back <= 7
            rows.append(_night(uid, _ago(back), LONG if is_long else SHORT))
            # The last short night has no task: that day counts as zero.
            count = 4 if is_long else 0 if back == 14 else 2
            rows += [_task(uid, _at_noon(_ago(back))) for _ in range(count)]
        # None of these count: another kind, a part of a task, a day without a night.
        rows += [_task(uid, _at_noon(_ago(1)), kind="todo"), _task(uid, _at_noon(_ago(20)))]
        await _store(db, rows)
        db.add(_task(uid, _at_noon(_ago(1)), parent_task_id=rows[1].id))
        await db.commit()
        out = await get_statistics(db, uid, "month", now=NOON)
        assert (out.start, out.end, out.today) == (_ago(30), _ago(1), TODAY)
        item = _find(out, "tasks", "sleep")
        assert _sides(item) == ((7, 4.0), (7, round(12 / 7, 2)))
        assert item.is_clear
        assert out.comparisons[0] == item


@pytest.mark.parametrize("missing", ["long", "short"])
async def test_too_few_days_of_one_kind_show_no_number(tmp_path: Path, missing: str) -> None:
    async with _owner(tmp_path / "s.db") as (_client, _headers, db, uid):
        few, many = LEAST_DAYS - 1, LEAST_DAYS + 3
        long_nights = few if missing == "long" else many
        rows: list[Any] = [
            _night(uid, _ago(back + 1), LONG if back < long_nights else SHORT)
            for back in range(few + many)
        ]
        rows += [_mood(uid, _ago(back + 1), 5) for back in range(few + many)]
        await _store(db, rows)
        item = _find(await get_statistics(db, uid, "month", now=NOON), "mood", "sleep")
        counts = (few, many) if missing == "long" else (many, few)
        assert _sides(item) == ((counts[0], None), (counts[1], None))
        assert not item.is_clear


async def test_today_is_not_over_and_does_not_count(tmp_path: Path) -> None:
    async with _owner(tmp_path / "s.db") as (_client, _headers, db, uid):
        await _store(
            db,
            [
                row
                for back in (0, 1, 29, 30, 31)
                for row in (_mood(uid, _ago(back), 5), _night(uid, _ago(back), LONG))
            ],
        )
        item = _find(await get_statistics(db, uid, "month", now=NOON), "mood", "sleep")
        assert item.first.days == 3
        year = _find(await get_statistics(db, uid, "year", now=NOON), "mood", "sleep")
        assert year.first.days == 4


async def test_only_the_mood_of_the_journal_counts(tmp_path: Path) -> None:
    async with _owner(tmp_path / "s.db") as (_client, _headers, db, uid):
        rows: list[Any] = [_workout(uid, _ago(back)) for back in range(1, 9)]
        # Two workouts of one day are one day.
        rows.append(_workout(uid, _ago(1)))
        rows += [_mood(uid, _ago(back), 4 if back < 7 else 3) for back in range(1, 9)]
        rows += [_mood(uid, _ago(back), 2) for back in range(9, 20)]
        # A day with only a text has no mood.
        rows.append(_mood(uid, _ago(25), None, "secret"))
        await _store(db, rows)
        out = await get_statistics(db, uid, "month", now=NOON)
        # Before the first workout nobody knows whether there was one.
        assert _sides(_find(out, "mood", "workout")) == ((8, None), (0, None))
        await _store(db, [_workout(uid, _ago(26))])
        out = await get_statistics(db, uid, "month", now=NOON)
        item = _find(out, "mood", "workout")
        assert _sides(item) == ((8, 75.0), (11, 0.0))
        assert item.is_clear
        assert "secret" not in out.model_dump_json()


async def test_the_night_after_a_workout_is_compared(tmp_path: Path) -> None:
    async with _owner(tmp_path / "s.db") as (_client, _headers, db, uid):
        rows: list[Any] = [_workout(uid, _ago(back)) for back in range(1, 15, 2)]
        # The night that ended today followed the workout of yesterday.
        rows += [_night(uid, _ago(back), 480 if back % 2 == 0 else 420) for back in range(14)]
        await _store(db, rows)
        await _store(db, [_workout(uid, _ago(40))])
        item = _find(await get_statistics(db, uid, "month", now=NOON), "sleep", "workout")
        assert _sides(item) == ((7, 480.0), (7, 420.0))


async def _wallet(db: AsyncSession, uid: str, currency: str = "IDR", **more: Any) -> FinanceWallet:
    wallet = FinanceWallet(
        user_id=uid, name=currency, normalized_name=currency, currency=currency, **more
    )
    db.add(wallet)
    await db.commit()
    return wallet


async def test_spending_follows_the_finance_page(tmp_path: Path) -> None:
    async with _owner(tmp_path / "s.db") as (client, headers, db, uid):
        wallet = await _wallet(db, uid, is_default=True)
        dollars = await _wallet(db, uid, "USD")

        def pay(day: date, amount: int, **more: Any) -> FinanceTransaction:
            return FinanceTransaction(
                user_id=uid,
                **{
                    "wallet_id": wallet.id,
                    "tx_type": "expense",
                    "amount": Decimal(amount),
                    "currency": "IDR",
                    "category": "food",
                    "description": "Lunch",
                    "occurred_at": _at_noon(day),
                    **more,
                },
            )

        weekend = [_ago(back) for back in range(1, 31) if _ago(back).isoweekday() >= 6]
        week = [_ago(back) for back in range(1, 31) if _ago(back).isoweekday() < 6]
        assert len(weekend) == 8
        rows = [pay(day, 48_000) for day in weekend] + [pay(day, 13_500) for day in week[:9]]
        # Two of one day belong together.
        rows += [pay(day, 13_500) for day in week[:9]]
        # The rent does not decide what a usual day costs.
        rows[8].amount = Decimal(2_000_000)
        # A loan, an income and another currency are not spending: these days stay without data.
        rows += [
            pay(week[10], 900_000, is_loan=True),
            pay(week[11], 900_000, tx_type="income"),
            pay(week[12], 9, wallet_id=dollars.id, currency="USD"),
        ]
        await _store(db, rows)
        out = await get_statistics(db, uid, "month", now=NOON)
        item = _find(out, "spending", "weekend")
        assert out.currency == "IDR"
        assert _sides(item) == ((8, 48_000.0), (9, 27_000.0))
        assert item.is_clear
        stats = await client.get(
            "/api/v1/finance/stats",
            headers=headers,
            params={"start_date": str(out.start), "end_date": str(out.end)},
        )
        assert stats.json()["total_expense"] == float(sum(row.amount for row in rows[:26]))


async def test_habits_and_focus_by_night(tmp_path: Path) -> None:
    async with _owner(tmp_path / "s.db") as (_client, _headers, db, uid):
        habits = [
            Habit(user_id=uid, name=name, weekdays=[1, 2, 3, 4, 5, 6, 7], start_date=start)
            for name, start in (("A", _ago(60)), ("B", _ago(60)), ("Later", TODAY))
        ]
        await _store(db, habits)
        rows: list[Any] = []
        for back in range(1, 15):
            is_long = back <= 7
            rows.append(_night(uid, _ago(back), LONG if is_long else SHORT))
            rows += [
                HabitCheck(habit_id=habit.id, day=_ago(back)) for habit in habits[: 1 + is_long]
            ]
            if is_long:
                rows += [
                    _focus(uid, 25, _at_noon(_ago(back))),
                    _focus(uid, 15, _at_noon(_ago(back))),
                ]
        rows += [
            _focus(uid, 5, _at_noon(_ago(2)), kind="break"),
            _focus(uid, 50, _at_noon(_ago(2)), paused_at=_at_noon(_ago(2))),
            _focus(uid, 25, _at_noon(_ago(11))),
        ]
        await _store(db, rows)
        out = await get_statistics(db, uid, "month", now=NOON)
        assert _sides(_find(out, "habits", "sleep")) == ((7, 100.0), (7, 50.0))
        # The focus began eleven days ago, so the days before it are missing.
        assert _sides(_find(out, "focus", "sleep")) == ((7, None), (4, None))
        await _store(db, [_focus(uid, 45, _at_noon(_ago(14)))])
        out = await get_statistics(db, uid, "month", now=NOON)
        assert _sides(_find(out, "focus", "sleep")) == ((7, 40.0), (7, 10.0))


async def test_no_difference_is_not_called_one(tmp_path: Path) -> None:
    async with _owner(tmp_path / "s.db") as (_client, _headers, db, uid):
        rows: list[Any] = []
        for back in range(1, 21):
            rows.append(_night(uid, _ago(back), LONG if back % 2 else SHORT))
            rows.append(_mood(uid, _ago(back), 5 if back % 4 < 2 else 1))
        await _store(db, rows)
        item = _find(await get_statistics(db, uid, "month", now=NOON), "mood", "sleep")
        assert item.first.value == item.second.value == 50.0
        assert not item.is_clear


@pytest.mark.parametrize(
    ("zone", "moment", "day"),
    [
        # The last minute of a day and the first one of the next, also around a clock change:
        # in Berlin the day of 25 October 2026 has 25 hours.
        ("Asia/Makassar", "2026-12-20T15:59:00", "2026-12-20"),
        ("Asia/Makassar", "2026-12-20T16:00:00", "2026-12-21"),
        ("Europe/Berlin", "2026-10-24T22:00:00", "2026-10-25"),
        ("Europe/Berlin", "2026-10-25T22:59:00", "2026-10-25"),
        ("Europe/Berlin", "2026-10-25T23:00:00", "2026-10-26"),
    ],
)
async def test_a_task_belongs_to_the_local_day(
    tmp_path: Path, zone: str, moment: str, day: str
) -> None:
    async with _owner(tmp_path / "s.db", zone) as (_client, _headers, db, uid):
        done = datetime.fromisoformat(moment).replace(tzinfo=UTC)
        own = date.fromisoformat(day)
        first = [own - timedelta(days=ahead) for ahead in range(1, 8)]
        rows: list[Any] = [_night(uid, own, LONG)]
        rows += [_night(uid, other, LONG) for other in first[:6]]
        rows += [_night(uid, own - timedelta(days=ahead), SHORT) for ahead in range(8, 15)]
        await _store(db, [*rows, *(_task(uid, done) for _ in range(7))])
        now = datetime.combine(own + timedelta(days=2), NOON.time(), UTC)
        out = await get_statistics(db, uid, "month", now=now)
        assert _sides(_find(out, "tasks", "sleep")) == ((7, 1.0), (7, 0.0))


async def test_the_period_ends_with_the_local_yesterday(tmp_path: Path) -> None:
    async with _owner(tmp_path / "s.db", "Asia/Makassar") as (_client, _headers, db, uid):
        for moment, end in (("15:59", date(2026, 12, 29)), ("16:00", date(2026, 12, 30))):
            now = datetime.fromisoformat(f"2026-12-30T{moment}:00+00:00")
            assert (await get_statistics(db, uid, "month", now=now)).end == end


async def test_the_semester(tmp_path: Path) -> None:
    async with _owner(tmp_path / "s.db") as (client, headers, db, uid):
        out = await get_statistics(db, uid, "semester", now=NOON)
        assert (out.start, out.semester, out.comparisons) == (None, None, [])
        semester = Semester(user_id=uid, name="Semester 5", start_day=TODAY, end_day=_ago(-90))
        await _store(db, [semester])
        # It starts today, so there is no whole day yet.
        out = await get_statistics(db, uid, "semester", now=NOON)
        assert (out.start, out.semester, out.comparisons) == (None, "Semester 5", [])
        semester.start_day = _ago(50)
        await db.commit()
        out = await get_statistics(db, uid, "semester", now=NOON)
        assert (out.start, out.end) == (_ago(50), _ago(1))
        semester.start_day, semester.end_day = _ago(900), _ago(5)
        await db.commit()
        # The spending of more than a year has no days.
        out = await get_statistics(db, uid, "semester", now=NOON)
        assert (out.start, out.end) == (_ago(369), _ago(5))
        response = await client.get(URL, headers=headers, params={"period": "semester"})
        assert response.json()["semester"] == "Semester 5"


async def _fill(db: AsyncSession, uid: str, today: date) -> None:
    rows: list[Any] = []
    for back in range(1, 21):
        day = today - timedelta(days=back)
        rows.append(_night(uid, day, LONG if back % 2 else SHORT))
        rows.append(_mood(uid, day, 5 if back % 2 else 1, "secret"))
    await _store(db, rows)
    habit = Habit(
        user_id=uid,
        name="Read",
        weekdays=[1, 2, 3, 4, 5, 6, 7],
        start_date=today - timedelta(days=30),
    )
    await _store(db, [habit])


async def test_another_user_reaches_nothing(tmp_path: Path) -> None:
    async with _owner(tmp_path / "s.db") as (client, headers, db, uid):
        other, _ = await _register_user(client, "two@example.com", "two")
        await _fill(db, uid, datetime.now(UTC).date())
        own = (await client.get(URL, headers=headers)).json()["comparisons"]
        assert sum(item["first"]["days"] for item in own)
        theirs = (await client.get(URL, headers=other)).json()["comparisons"]
        assert not sum(item["first"]["days"] + item["second"]["days"] for item in theirs)


async def test_the_assistant_gets_only_what_is_shared(tmp_path: Path) -> None:
    async with _owner(tmp_path / "s.db") as (_client, _headers, db, uid):
        await _fill(db, uid, datetime.now(UTC).date())

        async def measures(**more: Any) -> set[str]:
            result = await dispatch_tool_call(
                db, uid, tool_name="get_statistics", arguments={"period": "month"}, **more
            )
            assert result.state == "completed"
            assert "secret" not in str(result.output)
            for item in result.output["comparisons"]:
                assert min(item["first"]["days"], item["second"]["days"]) >= LEAST_DAYS
            return {item["measure"] for item in result.output["comparisons"]}

        assert await measures() == set()
        assert await measures(is_journal_open=True) == {"mood"}
        habit = await _shared_habit(db, uid)
        assert await measures() == {"habits"}
        habit.share_with_ai = False
        await db.commit()
        assert await measures() == set()
        wrong = await dispatch_tool_call(
            db, uid, tool_name="get_statistics", arguments={"period": "century"}
        )
        assert wrong.state == "failed"


async def _shared_habit(db: AsyncSession, uid: str) -> Habit:
    habit = (await db.scalars(select(Habit).where(Habit.user_id == uid))).one()
    habit.share_with_ai = True
    await db.commit()
    return habit


def test_the_tool_is_told_not_to_claim_a_cause() -> None:
    tool = next(tool for tool in ASSISTANT_TOOLS if tool["name"] == "get_statistics")
    assert not re.search(r"\b(because|cause[sd]?|leads? to)\b", tool["description"])
