from datetime import UTC, datetime, timedelta

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.autonomy import ActionProposal
from app.models.memory import Memory
from app.models.productivity import Reminder, Task
from app.schemas.dashboard import DashboardSummaryOut
from app.schemas.task import TaskOut
from app.services.autonomy import close_stale_proposals
from app.services.preference import get_or_create_preference
from app.services.reminder import (
    find_upcoming_reminders,
    get_user_zone,
    to_reminder_out,
)


async def get_dashboard_summary(db: AsyncSession, user_id: str) -> DashboardSummaryOut:
    await get_or_create_preference(db, user_id)
    await close_stale_proposals(db, user_id)
    zone = await get_user_zone(db, user_id)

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

    upcoming = await find_upcoming_reminders(
        db,
        user_id,
        Reminder.status == "scheduled",
        zone=zone,
        now=now_utc,
        window=timedelta(hours=48),
    )
    upcoming_reminders = [to_reminder_out(row, zone, now_utc) for _, row in upcoming]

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
