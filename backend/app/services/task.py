from datetime import UTC, datetime

from fastapi import HTTPException, status
from sqlalchemy import case, delete, func, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.productivity import Reminder, Task
from app.schemas.task import TaskCreate, TaskDetailOut, TaskListResponse, TaskOut, TaskUpdate
from app.services.audit import record_audit_log
from app.services.common import ensure_utc
from app.services.reminder import get_user_zone, to_reminder_out


async def list_tasks(
    db: AsyncSession,
    user_id: str,
    *,
    status_filter: str | None = None,
    priority: str | None = None,
    project_tag: str | None = None,
    kind: str | None = None,
    due_before: datetime | None = None,
    overdue_only: bool = False,
    limit: int = 100,
) -> TaskListResponse:
    query = select(Task).where(Task.user_id == user_id)
    count_query = select(func.count()).select_from(Task).where(Task.user_id == user_id)

    if status_filter is not None:
        query = query.where(Task.status == status_filter)
        count_query = count_query.where(Task.status == status_filter)

    if priority is not None:
        query = query.where(Task.priority == priority)
        count_query = count_query.where(Task.priority == priority)

    if project_tag is not None:
        query = query.where(Task.project_tag == project_tag)
        count_query = count_query.where(Task.project_tag == project_tag)

    if kind is not None:
        query = query.where(Task.kind == kind)
        count_query = count_query.where(Task.kind == kind)

    if overdue_only:
        now_utc = datetime.now(UTC)
        overdue_filter = (
            Task.due_at.is_not(None)
            & (Task.due_at < now_utc)
            & Task.status.not_in(["done", "archived"])
        )
        query = query.where(overdue_filter)
        count_query = count_query.where(overdue_filter)

    if due_before is not None:
        due_filter = Task.due_at.is_not(None) & (Task.due_at <= ensure_utc(due_before))
        query = query.where(due_filter)
        count_query = count_query.where(due_filter)

    total_result = await db.execute(count_query)
    total = total_result.scalar() or 0

    is_closed = case((Task.status.in_(["done", "archived"]), 1), else_=0)
    query = query.order_by(
        is_closed.asc(),
        Task.due_at.is_(None),
        Task.due_at.asc(),
        Task.created_at.desc(),
    ).limit(limit)

    result = await db.execute(query)
    items = [TaskOut.model_validate(row) for row in result.scalars().all()]
    return TaskListResponse(items=items, total=total)


async def create_task(
    db: AsyncSession,
    user_id: str,
    req: TaskCreate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> TaskOut:
    if req.parent_task_id is not None:
        parent_result = await db.execute(
            select(Task).where(Task.id == req.parent_task_id, Task.user_id == user_id)
        )
        if parent_result.scalar_one_or_none() is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={
                    "code": "TASK_NOT_FOUND",
                    "message": "Parent task not found",
                    "details": {},
                },
            )

    given_on = req.given_on
    if "given_on" not in req.model_fields_set:
        given_on = datetime.now(await get_user_zone(db, user_id)).date()
    task = Task(
        user_id=user_id,
        title=req.title,
        description=req.description,
        status=req.status,
        priority=req.priority,
        due_at=ensure_utc(req.due_at),
        project_tag=req.project_tag,
        parent_task_id=req.parent_task_id,
        kind=req.kind,
        given_on=given_on,
    )
    db.add(task)
    await db.flush()
    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="create_task",
            target_type="task",
            target_id=task.id,
            status="success",
            details={"title": task.title, "priority": task.priority},
            commit=False,
        )
    if commit:
        await db.commit()
        await db.refresh(task)
    else:
        await db.flush()
    return TaskOut.model_validate(task)


async def get_task_detail(db: AsyncSession, user_id: str, task_id: str) -> TaskDetailOut:
    result = await db.execute(select(Task).where(Task.id == task_id, Task.user_id == user_id))
    task = result.scalar_one_or_none()
    if task is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "TASK_NOT_FOUND",
                "message": "Task not found",
                "details": {},
            },
        )

    sub_result = await db.execute(
        select(Task)
        .where(Task.parent_task_id == task_id, Task.user_id == user_id)
        .order_by(
            Task.step_order.is_(None),
            Task.step_order,
            Task.due_at.is_(None),
            Task.due_at,
            Task.created_at,
        )
    )
    subtasks = [TaskOut.model_validate(row) for row in sub_result.scalars().all()]

    rem_result = await db.execute(
        select(Reminder)
        .where(Reminder.task_id == task_id, Reminder.user_id == user_id)
        .order_by(Reminder.remind_at.asc())
    )
    zone = await get_user_zone(db, user_id)
    now_utc = datetime.now(UTC)
    reminders = [to_reminder_out(row, zone, now_utc) for row in rem_result.scalars().all()]

    detail = TaskDetailOut.model_validate(task)
    detail.subtasks = subtasks
    detail.reminders = reminders
    return detail


async def _move_reminders(db: AsyncSession, task: Task) -> None:
    """Finish the coming reminders of a finished task, and set them again when it reopens."""
    is_done = task.status == "done"
    before, after = ("scheduled", "completed") if is_done else ("completed", "scheduled")
    conditions = [
        Reminder.task_id == task.id,
        Reminder.user_id == task.user_id,
        Reminder.recurrence_rule.is_(None),
        Reminder.status == before,
    ]
    if not is_done:
        conditions.append(Reminder.remind_at > datetime.now(UTC))
    await db.execute(update(Reminder).where(*conditions).values(status=after))


async def update_task(
    db: AsyncSession,
    user_id: str,
    task_id: str,
    req: TaskUpdate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> TaskOut:
    result = await db.execute(select(Task).where(Task.id == task_id, Task.user_id == user_id))
    task = result.scalar_one_or_none()
    if task is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "TASK_NOT_FOUND",
                "message": "Task not found",
                "details": {},
            },
        )

    fields_to_set = req.model_fields_set
    if "parent_task_id" in fields_to_set:
        if req.parent_task_id == task_id:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "INVALID_PARENT_TASK",
                    "message": "Task cannot be parent of itself",
                    "details": {},
                },
            )
        if req.parent_task_id is not None:
            parent_result = await db.execute(
                select(Task).where(Task.id == req.parent_task_id, Task.user_id == user_id)
            )
            if parent_result.scalar_one_or_none() is None:
                raise HTTPException(
                    status_code=status.HTTP_404_NOT_FOUND,
                    detail={
                        "code": "TASK_NOT_FOUND",
                        "message": "Parent task not found",
                        "details": {},
                    },
                )

    was_done = task.status == "done"
    non_nullable = {"title", "status", "priority", "kind"}
    for field_name in fields_to_set:
        val = getattr(req, field_name)
        if val is None and field_name in non_nullable:
            continue
        if field_name == "due_at":
            val = ensure_utc(val)
        setattr(task, field_name, val)
    if was_done != (task.status == "done"):
        await _move_reminders(db, task)

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="update_task",
            target_type="task",
            target_id=task_id,
            status="success",
            details={"updated_fields": list(fields_to_set)},
            commit=False,
        )

    if commit:
        await db.commit()
        await db.refresh(task)
    else:
        await db.flush()
    return TaskOut.model_validate(task)


async def delete_task(
    db: AsyncSession,
    user_id: str,
    task_id: str,
    *,
    with_steps: bool = False,
    record_audit: bool = True,
    commit: bool = True,
) -> None:
    """Deletes a task. Its steps become tasks of their own unless `with_steps`."""
    result = await db.execute(select(Task).where(Task.id == task_id, Task.user_id == user_id))
    task = result.scalar_one_or_none()
    if task is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "TASK_NOT_FOUND",
                "message": "Task not found",
                "details": {},
            },
        )

    gone = [task_id]
    if with_steps:
        gone += await db.scalars(
            select(Task.id).where(Task.parent_task_id == task_id, Task.user_id == user_id)
        )
    await db.execute(
        update(Task)
        .where(Task.parent_task_id.in_(gone), Task.user_id == user_id)
        .values(parent_task_id=None)
    )
    await db.execute(
        update(Reminder)
        .where(Reminder.task_id.in_(gone), Reminder.user_id == user_id)
        .values(task_id=None)
    )
    await db.execute(delete(Task).where(Task.id.in_(gone[1:]), Task.user_id == user_id))
    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="delete_task",
            target_type="task",
            target_id=task_id,
            status="success",
            details={"deleted_task_id": task_id, "deleted_steps": len(gone) - 1},
            commit=False,
        )
    await db.delete(task)
    if commit:
        await db.commit()
    else:
        await db.flush()
