from datetime import UTC, datetime, timedelta

from fastapi import HTTPException, status
from sqlalchemy import case, func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.productivity import Reminder, Task
from app.schemas.reminder import (
    ReminderCreate,
    ReminderListResponse,
    ReminderOut,
    ReminderUpdate,
)
from app.services.audit import record_audit_log
from app.services.common import ensure_utc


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
    query = select(Reminder).where(Reminder.user_id == user_id)
    count_query = select(func.count()).select_from(Reminder).where(Reminder.user_id == user_id)

    if status_filter is not None:
        query = query.where(Reminder.status == status_filter)
        count_query = count_query.where(Reminder.status == status_filter)

    if from_time is not None:
        f_time = ensure_utc(from_time)
        query = query.where(Reminder.remind_at >= f_time)
        count_query = count_query.where(Reminder.remind_at >= f_time)

    if to_time is not None:
        t_time = ensure_utc(to_time)
        query = query.where(Reminder.remind_at <= t_time)
        count_query = count_query.where(Reminder.remind_at <= t_time)

    if upcoming_hours is not None:
        now_utc = datetime.now(UTC)
        end_utc = now_utc + timedelta(hours=upcoming_hours)
        upcoming_filter = (Reminder.remind_at >= now_utc) & (Reminder.remind_at <= end_utc)
        query = query.where(upcoming_filter)
        count_query = count_query.where(upcoming_filter)

    total_result = await db.execute(count_query)
    total = total_result.scalar() or 0

    if from_time is None and to_time is None and upcoming_hours is None:
        now_utc = datetime.now(UTC)
        is_upcoming = (Reminder.status == "scheduled") & (Reminder.remind_at >= now_utc)
        query = query.order_by(
            case((is_upcoming, 0), else_=1).asc(),
            case((is_upcoming, Reminder.remind_at)).asc(),
            Reminder.remind_at.desc(),
        )
    else:
        query = query.order_by(Reminder.remind_at.asc())
    query = query.limit(limit)
    result = await db.execute(query)
    items = [ReminderOut.model_validate(row) for row in result.scalars().all()]
    return ReminderListResponse(items=items, total=total)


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

    reminder = Reminder(
        user_id=user_id,
        task_id=req.task_id,
        title=req.title,
        remind_at=ensure_utc(req.remind_at),
        recurrence_rule=req.recurrence_rule,
    )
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
    return ReminderOut.model_validate(reminder)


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

    non_nullable = {"title", "remind_at", "status"}
    for field_name in fields_to_set:
        val = getattr(req, field_name)
        if val is None and field_name in non_nullable:
            continue
        if field_name == "remind_at" and val is not None:
            val = ensure_utc(val)
        setattr(reminder, field_name, val)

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
    return ReminderOut.model_validate(reminder)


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
