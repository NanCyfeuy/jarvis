"""Achievements: points from the stored data, the week, badges that stay, privacy of habits."""

import sqlite3
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from datetime import UTC, date, datetime, timedelta
from decimal import Decimal
from pathlib import Path
from typing import Any

import pytest
from cryptography.fernet import Fernet
from httpx import AsyncClient
from sqlalchemy import delete, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.database import build_engine, build_session_factory
from app.models.achievement import EarnedBadge
from app.models.finance import (
    FinanceGoal,
    FinanceTransaction,
    FinanceTransfer,
    FinanceWallet,
)
from app.models.focus import FocusSession
from app.models.grade import CourseGrade
from app.models.habit import Habit, HabitCheck
from app.models.productivity import Task
from app.models.workout import WorkoutSession
from app.schemas.achievement import AchievementsOut
from app.services.achievement import BADGES, POINTS, get_achievements, level_of, level_start
from app.services.backup import create_backup, stage_restore
from app.services.tools import dispatch_tool_call
from tests.conftest import TEST_POSTGRES_URL
from tests.test_backup import _MIGRATIONS, _PASSWORD
from tests.test_core_crud import _make_client, _register_user, _setup_owner
from tests.test_finance_wallet_budgets import _run_alembic

URL = "/api/v1/achievements"
# A Wednesday.
NOON = datetime(2026, 12, 30, 12, tzinfo=UTC)
TODAY = NOON.date()
EVERY_DAY = [1, 2, 3, 4, 5, 6, 7]


@asynccontextmanager
async def _owner(
    path: Path, timezone: str = "UTC"
) -> AsyncIterator[tuple[AsyncClient, dict[str, str], AsyncSession, str]]:
    async for client, settings in _make_client(path, allow_signup=True):
        headers, user_id = await _setup_owner(client)
        await client.patch("/api/v1/preferences", json={"timezone": timezone}, headers=headers)
        engine = build_engine(settings)
        try:
            async with build_session_factory(engine)() as db:
                yield client, headers, db, user_id
        finally:
            await engine.dispose()


def _task(user_id: str, due: datetime | None, done: datetime | None, **more: Any) -> Task:
    task = Task(user_id=user_id, title="T", due_at=due, status="done" if done else "todo", **more)
    task.completed_at = done
    return task


def _focus(user_id: str, minutes: int, start: datetime, **more: Any) -> FocusSession:
    return FocusSession(
        user_id=user_id,
        round=1,
        planned_minutes=minutes,
        minutes=minutes,
        started_at=start,
        ends_at=start + timedelta(minutes=minutes),
        **{"kind": "focus", **more},
    )


async def _habit(
    db: AsyncSession, user_id: str, *done: date, weekdays: list[int] | None = None, **more: Any
) -> Habit:
    habit = Habit(
        user_id=user_id,
        name="Read",
        weekdays=weekdays or EVERY_DAY,
        start_date=more.pop("start", date(2026, 12, 1)),
        **more,
    )
    db.add(habit)
    await db.flush()
    db.add_all(HabitCheck(habit_id=habit.id, day=day) for day in done)
    await db.commit()
    return habit


def _counts(out: AchievementsOut) -> dict[str, int]:
    return {item.kind: item.week_count for item in out.points_by_kind if item.week_count}


def _earned(out: AchievementsOut) -> dict[str, date]:
    return {badge.key: badge.earned_on for badge in out.badges if badge.earned_on}


def test_levels_take_more_and_more_points() -> None:
    assert [level_start(level) for level in range(1, 9)] == [0, 50, 150, 300, 500, 750, 1050, 1400]
    assert [level_of(points) for points in (0, 49, 50, 149, 150, 1399, 1400)] == [
        1,
        1,
        2,
        2,
        3,
        7,
        8,
    ]


def test_the_table_of_badges_is_sound() -> None:
    keys = [badge.key for badge in BADGES]
    assert len(set(keys)) == len(keys)
    assert all(len(key) <= 40 for key in keys)
    assert all(badge.goal > 0 for badge in BADGES)
    # Nothing is given for spending, weight, mood or sleep.
    assert set(POINTS) == {"tasks", "habit_days", "workouts", "focus_hours", "goals"}


async def test_without_data_there_is_a_first_level(tmp_path: Path) -> None:
    async with _owner(tmp_path / "a.db") as (client, headers, _db, _uid):
        assert (await client.get(URL)).status_code == 401
        out = (await client.get(URL, headers=headers)).json()
        assert (out["points"], out["level"], out["level_points"]) == (0, 1, 0)
        assert (out["next_level_points"], out["week_points"]) == (50, 0)
        assert {item["kind"]: item["each"] for item in out["points_by_kind"]} == POINTS
        assert len(out["badges"]) == len(BADGES)
        assert all(badge["earned_on"] is None for badge in out["badges"])


async def test_a_task_counts_when_it_was_done_by_its_deadline(tmp_path: Path) -> None:
    async with _owner(tmp_path / "a.db") as (_client, _headers, db, uid):
        hour = timedelta(hours=1)
        parent = _task(uid, NOON, NOON)
        db.add(parent)
        await db.flush()
        db.add_all(
            [
                _task(uid, NOON, NOON - timedelta(days=9)),
                _task(uid, NOON, NOON + timedelta(seconds=1)),
                _task(uid, None, NOON - hour),
                _task(uid, NOON + hour, None),
                _task(uid, NOON, NOON - hour, kind="todo"),
                _task(uid, NOON, NOON - hour, parent_task_id=parent.id),
            ]
        )
        await db.commit()
        out = await get_achievements(db, uid, now=NOON)
        assert out.points == 30
        assert _counts(out) == {"tasks": 1}
        assert _earned(out) == {"tasks_1": TODAY - timedelta(days=9)}

        # Open again: the points are gone, the badge is not.
        for task in (await db.execute(select(Task))).scalars():
            task.status = "todo"
        await db.commit()
        out = await get_achievements(db, uid, now=NOON)
        assert (out.points, out.level) == (0, 1)
        assert _earned(out) == {"tasks_1": TODAY - timedelta(days=9)}
        assert out.badges[0].progress == 0


async def test_done_and_undone_over_the_api_counts_once(tmp_path: Path) -> None:
    async with _owner(tmp_path / "a.db") as (client, headers, _db, _uid):
        due = (datetime.now(UTC) + timedelta(days=1)).isoformat()
        made = await client.post(
            "/api/v1/tasks", headers=headers, json={"title": "T", "due_at": due}
        )
        task = f"/api/v1/tasks/{made.json()['id']}"
        seen = []
        for state in ("done", "todo", "done", "done"):
            assert (
                await client.patch(task, headers=headers, json={"status": state})
            ).status_code == 200
            seen.append((await client.get(URL, headers=headers)).json()["points"])
        assert seen == [15, 0, 15, 15]


async def test_a_habit_day_is_complete_when_all_that_was_due_was_done(tmp_path: Path) -> None:
    async with _owner(tmp_path / "a.db") as (_client, _headers, db, uid):
        days = [TODAY - timedelta(days=ago) for ago in range(10)]
        await _habit(db, uid, *days[1:8])
        # On Mondays only, and since the last one: missed then.
        await _habit(db, uid, weekdays=[1], start=days[2])
        out = await get_achievements(db, uid, now=NOON)
        # Today is still open, and Monday was not complete.
        assert _counts(out) == {"habit_days": 1}
        assert out.points == 60
        # A run of seven days of one habit, whatever the other habit did.
        assert _earned(out) == {"streak_7": days[1]}

        # A break takes nothing away.
        later = await get_achievements(db, uid, now=NOON + timedelta(days=60))
        assert (later.points, later.week_points) == (60, 0)
        assert _earned(later) == _earned(out)


async def test_a_streak_jumps_over_days_that_are_not_due(tmp_path: Path) -> None:
    async with _owner(tmp_path / "a.db") as (_client, _headers, db, uid):
        monday = TODAY - timedelta(days=TODAY.weekday())
        # Mondays, seven in a row but for a gap before the last three.
        weeks = [0, 1, 2, 4, 5, 6, 7]
        done = [monday - timedelta(weeks=ago) for ago in weeks]
        await _habit(db, uid, *done, weekdays=[1], start=done[-1])
        streak = next(b for b in (await get_achievements(db, uid, now=NOON)).badges[1:2])
        assert (streak.key, streak.progress, streak.earned_on) == ("streak_7", 4, None)


async def test_workouts_focus_and_goals(tmp_path: Path) -> None:
    async with _owner(tmp_path / "a.db") as (_client, _headers, db, uid):
        week_ago = NOON - timedelta(days=7)
        db.add_all(
            [
                WorkoutSession(user_id=uid, workout_name="Legs", day=TODAY),
                WorkoutSession(user_id=uid, workout_name="Arms", day=TODAY - timedelta(days=9)),
                # 50 minutes, then 25: the first hour is full in this week.
                _focus(uid, 50, week_ago),
                _focus(uid, 25, NOON - timedelta(hours=3)),
                # None of these is focus that is over.
                _focus(uid, 90, NOON - timedelta(hours=1)),
                _focus(uid, 90, NOON - timedelta(hours=9), kind="break"),
                _focus(uid, 90, NOON - timedelta(hours=9), paused_at=NOON),
                *(
                    FinanceGoal(
                        user_id=uid,
                        name="G",
                        target_amount=Decimal(target),
                        current_amount=Decimal(current),
                        status=status,
                        updated_at=week_ago,
                    )
                    # Finished by hand does not mean that it was reached.
                    for target, current, status in (
                        (100, 100, "completed"),
                        (100, 99, "active"),
                        (100, 0, "completed"),
                    )
                ),
            ]
        )
        await db.commit()
        out = await get_achievements(db, uid, now=NOON)
        assert _counts(out) == {"workouts": 1, "focus_hours": 1}
        assert (out.points, out.week_points) == (40 + 10 + 100, 30)
        assert (out.level, out.level_points, out.next_level_points) == (3, 150, 300)
        assert _earned(out) == {"goals_1": week_ago.date()}


async def test_the_target_of_a_wallet_counts_from_the_day_it_was_reached(tmp_path: Path) -> None:
    async with _owner(tmp_path / "a.db", "Asia/Makassar") as (_client, _headers, db, uid):

        def wallet(name: str, start: int, target: int | None) -> FinanceWallet:
            return FinanceWallet(
                user_id=uid,
                name=name,
                normalized_name=name,
                initial_balance=Decimal(start),
                target_amount=None if target is None else Decimal(target),
            )

        async def goals() -> tuple[int, int, date | None]:
            out = await get_achievements(db, uid, now=NOON)
            badge = next(badge for badge in out.badges if badge.key == "goals_1")
            return out.points, _counts(out).get("goals", 0), badge.earned_on

        laptop, full, cash = (
            wallet("laptop", 10, 100),
            wallet("full", 100, 100),
            wallet("c", 0, None),
        )
        db.add_all([laptop, full, cash])
        await db.flush()

        def money(kind: str, amount: int, moment: datetime, to: FinanceWallet) -> None:
            db.add(
                FinanceTransaction(
                    user_id=uid,
                    wallet_id=to.id,
                    tx_type=kind,
                    amount=Decimal(amount),
                    category="other",
                    description="M",
                    occurred_at=moment,
                )
            )

        # In the wallet for an hour only, and money that has yet to come.
        money("income", 95, NOON - timedelta(days=20), laptop)
        money("expense", 60, NOON - timedelta(days=20, hours=-1), laptop)
        money("income", 500, NOON + timedelta(days=1), laptop)
        money("income", 500, NOON - timedelta(days=20), cash)
        # It was full from the start: nobody knows since when.
        money("income", 5, NOON - timedelta(days=3), full)
        await db.commit()
        assert await goals() == (0, 0, None)

        # 28 December in Makassar, the first day of the week.
        moment = datetime(2026, 12, 27, 17, tzinfo=UTC)
        db.add(
            FinanceTransfer(
                user_id=uid,
                from_wallet_id=cash.id,
                to_wallet_id=laptop.id,
                amount=Decimal(55),
                occurred_at=moment,
            )
        )
        await db.commit()
        assert await goals() == (100, 1, date(2026, 12, 28))
        # The laptop is bought. What was saved stays saved.
        money("expense", 100, NOON - timedelta(hours=1), laptop)
        await db.commit()
        assert await goals() == (100, 1, date(2026, 12, 28))
        # Without the target there is nothing to reach.
        laptop.target_amount = None
        await db.commit()
        assert await goals() == (0, 0, date(2026, 12, 28))


async def test_the_week_begins_at_midnight_in_the_zone_of_the_user(tmp_path: Path) -> None:
    async with _owner(tmp_path / "a.db", "Asia/Makassar") as (_client, _headers, db, uid):
        # Monday 28 December 00:00 in Makassar.
        midnight = datetime(2026, 12, 27, 16, tzinfo=UTC)
        db.add_all(
            [
                _task(uid, NOON, midnight - timedelta(minutes=1)),
                _task(uid, NOON, midnight),
            ]
        )
        await db.commit()
        out = await get_achievements(db, uid, now=midnight)
        assert out.today == date(2026, 12, 28)
        assert (out.points, _counts(out)) == (30, {"tasks": 1})


async def test_the_average_needs_a_semester_of_credits(tmp_path: Path) -> None:
    async with _owner(tmp_path / "a.db") as (_client, _headers, db, uid):

        async def badge() -> tuple[float, date | None]:
            out = await get_achievements(db, uid, now=NOON)
            return next((b.progress, b.earned_on) for b in out.badges if b.kind == "average")

        db.add(CourseGrade(user_id=uid, course="A", credits=17, letter="A", components=[]))
        await db.commit()
        assert await badge() == (0, None)
        db.add(CourseGrade(user_id=uid, course="B", credits=0, letter="A", components=[]))
        db.add(CourseGrade(user_id=uid, course="C", credits=17, letter="B", components=[]))
        await db.commit()
        assert await badge() == (3.5, TODAY)
        await db.execute(delete(CourseGrade))
        await db.commit()
        assert await badge() == (0, TODAY)


async def test_another_user_has_achievements_of_their_own(tmp_path: Path) -> None:
    async with _owner(tmp_path / "a.db") as (client, headers, db, uid):
        other, other_id = await _register_user(client, "two@example.com", "two")
        db.add(_task(uid, NOON, NOON))
        db.add(WorkoutSession(user_id=uid, workout_name="Legs", day=TODAY))
        await db.commit()
        await _habit(db, uid, TODAY)
        assert (await client.get(URL, headers=headers)).json()["points"] == 45
        theirs = (await client.get(URL, headers=other)).json()
        assert theirs["points"] == 0
        assert all(badge["earned_on"] is None for badge in theirs["badges"])
        stored = (await db.execute(select(EarnedBadge.user_id))).scalars().all()
        assert set(stored) == {uid} != {other_id}


async def test_the_assistant_hears_of_habits_only_when_they_are_shared(tmp_path: Path) -> None:
    async with _owner(tmp_path / "a.db") as (_client, _headers, db, uid):
        habit = await _habit(db, uid, datetime.now(UTC).date())

        async def kinds() -> set[str]:
            result = await dispatch_tool_call(
                db, user_id=uid, tool_name="get_achievements", arguments={}
            )
            assert result.state == "completed"
            out = result.output
            return {item["kind"] for item in [*out["points_by_kind"], *out["badges"]]}

        assert not {kind for kind in await kinds() if kind.startswith("habit")}
        habit.share_with_ai = True
        await db.commit()
        assert {"habit_days", "habit_streak"} <= await kinds()


@pytest.mark.skipif(bool(TEST_POSTGRES_URL), reason="needs SQLite files")
async def test_a_backup_holds_the_badges(tmp_path: Path) -> None:
    path = tmp_path / "badges.db"
    async for client, cfg in _make_client(path):
        _headers, uid = await _setup_owner(client)
        key = cfg.jarvis_encryption_key
    with sqlite3.connect(path) as db:
        db.execute("INSERT INTO earned_badges VALUES (?, 'tasks_1', '2026-12-01')", (uid,))
    db.close()
    backup = create_backup(path, key, _PASSWORD)
    phone = tmp_path / "phone" / "jarvis.db"
    phone.parent.mkdir()
    stage_restore(backup, _PASSWORD, phone, Fernet.generate_key().decode(), _MIGRATIONS)
    with sqlite3.connect(phone.with_name("jarvis.db.restore")) as db:
        rows = db.execute("SELECT key, day FROM earned_badges").fetchall()
    db.close()
    assert rows == [("tasks_1", "2026-12-01")]


@pytest.mark.skipif(bool(TEST_POSTGRES_URL), reason="needs SQLite files")
def test_the_migration_goes_up_and_down_with_data(tmp_path: Path) -> None:
    path = tmp_path / "migration.db"

    def run(*args: str) -> None:
        result = _run_alembic(path, *args)
        assert result.returncode == 0, result.stderr

    now = "2026-12-01 00:00:00"
    run("upgrade", "0018")
    with sqlite3.connect(path) as db:
        db.execute(
            "INSERT INTO users (id, username, email, password_hash, role, is_active, created_at,"
            f" updated_at) VALUES ('u', 'u', 'u@x.test', 'h', 'owner', 1, '{now}', '{now}')"
        )
        db.execute("INSERT INTO earned_badges VALUES ('u', 'tasks_1', '2026-12-01')")
    db.close()
    run("downgrade", "0017")
    run("upgrade", "head")
    with sqlite3.connect(path) as db:
        assert db.execute("SELECT count(*) FROM users").fetchall() == [(1,)]
        assert db.execute("SELECT count(*) FROM earned_badges").fetchall() == [(0,)]
    db.close()
