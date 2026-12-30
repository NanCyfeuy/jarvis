"""Two kinds of days next to each other, such as those after a long night and the others.

Everything is computed from the stored data each time. A day counts only where something was
recorded: a day without data is missing and not zero.
"""

from collections import Counter, defaultdict
from collections.abc import Callable
from dataclasses import dataclass
from datetime import date, datetime, timedelta, tzinfo
from math import sqrt
from statistics import fmean, median
from typing import Any

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.base import utcnow
from app.models.focus import FocusSession
from app.models.habit import Habit, HabitCheck
from app.models.health import SleepEntry
from app.models.journal import JournalEntry
from app.models.productivity import Task
from app.models.workout import WorkoutSession
from app.schemas.statistics import (
    ComparisonOut,
    DaysOut,
    Measure,
    Split,
    StatisticsOut,
    StatisticsPeriod,
)
from app.services.finance_stats import get_finance_stats
from app.services.focus import started_semester
from app.services.habit import shares_every_habit
from app.services.journal import GOOD_MOOD
from app.services.reminder import get_user_zone
from app.services.weekly_summary import _local_day, _start_of

# With a week of days of each kind one unusual day moves an average by a seventh at most. More
# would leave weekends out of the shortest period, as 30 days hold only eight days of them.
LEAST_DAYS = 7
LONG_NIGHT = 7 * 60
# How many standard deviations of the rank test make a difference clear. Chance alone passes it
# once in about eighty times, which is rare enough for this many comparisons.
_CLEAR = 2.5
_ONE_DAY = timedelta(days=1)

type Days = dict[date, float]


@dataclass(frozen=True)
class Comparison:
    measure: Measure
    split: Split


# Every one needs a record of the day itself for at least one of its two parts, so a day on which
# the app was not used never counts.
COMPARISONS = (
    Comparison("tasks", "sleep"),
    Comparison("mood", "workout"),
    Comparison("spending", "weekend"),
    Comparison("sleep", "workout"),
    Comparison("mood", "sleep"),
    Comparison("habits", "sleep"),
    Comparison("focus", "sleep"),
)


def rank_test(first: list[float], second: list[float]) -> float:
    """How far the first values lie above the second ones, by the test of Mann and Whitney.

    It compares ranks, so one very large value counts no more than any other high one.
    """
    ordered = sorted([*first, *second])
    count = len(ordered)
    ties = Counter(ordered)
    ranks: dict[float, float] = {}
    position = 0
    for value, times in sorted(ties.items()):
        ranks[value] = position + (times + 1) / 2
        position += times
    pairs = len(first) * len(second)
    above = sum(ranks[value] for value in first) - len(first) * (len(first) + 1) / 2
    tied = sum(times**3 - times for times in ties.values()) / (count * (count - 1))
    variance = pairs / 12 * (count + 1 - tied)
    return (above - pairs / 2) / sqrt(variance) if variance > 0 else 0.0


def _compare(comparison: Comparison, values: Days, kinds: dict[date, bool]) -> ComparisonOut:
    first = [value for day, value in values.items() if kinds.get(day) is True]
    second = [value for day, value in values.items() if kinds.get(day) is False]
    if min(len(first), len(second)) < LEAST_DAYS:
        return ComparisonOut(
            measure=comparison.measure,
            split=comparison.split,
            first=DaysOut(days=len(first), value=None),
            second=DaysOut(days=len(second), value=None),
            is_clear=False,
        )
    # The rent of one day would decide an average of money.
    middle: Callable[[list[float]], float] = median if comparison.measure == "spending" else fmean
    one, other = round(middle(first), 2), round(middle(second), 2)
    clearness = rank_test(first, second)
    return ComparisonOut(
        measure=comparison.measure,
        split=comparison.split,
        first=DaysOut(days=len(first), value=one),
        second=DaysOut(days=len(second), value=other),
        # The ranks and the shown numbers must point the same way.
        is_clear=abs(clearness) >= _CLEAR and clearness * (one - other) > 0,
    )


async def _nights(db: AsyncSession, user_id: str, start: date, end: date) -> Days:
    """How long the user slept, by the day of waking up."""
    rows = await db.execute(
        select(SleepEntry.day, SleepEntry.minutes).where(
            SleepEntry.user_id == user_id, SleepEntry.day >= start, SleepEntry.day <= end
        )
    )
    return {day: float(minutes) for day, minutes in rows}


async def _tasks(db: AsyncSession, user_id: str, days: list[date], zone: tzinfo) -> Days:
    """How many tasks were finished, from the day on which the first one was written down."""
    own = (Task.user_id == user_id, Task.kind == "task", Task.parent_task_id.is_(None))
    since = await db.scalar(select(func.min(Task.created_at)).where(*own))
    if since is None:
        return {}
    rows = await db.scalars(
        select(Task.completed_at).where(
            *own,
            Task.status == "done",
            Task.completed_at >= _start_of(days[0], zone),
            Task.completed_at < _start_of(days[-1] + _ONE_DAY, zone),
        )
    )
    done = Counter(_local_day(moment, zone) for moment in rows if moment)
    first = min([_local_day(since, zone), *done])
    return {day: float(done[day]) for day in days if day >= first}


async def _good_days(db: AsyncSession, user_id: str, days: list[date]) -> Days:
    """Only the mood is read, never the text."""
    rows = await db.execute(
        select(JournalEntry.day, JournalEntry.mood).where(
            JournalEntry.user_id == user_id,
            JournalEntry.day >= days[0],
            JournalEntry.day <= days[-1],
            JournalEntry.mood.is_not(None),
        )
    )
    return {day: 100.0 if mood >= GOOD_MOOD else 0.0 for day, mood in rows}


async def _spending(db: AsyncSession, user_id: str, days: list[date]) -> tuple[Days, str]:
    """By the rule of the finance page: in one currency, without loans and transfers.

    Nobody writes down that nothing was spent, so a day without an expense is missing.
    """
    stats = await get_finance_stats(
        db,
        user_id,
        start_date=days[0].isoformat(),
        end_date=days[-1].isoformat(),
        bucket="day",
    )
    spent = {date.fromisoformat(item.bucket): item.expense for item in stats.trend if item.expense}
    return spent, stats.currency


async def _habits(db: AsyncSession, user_id: str, days: list[date]) -> Days:
    """The share of the habits of each day that was done, on days that had any."""
    habits = list(await db.scalars(select(Habit).where(Habit.user_id == user_id)))
    checks = await db.execute(
        select(HabitCheck.habit_id, HabitCheck.day)
        .join(Habit, Habit.id == HabitCheck.habit_id)
        .where(Habit.user_id == user_id, HabitCheck.day >= days[0], HabitCheck.day <= days[-1])
    )
    done = {(habit_id, day) for habit_id, day in checks}
    shares: Days = {}
    for day in days:
        due = [
            habit
            for habit in habits
            if day.isoweekday() in habit.weekdays and habit.start_date <= day
        ]
        if due:
            shares[day] = 100 * sum((habit.id, day) in done for habit in due) / len(due)
    return shares


async def _focus(
    db: AsyncSession, user_id: str, days: list[date], zone: tzinfo, now: datetime
) -> Days:
    """Minutes of focus, from the day of the first session. As in the study time, a session
    counts once it is over, for the day on which it started."""
    own = (
        FocusSession.user_id == user_id,
        FocusSession.kind == "focus",
        FocusSession.paused_at.is_(None),
        FocusSession.ends_at <= now,
    )
    since = await db.scalar(select(func.min(FocusSession.started_at)).where(*own))
    if since is None:
        return {}
    rows = await db.execute(
        select(FocusSession.started_at, FocusSession.minutes).where(
            *own,
            FocusSession.started_at >= _start_of(days[0], zone),
            FocusSession.started_at < _start_of(days[-1] + _ONE_DAY, zone),
        )
    )
    minutes: dict[date, float] = defaultdict(float)
    for started_at, more in rows:
        minutes[_local_day(started_at, zone)] += more
    first = _local_day(since, zone)
    return {day: minutes[day] for day in days if day >= first}


async def _workouts(db: AsyncSession, user_id: str, days: list[date]) -> dict[date, bool]:
    """Whether there was a workout, from the day of the first one."""
    own = WorkoutSession.user_id == user_id
    since = await db.scalar(select(func.min(WorkoutSession.day)).where(own))
    if since is None:
        return {}
    trained = set(
        await db.scalars(
            select(WorkoutSession.day).where(
                own, WorkoutSession.day >= days[0], WorkoutSession.day <= days[-1]
            )
        )
    )
    return {day: day in trained for day in days if day >= since}


async def get_statistics(
    db: AsyncSession, user_id: str, period: StatisticsPeriod, *, now: datetime | None = None
) -> StatisticsOut:
    now = now or utcnow()
    zone = await get_user_zone(db, user_id)
    today = _local_day(now, zone)
    end = today - _ONE_DAY
    semester = await started_semester(db, user_id, today) if period == "semester" else None
    if semester is not None:
        end = min(semester.end_day, end)
    start = end - timedelta(days=(30 if period == "month" else 365) - 1)
    if semester is not None:
        start = max(semester.start_day, start)
    has_days = (period != "semester" or semester is not None) and start <= end
    out = StatisticsOut(
        today=today,
        timezone=str(zone),
        period=period,
        start=start if has_days else None,
        end=end if has_days else None,
        semester=semester.name if semester else None,
        least_days=LEAST_DAYS,
        currency="",
        comparisons=[],
    )
    if not has_days:
        return out

    days = [start + timedelta(days=ahead) for ahead in range((end - start).days + 1)]
    # The night after the last day ends today.
    nights = await _nights(db, user_id, start, end + _ONE_DAY)
    spending, out.currency = await _spending(db, user_id, days)
    measures: dict[Measure, Days] = {
        "tasks": await _tasks(db, user_id, days, zone),
        "mood": await _good_days(db, user_id, days),
        "spending": spending,
        # The night that follows the day.
        "sleep": {day: nights[day + _ONE_DAY] for day in days if day + _ONE_DAY in nights},
        "habits": await _habits(db, user_id, days),
        "focus": await _focus(db, user_id, days, zone, now),
    }
    splits: dict[Split, dict[date, bool]] = {
        # The night that ended on the morning of the day.
        "sleep": {day: nights[day] >= LONG_NIGHT for day in days if day in nights},
        "workout": await _workouts(db, user_id, days),
        "weekend": {day: day.isoweekday() >= 6 for day in days},
    }
    compared = [
        _compare(comparison, measures[comparison.measure], splits[comparison.split])
        for comparison in COMPARISONS
    ]
    out.comparisons = sorted(
        compared, key=lambda item: (item.first.value is None, not item.is_clear)
    )
    return out


async def get_statistics_for_ai(
    db: AsyncSession, user_id: str, period: StatisticsPeriod, *, is_journal_open: bool
) -> dict[str, Any]:
    """Without the mood unless the user speaks of the journal, and without the habits unless all
    of them are shared with the assistant."""
    out = await get_statistics(db, user_id, period)
    private = set[str]()
    if not is_journal_open:
        private.add("mood")
    if not await shares_every_habit(db, user_id):
        private.add("habits")
    content = out.model_dump(mode="json", exclude={"comparisons"})
    content["comparisons"] = [
        item.model_dump(mode="json")
        for item in out.comparisons
        if item.measure not in private and item.first.value is not None
    ]
    content["note"] = (
        "Patterns, not causes: name the number of days and never say that one thing led to the "
        "other. What is private or has too few days is left out."
    )
    return content
