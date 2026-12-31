from datetime import date, datetime, time, timedelta, tzinfo
from typing import Any

from fastapi import HTTPException, status
from sqlalchemy import delete, func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.habit import Habit, HabitCheck
from app.models.journal import JournalEntry
from app.models.productivity import Task
from app.models.workout import WorkoutSession
from app.schemas.journal import (
    MAX_TEXT_LENGTH,
    JournalDay,
    JournalMark,
    JournalMonth,
    JournalUpdate,
)
from app.services.audit import record_audit_log
from app.services.common import store
from app.services.reminder import get_user_zone

GOOD_MOOD = 4
_COMPARED_DAYS = 90
# With ten days of each kind one day moves a share by at most ten points. So a gap of twenty
# points needs two days, and a single good or bad day never makes the sentence appear.
_LEAST_DAYS = 10
_LEAST_GAP = 0.2


def _error(code: str, message: str) -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_400_BAD_REQUEST,
        detail={"code": code, "message": message, "details": {}},
    )


async def _today(db: AsyncSession, user_id: str) -> tuple[date, tzinfo]:
    zone = await get_user_zone(db, user_id)
    return datetime.now(zone).date(), zone


async def _find(db: AsyncSession, user_id: str, day: date) -> JournalEntry | None:
    return await db.scalar(
        select(JournalEntry).where(JournalEntry.user_id == user_id, JournalEntry.day == day)
    )


async def _workouts_help(db: AsyncSession, user_id: str, today: date) -> bool:
    start = today - timedelta(days=_COMPARED_DAYS - 1)
    moods = (
        await db.execute(
            select(JournalEntry.day, JournalEntry.mood).where(
                JournalEntry.user_id == user_id,
                JournalEntry.day >= start,
                JournalEntry.mood.is_not(None),
            )
        )
    ).all()
    active = set(
        await db.scalars(
            select(WorkoutSession.day).where(
                WorkoutSession.user_id == user_id, WorkoutSession.day >= start
            )
        )
    )
    with_workout = [mood >= GOOD_MOOD for day, mood in moods if day in active]
    without = [mood >= GOOD_MOOD for day, mood in moods if day not in active]
    if min(len(with_workout), len(without)) < _LEAST_DAYS:
        return False
    gap = sum(with_workout) / len(with_workout) - sum(without) / len(without)
    return gap >= _LEAST_GAP


async def get_month(db: AsyncSession, user_id: str, month: date | None = None) -> JournalMonth:
    today, _ = await _today(db, user_id)
    first = (month or today).replace(day=1)
    # Every month has a 28th, and four days later is the next one.
    following = (first.replace(day=28) + timedelta(days=4)).replace(day=1)
    rows = (
        await db.scalars(
            select(JournalEntry)
            .where(
                JournalEntry.user_id == user_id,
                JournalEntry.day >= first,
                JournalEntry.day < following,
            )
            .order_by(JournalEntry.day)
        )
    ).all()
    return JournalMonth(
        today=today,
        month=first,
        days=[JournalMark(day=row.day, mood=row.mood, has_text=bool(row.text)) for row in rows],
        good_days=sum((row.mood or 0) >= GOOD_MOOD for row in rows),
        workouts_help=await _workouts_help(db, user_id, today),
    )


async def get_day(db: AsyncSession, user_id: str, day: date) -> JournalDay:
    _, zone = await _today(db, user_id)
    entry = await _find(db, user_id, day)
    start = datetime.combine(day, time(), zone)
    end = datetime.combine(day + timedelta(days=1), time(), zone)
    habits = await db.scalar(
        select(func.count())
        .select_from(HabitCheck)
        .join(Habit, Habit.id == HabitCheck.habit_id)
        .where(Habit.user_id == user_id, HabitCheck.day == day)
    )
    tasks = await db.scalar(
        select(func.count())
        .select_from(Task)
        .where(Task.user_id == user_id, Task.completed_at >= start, Task.completed_at < end)
    )
    return JournalDay(
        day=day,
        mood=entry.mood if entry else None,
        text=entry.text if entry else "",
        habits_done=habits or 0,
        tasks_done=tasks or 0,
    )


async def write_day(
    db: AsyncSession,
    user_id: str,
    day: date,
    changes: JournalUpdate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> None:
    """Change the mood, the text or both of a day. What is not given stays."""
    today, _ = await _today(db, user_id)
    if day > today:
        raise _error("DATE_IN_FUTURE", "This day is still to come")
    given: dict[str, Any] = changes.model_dump(exclude_unset=True)
    if "text" in given:
        given["text"] = (given["text"] or "").rstrip()
    entry = await _find(db, user_id, day)
    if entry is None:
        if not any(given.values()):
            return
        try:
            async with db.begin_nested():
                entry = JournalEntry(user_id=user_id, day=day, text="")
                db.add(entry)
        except IntegrityError:
            # Another request has just written the first word of this day.
            entry = await _find(db, user_id, day)
            assert entry is not None
    for field, value in given.items():
        setattr(entry, field, value)
    if entry.mood is None and not entry.text:
        await db.delete(entry)
    if record_audit:
        # Without the text, because the log is shown outside the journal.
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="write_journal",
            target_type="journal",
            target_id=day.isoformat(),
            status="success",
            commit=False,
        )
    await db.flush()
    if commit:
        await db.commit()


async def add_to_day(
    db: AsyncSession, user_id: str, day: date | None, mood: int | None, text: str | None
) -> dict[str, Any]:
    """Write for the assistant: a text goes below what is there. Returns how to undo it."""
    day = day or (await _today(db, user_id))[0]
    entry = await _find(db, user_id, day)
    undo: dict[str, Any] = {
        "undo_action": "restore_journal",
        "day": day.isoformat(),
        "previous_mood": entry.mood if entry else None,
        "mood": mood,
        "added": None,
    }
    changes: dict[str, Any] = {}
    if mood is not None:
        changes["mood"] = mood
    text = (text or "").strip()
    if text:
        body = entry.text if entry else ""
        undo["added"] = ("\n" if body else "") + text
        changes["text"] = body + undo["added"]
        if len(changes["text"]) > MAX_TEXT_LENGTH:
            raise _error("JOURNAL_TOO_LONG", f"A day holds at most {MAX_TEXT_LENGTH} characters")
    if not changes:
        raise _error("INVALID_PAYLOAD", "Give a mood, a text or both")
    await write_day(db, user_id, day, JournalUpdate(**changes), record_audit=False, commit=False)
    return undo


async def take_back(db: AsyncSession, user_id: str, undo: dict[str, Any]) -> None:
    """Undo `add_to_day`. What the user changed since then stays."""
    day = date.fromisoformat(undo["day"])
    entry = await _find(db, user_id, day)
    if entry is None:
        return
    changes: dict[str, Any] = {}
    if undo["mood"] is not None and entry.mood == undo["mood"]:
        changes["mood"] = undo["previous_mood"]
    if undo["added"] and undo["added"] in entry.text:
        before, _, after = entry.text.rpartition(undo["added"])
        changes["text"] = before + after
    await write_day(db, user_id, day, JournalUpdate(**changes), record_audit=False, commit=False)


async def delete_day(db: AsyncSession, user_id: str, day: date, *, is_tool: bool = False) -> None:
    await db.execute(
        delete(JournalEntry).where(JournalEntry.user_id == user_id, JournalEntry.day == day)
    )
    if not is_tool:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="delete_journal",
            target_type="journal",
            target_id=day.isoformat(),
            status="success",
            commit=False,
        )
    await store(db, is_tool=is_tool)


async def read_days(
    db: AsyncSession, user_id: str, start: date | None, end: date | None
) -> list[JournalEntry]:
    """The entries from `start` to `end`, at most 31 days, the last week without them."""
    today, _ = await _today(db, user_id)
    end = min(end or today, today)
    first = start or end - timedelta(days=6)
    first = max(first, end - timedelta(days=30))
    return list(
        await db.scalars(
            select(JournalEntry)
            .where(
                JournalEntry.user_id == user_id,
                JournalEntry.day >= first,
                JournalEntry.day <= end,
            )
            .order_by(JournalEntry.day)
        )
    )
