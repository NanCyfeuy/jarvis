from datetime import UTC, datetime, timedelta, tzinfo
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.autonomy import ActionProposal
from app.models.memory import Memory
from app.models.productivity import Reminder, Task
from app.schemas.dashboard import DashboardSummaryOut
from app.schemas.reminder import ReminderOut
from app.schemas.task import TaskOut
from app.services.preference import get_or_create_preference


async def get_dashboard_summary(db: AsyncSession, user_id: str) -> DashboardSummaryOut:
    pref = await get_or_create_preference(db, user_id)

    zone: tzinfo
    try:
        if not pref.timezone or pref.timezone.upper() == "UTC":
            zone = UTC
        else:
            zone = ZoneInfo(pref.timezone)
    except (ZoneInfoNotFoundError, KeyError, ValueError):
        zone = UTC

    now_utc = datetime.now(UTC)
    now_local = now_utc.astimezone(zone)
    start_of_today_local = now_local.replace(hour=0, minute=0, second=0, microsecond=0)
    end_of_today_local = start_of_today_local + timedelta(days=1)
    start_of_today_utc = start_of_today_local.astimezone(UTC)
    end_of_today_utc = end_of_today_local.astimezone(UTC)

    today_tasks_query = (
        select(Task)
        .where(
            Task.user_id == user_id,
            Task.status.not_in(["done", "archived"]),
            Task.due_at.is_not(None),
            Task.due_at >= start_of_today_utc,
            Task.due_at < end_of_today_utc,
        )
        .order_by(Task.due_at.asc())
    )
    today_tasks_result = await db.execute(today_tasks_query)
    today_tasks = [TaskOut.model_validate(row) for row in today_tasks_result.scalars().all()]

    overdue_count_query = (
        select(func.count())
        .select_from(Task)
        .where(
            Task.user_id == user_id,
            Task.status.not_in(["done", "archived"]),
            Task.due_at.is_not(None),
            Task.due_at < now_utc,
        )
    )
    overdue_count = (await db.execute(overdue_count_query)).scalar() or 0

    upcoming_reminders_query = (
        select(Reminder)
        .where(
            Reminder.user_id == user_id,
            Reminder.status == "scheduled",
            Reminder.remind_at >= now_utc,
            Reminder.remind_at <= now_utc + timedelta(hours=48),
        )
        .order_by(Reminder.remind_at.asc())
    )
    upcoming_reminders_result = await db.execute(upcoming_reminders_query)
    upcoming_reminders = [
        ReminderOut.model_validate(row)
        for row in upcoming_reminders_result.scalars().all()
    ]

    approvals_query = (
        select(func.count())
        .select_from(ActionProposal)
        .where(
            ActionProposal.user_id == user_id,
            ActionProposal.status == "pending",
        )
    )
    pending_approvals_count = (await db.execute(approvals_query)).scalar() or 0

    memories_query = (
        select(func.count())
        .select_from(Memory)
        .where(
            Memory.user_id == user_id,
            Memory.is_active == True,  # noqa: E712
        )
    )
    active_memories_count = (await db.execute(memories_query)).scalar() or 0

    return DashboardSummaryOut(
        today_tasks=today_tasks,
        overdue_count=overdue_count,
        upcoming_reminders=upcoming_reminders,
        pending_approvals_count=pending_approvals_count,
        active_memories_count=active_memories_count,
    )
