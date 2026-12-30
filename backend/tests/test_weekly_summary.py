from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from datetime import UTC, date, datetime
from decimal import Decimal
from pathlib import Path

import pytest
from sqlalchemy import update
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.database import build_engine, build_session_factory
from app.models.finance import FinanceTransaction, FinanceTransfer, FinanceWallet
from app.models.habit import Habit, HabitCheck
from app.models.productivity import Task
from app.models.user import UserPreference
from app.models.workout import Workout, WorkoutSession
from app.services.weekly_summary import get_weekly_summary
from tests.test_core_crud import _make_client, _register_user, _setup_owner

URL = "/api/v1/weekly-summary"

# The week from Monday 9 to Sunday 15 March 2026, seen on its Thursday.
MONDAY = date(2026, 3, 9)
THURSDAY = datetime(2026, 3, 12, 5, tzinfo=UTC)
LONG_AGO = datetime(2026, 1, 1, tzinfo=UTC)


def _at(day: int, hour: int = 5, month: int = 3) -> datetime:
    return datetime(2026, month, day, hour, tzinfo=UTC)


@asynccontextmanager
async def _owner(tmp_path: Path) -> AsyncIterator[tuple[AsyncSession, str]]:
    """A session of an owner in Jakarta, which is seven hours ahead of UTC."""
    async for client, settings in _make_client(tmp_path / "week.db"):
        _, user_id = await _setup_owner(client)
        engine = build_engine(settings)
        try:
            async with build_session_factory(engine)() as db:
                await db.execute(
                    update(UserPreference)
                    .where(UserPreference.user_id == user_id)
                    .values(timezone="Asia/Jakarta")
                )
                yield db, user_id
        finally:
            await engine.dispose()


async def test_a_new_user_gets_an_empty_week(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "week.db"):
        assert (await client.get(URL)).status_code == 401
        headers, _ = await _setup_owner(client)
        week = (await client.get(URL, headers=headers)).json()
        start = date.fromisoformat(week["start"])
        assert start.isoweekday() == 1
        assert (date.fromisoformat(week["end"]) - start).days == 6
        assert start <= date.fromisoformat(week["today"]) <= date.fromisoformat(week["end"])
        parts = ("tasks", "workouts", "habits", "expenses")
        assert [week[part] for part in parts] == [None] * 4
        assert week["next_week"] == []

        earlier = await client.get(URL, params={"week": "2026-03-11"}, headers=headers)
        assert (earlier.json()["start"], earlier.json()["end"]) == ("2026-03-09", "2026-03-15")


@pytest.mark.parametrize(
    ("week", "status"),
    [("1999-12-31", 400), ("0001-01-01", 400), ("9999-12-31", 400), ("soon", 422)],
)
async def test_the_week_is_checked(tmp_path: Path, week: str, status: int) -> None:
    async for client, _ in _make_client(tmp_path / "week.db"):
        headers, _ = await _setup_owner(client)
        resp = await client.get(URL, params={"week": week}, headers=headers)
        assert resp.status_code == status
        if status == 400:
            assert resp.json()["error"]["code"] == "WEEK_OUT_OF_RANGE"


async def test_another_user_sees_nothing_of_it(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "week.db", allow_signup=True):
        headers, _ = await _setup_owner(client)
        other, _ = await _register_user(client, "two@example.com", "two")
        task = await client.post("/api/v1/tasks", json={"title": "Essay"}, headers=headers)
        url = f"/api/v1/tasks/{task.json()['id']}"
        done = await client.patch(url, json={"status": "done"}, headers=headers)
        assert done.status_code == 200
        assert (await client.get(URL, headers=headers)).json()["tasks"]["done"] == 1
        assert (await client.get(URL, headers=other)).json()["tasks"] is None


async def test_tasks_count_in_the_week_of_the_user(tmp_path: Path) -> None:
    async with _owner(tmp_path) as (db, user_id):

        def task(title: str, **fields: object) -> Task:
            item = Task(user_id=user_id, title=title, **fields)
            db.add(item)
            return item

        def done(title: str, moment: datetime, **fields: object) -> Task:
            item = task(title, status="done", **fields)
            item.completed_at = moment
            return item

        # Monday starts at 17:00 UTC of Sunday.
        done("Just before", _at(8, 16))
        parent = done("First hour", _at(8, 17))
        done("Last hour", _at(15, 16))
        done("Just after", _at(15, 17))
        done("Errand", _at(10), kind="todo")
        await db.flush()
        done("Step", _at(10), parent_task_id=parent.id)
        task("Essay", due_at=_at(20))
        task("Report", due_at=_at(15, 17))
        task("This week", due_at=_at(14))
        task("Later", due_at=_at(22, 17))
        task("Dropped", due_at=_at(18), status="archived")
        done("Handed in", _at(1), due_at=_at(18))
        await db.flush()

        week = await get_weekly_summary(db, user_id, now=THURSDAY)
        assert week.tasks is not None
        assert (week.tasks.done, week.tasks.due_next) == (2, 2)
        assert [(item.title, item.day) for item in week.next_week] == [
            ("Report", date(2026, 3, 16)),
            ("Essay", date(2026, 3, 20)),
        ]

        # On the last day of the week after, its deadlines still matter. Then no more.
        week = await get_weekly_summary(db, user_id, MONDAY, now=_at(22))
        assert len(week.next_week) == 2
        week = await get_weekly_summary(db, user_id, MONDAY, now=_at(23))
        assert week.tasks is not None
        assert (week.tasks.done, week.tasks.due_next, week.next_week) == (2, None, [])


async def test_workouts_are_compared_with_the_plan(tmp_path: Path) -> None:
    async with _owner(tmp_path) as (db, user_id):

        def workout(name: str, position: int, **fields: object) -> Workout:
            item = Workout(
                user_id=user_id, name=name, position=position, **{"created_at": LONG_AGO, **fields}
            )
            db.add(item)
            return item

        push = workout("Push", 0, weekdays=[1, 5])
        pull = workout("Pull", 1, weekdays=[2])
        workout("Legs", 2, weekdays=[3])
        free = workout("Swim", 3, weekdays=[])
        # Planned from Friday on, though it is made for every day.
        workout("Core", 4, weekdays=[1, 2, 3, 4, 5, 6, 7], created_at=_at(12, 18))
        await db.flush()
        for item, day in [(push, 9), (pull, 11), (free, 10), (free, 12), (push, 8)]:
            db.add(
                WorkoutSession(
                    user_id=user_id,
                    workout_id=item.id,
                    workout_name=item.name,
                    day=date(2026, 3, day),
                )
            )
        await db.flush()

        week = await get_weekly_summary(db, user_id, now=THURSDAY)
        assert week.workouts is not None
        # Pull was done a day late, and the second Push and Core can still be done.
        assert week.workouts.model_dump() == {
            "done": 2,
            "planned": 7,
            "extra": 2,
            "missed": ["Legs"],
        }
        week = await get_weekly_summary(db, user_id, MONDAY, now=_at(16))
        assert week.workouts is not None
        assert week.workouts.missed == ["Push", "Legs", "Core"]


async def test_a_deleted_workout_still_counts(tmp_path: Path) -> None:
    async with _owner(tmp_path) as (db, user_id):
        db.add(WorkoutSession(user_id=user_id, workout_name="Old", day=date(2026, 3, 10)))
        await db.flush()
        week = await get_weekly_summary(db, user_id, now=THURSDAY)
        assert week.workouts is not None
        assert (week.workouts.done, week.workouts.planned, week.workouts.extra) == (0, 0, 1)
        assert (await get_weekly_summary(db, user_id, date(2026, 3, 2), now=THURSDAY)).workouts is (
            None
        )


async def test_habits_count_only_the_days_on_which_they_were_due(tmp_path: Path) -> None:
    async with _owner(tmp_path) as (db, user_id):

        async def habit(name: str, start: date, weekdays: list[int], done: list[int]) -> None:
            item = Habit(user_id=user_id, name=name, start_date=start, weekdays=weekdays)
            db.add(item)
            await db.flush()
            for day in done:
                db.add(HabitCheck(habit_id=item.id, day=date(2026, 3, day)))

        every_day = [1, 2, 3, 4, 5, 6, 7]
        # Three days are over, and today is not done yet: 2 of 3.
        await habit("Water", date(2026, 1, 1), every_day, [9, 10])
        # Due on Monday and Wednesday. The day it was done besides does not count: 2 of 2.
        await habit("Run", date(2026, 1, 1), [1, 3], [9, 10, 11])
        # Exists since Wednesday, and today is done: 2 of 2.
        await habit("Read", date(2026, 3, 11), every_day, [11, 12])
        # Starts after the week.
        await habit("Later", date(2026, 3, 16), every_day, [])
        await db.flush()

        week = await get_weekly_summary(db, user_id, now=THURSDAY)
        assert week.habits is not None
        assert (week.habits.percent, week.habits.best) == (86, "Run")

        # Water 2 of 7, Run 2 of 2, Read 2 of 5.
        week = await get_weekly_summary(db, user_id, MONDAY, now=_at(20))
        assert week.habits is not None
        assert (week.habits.percent, week.habits.best) == (43, "Run")

        # Nothing was done in the week before, by the two habits that existed.
        week = await get_weekly_summary(db, user_id, date(2026, 3, 2), now=THURSDAY)
        assert week.habits is not None
        assert (week.habits.percent, week.habits.best) == (0, None)
        # Before any habit existed.
        week = await get_weekly_summary(db, user_id, date(2025, 12, 1), now=THURSDAY)
        assert week.habits is None


async def test_expenses_leave_out_income_and_transfers(tmp_path: Path) -> None:
    async with _owner(tmp_path) as (db, user_id):
        cash, bank = (
            FinanceWallet(user_id=user_id, name=name, normalized_name=name.lower())
            for name in ("Cash", "Bank")
        )
        db.add_all([cash, bank])
        await db.flush()

        def pay(amount: int, moment: datetime, category: str = "food", kind: str = "expense"):
            db.add(
                FinanceTransaction(
                    user_id=user_id,
                    wallet_id=cash.id,
                    tx_type=kind,
                    amount=Decimal(amount),
                    category=category,
                    description="Sample",
                    occurred_at=moment,
                )
            )

        pay(100, _at(8, 16))
        pay(30_000, _at(8, 17))
        pay(45_000, _at(11), "transport")
        pay(20_000, _at(15, 16))
        pay(900_000, _at(10), "salary", "income")
        db.add(
            FinanceTransfer(
                user_id=user_id,
                from_wallet_id=cash.id,
                to_wallet_id=bank.id,
                amount=Decimal(500_000),
                currency="IDR",
                occurred_at=_at(10),
            )
        )
        await db.flush()

        week = await get_weekly_summary(db, user_id, MONDAY, now=_at(16))
        assert week.expenses is not None
        assert (week.expenses.currency, week.expenses.total) == ("IDR", 95_000)
        assert week.expenses.days == [30_000, 0, 45_000, 0, 0, 0, 20_000]
        assert week.expenses.top_category.category == "food"
        assert week.expenses.top_category.total == 50_000
        # Only income: there is nothing to tell about expenses.
        week = await get_weekly_summary(db, user_id, now=_at(16))
        assert week.expenses is None
