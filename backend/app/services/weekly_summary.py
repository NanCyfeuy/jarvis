from datetime import UTC, date, datetime, time, timedelta, tzinfo

from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.base import utcnow
from app.models.habit import Habit, HabitCheck
from app.models.productivity import Task
from app.models.workout import Workout, WorkoutSession
from app.schemas.weekly_summary import (
    WeekDeadline,
    WeekExpenses,
    WeekHabits,
    WeeklySummaryOut,
    WeekTasks,
    WeekWorkouts,
)
from app.services.common import ensure_utc
from app.services.finance_stats import get_finance_stats
from app.services.reminder import get_user_zone

_WEEK = timedelta(days=7)
_FIRST_WEEK = date(2000, 1, 3)


def _local_day(moment: datetime, zone: tzinfo) -> date:
    aware = ensure_utc(moment)
    assert aware is not None
    return aware.astimezone(zone).date()


def _start_of(day: date, zone: tzinfo) -> datetime:
    return datetime.combine(day, time(), zone).astimezone(UTC)


async def _tasks_done(db: AsyncSession, user_id: str, start: date, zone: tzinfo) -> int:
    rows = await db.execute(
        select(Task.id).where(
            Task.user_id == user_id,
            Task.kind == "task",
            Task.parent_task_id.is_(None),
            Task.status == "done",
            Task.completed_at >= _start_of(start, zone),
            Task.completed_at < _start_of(start + _WEEK, zone),
        )
    )
    return len(rows.all())


async def _deadlines(
    db: AsyncSession, user_id: str, start: date, zone: tzinfo
) -> list[WeekDeadline]:
    """The open tasks that are due in the week from start, the first ones first."""
    rows = await db.execute(
        select(Task.id, Task.title, Task.due_at)
        .where(
            Task.user_id == user_id,
            Task.kind == "task",
            Task.parent_task_id.is_(None),
            Task.status.not_in(["done", "archived"]),
            Task.due_at >= _start_of(start, zone),
            Task.due_at < _start_of(start + _WEEK, zone),
        )
        .order_by(Task.due_at, Task.created_at, Task.id)
    )
    return [
        WeekDeadline(task_id=task_id, title=title, day=_local_day(due_at, zone))
        for task_id, title, due_at in rows
    ]


async def _workouts(
    db: AsyncSession, user_id: str, days: list[date], today: date, zone: tzinfo
) -> WeekWorkouts | None:
    sessions = await db.execute(
        select(WorkoutSession.workout_id).where(
            WorkoutSession.user_id == user_id,
            WorkoutSession.day >= days[0],
            WorkoutSession.day <= days[-1],
        )
    )
    trained = [workout_id for (workout_id,) in sessions]
    workouts = await db.execute(
        select(Workout)
        .where(Workout.user_id == user_id)
        .order_by(Workout.position, Workout.created_at, Workout.id)
    )
    planned = done = 0
    missed: list[str] = []
    for workout in workouts.scalars():
        created = _local_day(workout.created_at, zone)
        due = [day for day in days if day.isoweekday() in workout.weekdays and day >= created]
        times = trained.count(workout.id)
        planned += len(due)
        done += min(times, len(due))
        if sum(day < today for day in due) > times:
            missed.append(workout.name)
    if not planned and not trained:
        return None
    return WeekWorkouts(done=done, planned=planned, extra=len(trained) - done, missed=missed)


async def _habits(
    db: AsyncSession, user_id: str, days: list[date], today: date
) -> WeekHabits | None:
    habits = (
        await db.execute(
            select(Habit).where(Habit.user_id == user_id).order_by(Habit.created_at, Habit.id)
        )
    ).scalars()
    checks = await db.execute(
        select(HabitCheck.habit_id, HabitCheck.day)
        .join(Habit, Habit.id == HabitCheck.habit_id)
        .where(Habit.user_id == user_id, HabitCheck.day >= days[0], HabitCheck.day <= days[-1])
    )
    done = {(habit_id, day) for habit_id, day in checks}
    kept_total = due_total = 0
    best: tuple[float, int] = (0, 0)
    best_name = None
    for habit in habits:
        # As in a streak, today counts only once done.
        due = [
            day
            for day in days
            if day.isoweekday() in habit.weekdays
            and habit.start_date <= day <= today
            and (day < today or (habit.id, day) in done)
        ]
        kept = sum((habit.id, day) in done for day in due)
        kept_total += kept
        due_total += len(due)
        if kept and (kept / len(due), kept) > best:
            best = (kept / len(due), kept)
            best_name = habit.name
    if not due_total:
        return None
    return WeekHabits(percent=round(100 * kept_total / due_total), best=best_name)


async def _expenses(db: AsyncSession, user_id: str, start: date, end: date) -> WeekExpenses | None:
    """In the currency of the default wallet. Transfers are not transactions."""
    stats = await get_finance_stats(
        db, user_id, start_date=start.isoformat(), end_date=end.isoformat(), bucket="day"
    )
    if not stats.expense_by_category:
        return None
    return WeekExpenses(
        currency=stats.currency,
        total=stats.total_expense,
        days=[item.expense for item in stats.trend],
        top_category=stats.expense_by_category[0],
    )


async def get_weekly_summary(
    db: AsyncSession, user_id: str, week: date | None = None, *, now: datetime | None = None
) -> WeeklySummaryOut:
    """What was done in the week that holds the given day, which is today without it."""
    zone = await get_user_zone(db, user_id)
    today = _local_day(now or utcnow(), zone)
    this_week = today - timedelta(days=today.weekday())
    day = week or today
    start = day - timedelta(days=day.weekday())
    if not _FIRST_WEEK <= start <= this_week:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "WEEK_OUT_OF_RANGE",
                "message": "There is no summary of this week",
                "details": {},
            },
        )
    days = [start + timedelta(days=ahead) for ahead in range(7)]
    is_next_week_open = start + 2 * _WEEK > today
    next_week = await _deadlines(db, user_id, start + _WEEK, zone) if is_next_week_open else []
    tasks_done = await _tasks_done(db, user_id, start, zone)
    return WeeklySummaryOut(
        today=today,
        timezone=str(zone),
        start=start,
        end=days[-1],
        tasks=WeekTasks(
            done=tasks_done, due_next=len(next_week) if is_next_week_open else None
        )
        if tasks_done or next_week
        else None,
        workouts=await _workouts(db, user_id, days, today, zone),
        habits=await _habits(db, user_id, days, today),
        expenses=await _expenses(db, user_id, start, days[-1]),
        next_week=next_week,
    )
