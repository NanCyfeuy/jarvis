"""Points, a level and badges from what the user has done.

Points are computed from the stored data each time, so there is no counter that could count twice:
what is undone or deleted gives its points back. Nothing is taken away for doing nothing.
"""

from collections import defaultdict
from collections.abc import Iterable
from dataclasses import dataclass
from datetime import date, datetime, timedelta, tzinfo
from decimal import Decimal
from typing import Any

from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.achievement import EarnedBadge
from app.models.base import utcnow
from app.models.finance import (
    FinanceGoal,
    FinanceTransaction,
    FinanceTransfer,
    FinanceWallet,
)
from app.models.focus import FocusSession
from app.models.habit import Habit, HabitCheck
from app.models.productivity import Task
from app.models.workout import WorkoutSession
from app.schemas.achievement import (
    AchievementsOut,
    BadgeKind,
    BadgeOut,
    PointKind,
    PointsOut,
)
from app.services.grade import get_grades
from app.services.reminder import get_user_zone

_ONE_DAY = timedelta(days=1)

# What each thing is worth. Spending, weight, mood and sleep never give points.
POINTS: dict[PointKind, int] = {
    # A task finished by its deadline.
    "tasks": 15,
    # A day on which every habit that was due was done.
    "habit_days": 10,
    "workouts": 20,
    # A full hour of focus, of all sessions together.
    "focus_hours": 10,
    # A savings goal whose amount is reached, or the target of a wallet.
    "goals": 100,
}


@dataclass(frozen=True)
class Badge:
    """Earned once there is `goal` of `kind`: of what gives points, days in a row on which one
    habit was done, or the grade average."""

    key: str
    kind: BadgeKind
    goal: float


# Every badge with its rule. A key is stored with the user, so it must not change.
BADGES = (
    Badge("tasks_1", "tasks", 1),
    Badge("streak_7", "habit_streak", 7),
    Badge("workouts_10", "workouts", 10),
    Badge("tasks_20", "tasks", 20),
    Badge("focus_10", "focus_hours", 10),
    Badge("goals_1", "goals", 1),
    Badge("habit_days_10", "habit_days", 10),
    Badge("streak_30", "habit_streak", 30),
    Badge("workouts_50", "workouts", 50),
    Badge("focus_50", "focus_hours", 50),
    Badge("tasks_100", "tasks", 100),
    Badge("average_350", "average", 3.5),
    Badge("habit_days_50", "habit_days", 50),
    Badge("goals_3", "goals", 3),
    Badge("focus_100", "focus_hours", 100),
    Badge("streak_100", "habit_streak", 100),
    Badge("workouts_100", "workouts", 100),
    Badge("tasks_250", "tasks", 250),
)
# About one semester, so that a single good letter is not yet an average.
MIN_AVERAGE_CREDITS = 18


def level_start(level: int) -> int:
    """The points at which a level begins: 0, 50, 150, 300, 500 and so on."""
    return 25 * level * (level - 1)


def level_of(points: int) -> int:
    level = 1
    while level_start(level + 1) <= points:
        level += 1
    return level


async def _tasks(db: AsyncSession, user_id: str, zone: tzinfo) -> list[date]:
    rows = await db.execute(
        select(Task.completed_at).where(
            Task.user_id == user_id,
            Task.kind == "task",
            Task.parent_task_id.is_(None),
            Task.status == "done",
            Task.completed_at <= Task.due_at,
        )
    )
    return [completed_at.astimezone(zone).date() for (completed_at,) in rows if completed_at]


def _habit_days(
    habits: list[Habit], done: dict[str, set[date]], today: date
) -> tuple[list[date], list[date]]:
    """The days on which every due habit was done; and for the longest run of one habit the day
    on which it first was 1, 2, 3 and so on long."""
    complete: list[date] = []
    records: dict[int, date] = {}
    runs = {habit.id: 0 for habit in habits}
    day = min((min(days) for days in done.values() if days), default=today + _ONE_DAY)
    while day <= today:
        due = [habit for habit in habits if day.isoweekday() in habit.weekdays]
        for habit in due:
            # As in the streak of a habit, today only counts once it is done.
            if day in done[habit.id]:
                runs[habit.id] += 1
                records.setdefault(runs[habit.id], day)
            elif day != today:
                runs[habit.id] = 0
        wanted = [habit for habit in due if habit.start_date <= day]
        if wanted and all(day in done[habit.id] for habit in wanted):
            complete.append(day)
        day += _ONE_DAY
    return complete, [records[length] for length in sorted(records)]


async def _habits(db: AsyncSession, user_id: str, today: date) -> tuple[list[date], list[date]]:
    habits = list((await db.execute(select(Habit).where(Habit.user_id == user_id))).scalars())
    done: dict[str, set[date]] = {habit.id: set() for habit in habits}
    checks = await db.execute(
        select(HabitCheck.habit_id, HabitCheck.day)
        .join(Habit, Habit.id == HabitCheck.habit_id)
        .where(Habit.user_id == user_id)
    )
    for habit_id, day in checks:
        done[habit_id].add(day)
    return _habit_days(habits, done, today)


async def _workouts(db: AsyncSession, user_id: str) -> list[date]:
    query = select(WorkoutSession.day).where(WorkoutSession.user_id == user_id)
    return list((await db.execute(query)).scalars())


async def _focus_hours(db: AsyncSession, user_id: str, zone: tzinfo, now: datetime) -> list[date]:
    """The day on which each hour was full. As in the study time, a session counts once it is
    over, for the day on which it started."""
    rows = await db.execute(
        select(FocusSession.started_at, FocusSession.minutes)
        .where(
            FocusSession.user_id == user_id,
            FocusSession.kind == "focus",
            FocusSession.paused_at.is_(None),
            FocusSession.ends_at <= now,
        )
        .order_by(FocusSession.started_at)
    )
    minutes = 0
    hours: list[date] = []
    for started_at, more in rows:
        minutes += more
        hours += [started_at.astimezone(zone).date()] * (minutes // 60 - len(hours))
    return hours


async def _goals(db: AsyncSession, user_id: str, zone: tzinfo) -> list[date]:
    """A goal does not store when it was reached, so the day of its last change counts."""
    rows = await db.execute(
        select(FinanceGoal.updated_at).where(
            FinanceGoal.user_id == user_id,
            FinanceGoal.target_amount > 0,
            FinanceGoal.current_amount >= FinanceGoal.target_amount,
        )
    )
    return [updated_at.astimezone(zone).date() for (updated_at,) in rows]


async def _wallet_targets(
    db: AsyncSession, user_id: str, zone: tzinfo, now: datetime
) -> list[date]:
    """The first day at whose end each wallet held its target, whatever was spent later.

    A wallet that held it from the start does not count: that was not saved here, and the day is
    not known.
    """
    query = select(FinanceWallet).where(
        FinanceWallet.user_id == user_id, FinanceWallet.target_amount > 0
    )
    wallets = list((await db.execute(query)).scalars())
    if not wallets:
        return []
    # What came in and went out of each wallet on each day.
    changes: dict[str, dict[date, Decimal]] = defaultdict(lambda: defaultdict(Decimal))
    transactions = await db.execute(
        select(
            FinanceTransaction.wallet_id,
            FinanceTransaction.occurred_at,
            FinanceTransaction.tx_type,
            FinanceTransaction.amount,
        ).where(FinanceTransaction.user_id == user_id, FinanceTransaction.occurred_at <= now)
    )
    for wallet_id, moment, tx_type, amount in transactions:
        day = moment.astimezone(zone).date()
        changes[wallet_id][day] += amount if tx_type == "income" else -amount
    transfers = await db.execute(
        select(
            FinanceTransfer.from_wallet_id,
            FinanceTransfer.to_wallet_id,
            FinanceTransfer.occurred_at,
            FinanceTransfer.amount,
        ).where(FinanceTransfer.user_id == user_id, FinanceTransfer.occurred_at <= now)
    )
    for from_id, to_id, moment, amount in transfers:
        day = moment.astimezone(zone).date()
        changes[from_id][day] -= amount
        changes[to_id][day] += amount

    reached: list[date] = []
    for wallet in wallets:
        balance, target = wallet.initial_balance, wallet.target_amount
        if target is None or balance >= target:
            continue
        for day, change in sorted(changes[wallet.id].items()):
            balance += change
            if balance >= target:
                reached.append(day)
                break
    return reached


async def _store(db: AsyncSession, user_id: str, earned: Iterable[tuple[str, date]]) -> None:
    for key, day in earned:
        try:
            async with db.begin_nested():
                db.add(EarnedBadge(user_id=user_id, key=key, day=day))
        except IntegrityError:
            # Another request stored it a moment ago.
            pass
    await db.commit()


async def get_achievements(
    db: AsyncSession, user_id: str, *, now: datetime | None = None
) -> AchievementsOut:
    """Stores the badges that were reached since the last time."""
    now = now or utcnow()
    zone = await get_user_zone(db, user_id)
    today = now.astimezone(zone).date()
    week_start = today - timedelta(days=today.weekday())
    habit_days, streak = await _habits(db, user_id, today)
    days: dict[PointKind, list[date]] = {
        "tasks": await _tasks(db, user_id, zone),
        "habit_days": habit_days,
        "workouts": await _workouts(db, user_id),
        "focus_hours": await _focus_hours(db, user_id, zone, now),
        "goals": [
            *await _goals(db, user_id, zone),
            *await _wallet_targets(db, user_id, zone, now),
        ],
    }
    reached: dict[BadgeKind, list[date]] = {"habit_streak": streak}
    for kind, own in days.items():
        reached[kind] = sorted(own)
    grades = await get_grades(db, user_id)
    average = grades.average if grades.credits >= MIN_AVERAGE_CREDITS else None

    query = select(EarnedBadge).where(EarnedBadge.user_id == user_id)
    earned = {badge.key: badge.day for badge in (await db.execute(query)).scalars()}
    new: dict[str, date] = {}
    badges: list[BadgeOut] = []
    for badge in BADGES:
        if badge.kind == "average":
            progress = average or 0.0
            is_reached, day = progress >= badge.goal, today
        else:
            own = reached[badge.kind]
            progress = float(len(own))
            is_reached = progress >= badge.goal
            day = own[int(badge.goal) - 1] if is_reached else today
        if is_reached and badge.key not in earned:
            # A clock that was ahead must not date a badge in the future.
            new[badge.key] = min(day, today)
        badges.append(
            BadgeOut(
                key=badge.key,
                kind=badge.kind,
                goal=badge.goal,
                progress=progress,
                earned_on=earned.get(badge.key) or new.get(badge.key),
            )
        )
    if new:
        await _store(db, user_id, new.items())

    points = sum(len(own) * POINTS[kind] for kind, own in days.items())
    level = level_of(points)
    by_kind: list[PointsOut] = []
    for kind, own in days.items():
        count = sum(week_start <= day <= today for day in own)
        by_kind.append(
            PointsOut(
                kind=kind, each=POINTS[kind], week_count=count, week_points=count * POINTS[kind]
            )
        )
    return AchievementsOut(
        today=today,
        timezone=str(zone),
        points=points,
        level=level,
        level_points=level_start(level),
        next_level_points=level_start(level + 1),
        week_points=sum(item.week_points for item in by_kind),
        points_by_kind=by_kind,
        badges=badges,
    )


async def get_achievements_for_ai(db: AsyncSession, user_id: str) -> dict[str, Any]:
    """Without anything about habits, unless the user shares all of them with the assistant."""
    out = await get_achievements(db, user_id)
    private = select(Habit.id).where(Habit.user_id == user_id, Habit.share_with_ai.is_(False))
    shows_habits = (await db.execute(private.limit(1))).first() is None
    content = out.model_dump(mode="json", exclude={"level_points", "week_points"})
    if not shows_habits:
        for name in ("points_by_kind", "badges"):
            content[name] = [item for item in content[name] if not item["kind"].startswith("habit")]
        content["note"] = "Habits are private and left out; the points include them."
    return content
