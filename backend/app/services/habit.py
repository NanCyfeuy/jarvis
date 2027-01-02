from datetime import date, datetime, timedelta

from fastapi import HTTPException, status
from sqlalchemy import delete, func, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.achievement import OwnGoal
from app.models.habit import Habit, HabitCheck
from app.schemas.habit import HabitCreate, HabitListResponse, HabitOut, HabitUpdate
from app.services.audit import record_audit_log
from app.services.common import store
from app.services.reminder import get_user_zone

_ONE_DAY = timedelta(days=1)


def _error(code: str, message: str, status_code: int) -> HTTPException:
    return HTTPException(
        status_code=status_code, detail={"code": code, "message": message, "details": {}}
    )


async def today_for(db: AsyncSession, user_id: str) -> date:
    return datetime.now(await get_user_zone(db, user_id)).date()


def streaks(done: set[date], weekdays: list[int], today: date) -> tuple[int, int]:
    """The current and the best run of due days that were done.

    Days that are not due neither end a run nor add to it, and today counts only once done.
    """
    if not done:
        return 0, 0
    run = best = 0
    day = min(done)
    while day <= today:
        if day.isoweekday() in weekdays:
            if day in done:
                run += 1
                best = max(best, run)
            elif day != today:
                run = 0
        day += _ONE_DAY
    return run, best


def _to_out(habit: Habit, done: set[date], today: date, start: date, end: date) -> HabitOut:
    current, best = streaks(done, habit.weekdays, today)
    return HabitOut(
        id=habit.id,
        name=habit.name,
        icon=habit.icon,
        color=habit.color,
        weekdays=habit.weekdays,
        remind_time=habit.remind_time,
        share_with_ai=habit.share_with_ai,
        start_date=habit.start_date,
        current_streak=current,
        best_streak=best,
        done_days=sorted(day for day in done if start <= day <= end),
    )


async def _done_days(db: AsyncSession, habit_ids: list[str]) -> dict[str, set[date]]:
    days: dict[str, set[date]] = {habit_id: set() for habit_id in habit_ids}
    rows = await db.execute(
        select(HabitCheck.habit_id, HabitCheck.day).where(HabitCheck.habit_id.in_(habit_ids))
    )
    for habit_id, day in rows:
        days[habit_id].add(day)
    return days


async def find_habit(
    db: AsyncSession, user_id: str, habit_id: str, *, shared_only: bool = False
) -> Habit:
    query = select(Habit).where(Habit.id == habit_id, Habit.user_id == user_id)
    if shared_only:
        query = query.where(Habit.share_with_ai.is_(True))
    habit = (await db.execute(query)).scalar_one_or_none()
    if habit is None:
        raise _error("HABIT_NOT_FOUND", "Habit not found", status.HTTP_404_NOT_FOUND)
    return habit


async def count_private_habits(db: AsyncSession, user_id: str) -> int:
    private = select(func.count()).where(Habit.user_id == user_id, Habit.share_with_ai.is_(False))
    return await db.scalar(private) or 0


async def shares_every_habit(db: AsyncSession, user_id: str) -> bool:
    """Whether the assistant may know what is said about all habits together."""
    private = select(Habit.id).where(Habit.user_id == user_id, Habit.share_with_ai.is_(False))
    return (await db.execute(private.limit(1))).first() is None


async def habit_out(db: AsyncSession, user_id: str, habit: Habit) -> HabitOut:
    today = await today_for(db, user_id)
    done = (await _done_days(db, [habit.id]))[habit.id]
    return _to_out(habit, done, today, today - timedelta(days=today.weekday()), today)


async def list_habits(
    db: AsyncSession,
    user_id: str,
    *,
    start: date | None = None,
    end: date | None = None,
    shared_only: bool = False,
) -> HabitListResponse:
    """All habits with their done days from start to end, which is this week without them."""
    zone = await get_user_zone(db, user_id)
    today = datetime.now(zone).date()
    start = start or today - timedelta(days=today.weekday())
    end = end or today
    query = select(Habit).where(Habit.user_id == user_id)
    if shared_only:
        query = query.where(Habit.share_with_ai.is_(True))
    habits = (await db.execute(query.order_by(Habit.created_at, Habit.id))).scalars().all()
    done = await _done_days(db, [habit.id for habit in habits])
    return HabitListResponse(
        today=today,
        timezone=str(zone),
        items=[_to_out(habit, done[habit.id], today, start, end) for habit in habits],
    )


async def create_habit(
    db: AsyncSession, user_id: str, req: HabitCreate, *, is_tool: bool = False
) -> HabitOut:
    habit = Habit(user_id=user_id, start_date=await today_for(db, user_id), **req.model_dump())
    db.add(habit)
    await db.flush()
    if not is_tool:
        await _audit(db, user_id, "create_habit", habit)
    await store(db, is_tool=is_tool)
    return await habit_out(db, user_id, habit)


async def update_habit(
    db: AsyncSession, user_id: str, habit_id: str, req: HabitUpdate, *, is_tool: bool = False
) -> HabitOut:
    habit = await find_habit(db, user_id, habit_id)
    for field in req.model_fields_set:
        value = getattr(req, field)
        if value is not None or field in ("remind_time", "color"):
            setattr(habit, field, value)
    if not is_tool:
        await _audit(db, user_id, "update_habit", habit)
    await store(db, is_tool=is_tool)
    return await habit_out(db, user_id, habit)


async def delete_habit(
    db: AsyncSession, user_id: str, habit_id: str, *, is_tool: bool = False
) -> None:
    habit = await find_habit(db, user_id, habit_id)
    if not is_tool:
        await _audit(db, user_id, "delete_habit", habit)
    await db.execute(delete(HabitCheck).where(HabitCheck.habit_id == habit_id))
    # Goals of this habit keep the name that it had last.
    await db.execute(
        update(OwnGoal)
        .where(OwnGoal.user_id == user_id, OwnGoal.habit_id == habit_id)
        .values(habit_name=habit.name)
    )
    await db.delete(habit)
    await store(db, is_tool=is_tool)


async def set_habit_day(
    db: AsyncSession,
    user_id: str,
    habit_id: str,
    day: date,
    done: bool,
    *,
    shared_only: bool = False,
    commit: bool = True,
) -> bool:
    """Mark a day as done or not done. Returns whether it was done before."""
    habit = await find_habit(db, user_id, habit_id, shared_only=shared_only)
    if day > await today_for(db, user_id):
        raise _error(
            "HABIT_DAY_IN_FUTURE",
            "A day that has not come yet cannot be marked",
            status.HTTP_400_BAD_REQUEST,
        )
    match = (HabitCheck.habit_id == habit.id, HabitCheck.day == day)
    was_done = (await db.execute(select(HabitCheck.id).where(*match))).first() is not None
    if done and not was_done:
        db.add(HabitCheck(habit_id=habit.id, day=day))
    elif was_done and not done:
        await db.execute(delete(HabitCheck).where(*match))
    if commit:
        await db.commit()
    else:
        await db.flush()
    return was_done


async def _audit(db: AsyncSession, user_id: str, action_type: str, habit: Habit) -> None:
    await record_audit_log(
        db,
        user_id,
        actor="user",
        action_type=action_type,
        target_type="habit",
        target_id=habit.id,
        status="success",
        details={"name": habit.name},
        commit=False,
    )
