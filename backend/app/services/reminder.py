from dataclasses import replace
from datetime import UTC, datetime, timedelta, tzinfo

from fastapi import HTTPException, status
from sqlalchemy import ColumnElement, Select, func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.debt import Debt
from app.models.note import Note
from app.models.productivity import Reminder, Task
from app.models.user import UserPreference
from app.schemas.reminder import (
    ReminderCreate,
    ReminderListResponse,
    ReminderOut,
    ReminderUpdate,
)
from app.services.audit import record_audit_log
from app.services.common import ensure_utc, resolve_timezone
from app.services.reminder_recurrence import (
    month_day_on,
    next_occurrences,
    parse_stored_rule,
)

_LISTED_OCCURRENCES = 7
_FINISHING_STATUSES = ("completed", "dismissed")


async def get_user_zone(db: AsyncSession, user_id: str) -> tzinfo:
    """The user's time zone, read without creating or committing a preference row."""
    result = await db.execute(
        select(UserPreference.timezone).where(UserPreference.user_id == user_id)
    )
    return resolve_timezone(result.scalar_one_or_none())[0]


def _next_times(
    reminder: Reminder, zone: tzinfo, *, after: datetime, count: int
) -> list[datetime]:
    return next_occurrences(
        reminder.remind_at,
        reminder.recurrence_rule,
        zone,
        after=after,
        count=count,
        lead=timedelta(minutes=reminder.lead_minutes or 0),
        until=reminder.repeat_until,
    )


def to_reminder_out(reminder: Reminder, zone: tzinfo, now: datetime) -> ReminderOut:
    out = ReminderOut.model_validate(reminder)
    if out.status == "scheduled":
        out.next_occurrences = _next_times(reminder, zone, after=now, count=_LISTED_OCCURRENCES)
    return out


async def find_upcoming_reminders(
    db: AsyncSession,
    user_id: str,
    *conditions: ColumnElement[bool],
    zone: tzinfo,
    now: datetime,
    window: timedelta,
) -> list[tuple[datetime, Reminder]]:
    """Reminders due between ``now`` and ``now + window``, soonest first.

    Each is paired with the time it is due. A repeating reminder that was missed
    is due at its next repeat.
    """
    end = now + window
    in_window = (Reminder.remind_at >= now) & (Reminder.remind_at <= end)
    missed_repeat = (
        (Reminder.status == "scheduled")
        & Reminder.recurrence_rule.is_not(None)
        & (Reminder.remind_at < now)
    )
    result = await db.execute(
        select(Reminder)
        .where(Reminder.user_id == user_id, in_window | missed_repeat, *conditions)
        .order_by(Reminder.remind_at.asc())
    )

    upcoming: list[tuple[datetime, Reminder]] = []
    for reminder in result.scalars().all():
        due = ensure_utc(reminder.remind_at)
        assert due is not None
        if due < now:
            following = _next_times(reminder, zone, after=now, count=1)
            if not following or following[0] > end:
                continue
            due = following[0]
        upcoming.append((due, reminder))
    upcoming.sort(key=lambda pair: pair[0])
    return upcoming


async def list_reminders(
    db: AsyncSession,
    user_id: str,
    *,
    status_filter: str | None = None,
    from_time: datetime | None = None,
    to_time: datetime | None = None,
    upcoming_hours: int | None = None,
    limit: int = 100,
) -> ReminderListResponse:
    filters: list[ColumnElement[bool]] = []
    if status_filter is not None:
        filters.append(Reminder.status == status_filter)
    if from_time is not None:
        filters.append(Reminder.remind_at >= ensure_utc(from_time))
    if to_time is not None:
        filters.append(Reminder.remind_at <= ensure_utc(to_time))

    zone = await get_user_zone(db, user_id)
    now_utc = datetime.now(UTC)

    if upcoming_hours is not None:
        upcoming = await find_upcoming_reminders(
            db,
            user_id,
            *filters,
            zone=zone,
            now=now_utc,
            window=timedelta(hours=upcoming_hours),
        )
        rows = [reminder for _, reminder in upcoming]
        total = len(rows)
        if limit >= 0:
            rows = rows[:limit]
    else:
        query = select(Reminder).where(Reminder.user_id == user_id, *filters)
        count_query = (
            select(func.count())
            .select_from(Reminder)
            .where(Reminder.user_id == user_id, *filters)
        )
        total = (await db.execute(count_query)).scalar() or 0
        if from_time is None and to_time is None:
            rows = await _upcoming_first(db, query, zone=zone, now=now_utc, limit=limit)
        else:
            result = await db.execute(query.order_by(Reminder.remind_at.asc()).limit(limit))
            rows = list(result.scalars().all())

    items = [to_reminder_out(row, zone, now_utc) for row in rows]
    return ReminderListResponse(items=items, total=total)


async def _upcoming_first(
    db: AsyncSession,
    query: Select[tuple[Reminder]],
    *,
    zone: tzinfo,
    now: datetime,
    limit: int,
) -> list[Reminder]:
    """Scheduled reminders that are still due by next time, then the rest, newest first."""
    may_be_due = (Reminder.status == "scheduled") & (
        (Reminder.remind_at >= now) | Reminder.recurrence_rule.is_not(None)
    )
    candidates = (await db.execute(query.where(may_be_due))).scalars().all()

    upcoming: list[tuple[datetime, Reminder]] = []
    for reminder in candidates:
        following = _next_times(reminder, zone, after=now, count=1)
        if following:
            upcoming.append((following[0], reminder))
    upcoming.sort(key=lambda pair: pair[0])
    rows = [reminder for _, reminder in upcoming]
    if limit >= 0:
        rows = rows[:limit]
        if len(rows) == limit:
            return rows

    others = await db.execute(
        query.where(Reminder.id.not_in([reminder.id for _, reminder in upcoming]))
        .order_by(Reminder.remind_at.desc())
        .limit(limit - len(rows) if limit >= 0 else limit)
    )
    return rows + list(others.scalars().all())


async def get_reminder(db: AsyncSession, user_id: str, reminder_id: str) -> ReminderOut:
    result = await db.execute(
        select(Reminder).where(Reminder.id == reminder_id, Reminder.user_id == user_id)
    )
    reminder = result.scalar_one_or_none()
    if reminder is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "REMINDER_NOT_FOUND",
                "message": "Reminder not found",
                "details": {},
            },
        )
    zone = await get_user_zone(db, user_id)
    return to_reminder_out(reminder, zone, datetime.now(UTC))


async def _check_note(db: AsyncSession, user_id: str, note_id: str | None) -> None:
    if note_id is None:
        return
    query = select(Note.id).where(Note.id == note_id, Note.user_id == user_id)
    if (await db.execute(query)).first() is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={"code": "NOTE_NOT_FOUND", "message": "Linked note not found", "details": {}},
        )


async def _check_debt(db: AsyncSession, user_id: str, debt_id: str | None) -> None:
    if debt_id is None:
        return
    query = select(Debt.id).where(Debt.id == debt_id, Debt.user_id == user_id)
    if (await db.execute(query)).first() is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={"code": "DEBT_NOT_FOUND", "message": "Linked debt not found", "details": {}},
        )


async def create_reminder(
    db: AsyncSession,
    user_id: str,
    req: ReminderCreate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> ReminderOut:
    if req.task_id is not None:
        task_result = await db.execute(
            select(Task).where(Task.id == req.task_id, Task.user_id == user_id)
        )
        if task_result.scalar_one_or_none() is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={
                    "code": "TASK_NOT_FOUND",
                    "message": "Linked task not found",
                    "details": {},
                },
            )

    await _check_note(db, user_id, req.note_id)
    await _check_debt(db, user_id, req.debt_id)

    zone = await get_user_zone(db, user_id)
    reminder = Reminder(
        user_id=user_id,
        task_id=req.task_id,
        note_id=req.note_id,
        debt_id=req.debt_id,
        title=req.title,
        remind_at=ensure_utc(req.remind_at),
        recurrence_rule=req.recurrence_rule,
    )
    _anchor_monthly_rule(reminder, zone)
    db.add(reminder)
    await db.flush()
    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="create_reminder",
            target_type="reminder",
            target_id=reminder.id,
            status="success",
            details={"title": reminder.title},
            commit=False,
        )
    if commit:
        await db.commit()
        await db.refresh(reminder)
    else:
        await db.flush()
    return to_reminder_out(reminder, zone, datetime.now(UTC))


def _anchor_monthly_rule(
    reminder: Reminder,
    zone: tzinfo,
    *,
    previous_rule: str | None = None,
    time_changed: bool = False,
) -> None:
    """Give a monthly rule the day of the month it repeats on.

    The previous day is kept when the reminder's local date is that day, or the
    last day of a month too short for it.
    """
    rule = parse_stored_rule(reminder.recurrence_rule)
    if rule is None or rule.frequency != "monthly":
        return
    previous = parse_stored_rule(previous_rule)
    previous_day = previous.by_month_day if previous is not None else None
    # A day sent back unchanged along with a new time does not override that time.
    if rule.by_month_day is not None and not (
        time_changed and rule.by_month_day == previous_day
    ):
        return

    remind_at = ensure_utc(reminder.remind_at)
    assert remind_at is not None
    try:
        local = remind_at.astimezone(zone).date()
    except OverflowError:
        # At the edge of the calendar the local date does not exist; use the UTC date.
        local = remind_at.date()
    day = local.day
    if previous_day is not None and month_day_on(previous_day, local) == local.day:
        day = previous_day
    reminder.recurrence_rule = replace(rule, by_month_day=day).format()


def _move_to_next_repeat(reminder: Reminder, zone: tzinfo, now: datetime) -> None:
    remind_at = ensure_utc(reminder.remind_at)
    assert remind_at is not None
    following = _next_times(reminder, zone, after=max(now, remind_at), count=1)
    if following:
        reminder.remind_at = following[0]
        reminder.status = "scheduled"


async def update_reminder(
    db: AsyncSession,
    user_id: str,
    reminder_id: str,
    req: ReminderUpdate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> ReminderOut:
    result = await db.execute(
        select(Reminder).where(Reminder.id == reminder_id, Reminder.user_id == user_id)
    )
    reminder = result.scalar_one_or_none()
    if reminder is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "REMINDER_NOT_FOUND",
                "message": "Reminder not found",
                "details": {},
            },
        )

    fields_to_set = req.model_fields_set
    if "task_id" in fields_to_set and req.task_id is not None:
        task_result = await db.execute(
            select(Task).where(Task.id == req.task_id, Task.user_id == user_id)
        )
        if task_result.scalar_one_or_none() is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={
                    "code": "TASK_NOT_FOUND",
                    "message": "Linked task not found",
                    "details": {},
                },
            )

    await _check_note(db, user_id, req.note_id)
    await _check_debt(db, user_id, req.debt_id)

    zone = await get_user_zone(db, user_id)
    previous_status = reminder.status
    previous_rule = reminder.recurrence_rule
    previous_remind_at = ensure_utc(reminder.remind_at)

    non_nullable = {"title", "remind_at", "status"}
    for field_name in fields_to_set:
        val = getattr(req, field_name)
        if val is None and field_name in non_nullable:
            continue
        if field_name == "remind_at" and val is not None:
            val = ensure_utc(val)
        setattr(reminder, field_name, val)

    time_changed = ensure_utc(reminder.remind_at) != previous_remind_at
    if time_changed or "recurrence_rule" in fields_to_set or req.status is not None:
        _anchor_monthly_rule(
            reminder, zone, previous_rule=previous_rule, time_changed=time_changed
        )
    if previous_status == "scheduled" and req.status in _FINISHING_STATUSES:
        _move_to_next_repeat(reminder, zone, datetime.now(UTC))

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="update_reminder",
            target_type="reminder",
            target_id=reminder_id,
            status="success",
            details={"updated_fields": list(fields_to_set)},
            commit=False,
        )

    if commit:
        await db.commit()
        await db.refresh(reminder)
    else:
        await db.flush()
    return to_reminder_out(reminder, zone, datetime.now(UTC))


async def delete_reminder(
    db: AsyncSession,
    user_id: str,
    reminder_id: str,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> None:
    result = await db.execute(
        select(Reminder).where(Reminder.id == reminder_id, Reminder.user_id == user_id)
    )
    reminder = result.scalar_one_or_none()
    if reminder is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "REMINDER_NOT_FOUND",
                "message": "Reminder not found",
                "details": {},
            },
        )

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="delete_reminder",
            target_type="reminder",
            target_id=reminder_id,
            status="success",
            details={"deleted_reminder_id": reminder_id},
            commit=False,
        )

    await db.delete(reminder)
    if commit:
        await db.commit()
    else:
        await db.flush()
