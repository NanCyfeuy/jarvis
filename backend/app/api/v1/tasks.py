from datetime import datetime

from fastapi import APIRouter, Query, status

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.task import (
    TaskCreate,
    TaskDetailOut,
    TaskKind,
    TaskListResponse,
    TaskOut,
    TaskPriority,
    TaskStatus,
    TaskUpdate,
)
from app.services.task import (
    create_task,
    delete_task,
    get_task_detail,
    list_tasks,
    update_task,
)

router = APIRouter(prefix="/tasks", tags=["tasks"])


@router.get("", response_model=TaskListResponse)
async def get_tasks(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    status: TaskStatus | None = None,
    priority: TaskPriority | None = None,
    project_tag: str | None = None,
    kind: TaskKind | None = None,
    due_before: datetime | None = None,
    overdue_only: bool = False,
    limit: int = Query(default=100, ge=1, le=500),
) -> TaskListResponse:
    return await list_tasks(
        db,
        current_user.id,
        status_filter=status,
        priority=priority,
        project_tag=project_tag,
        kind=kind,
        due_before=due_before,
        overdue_only=overdue_only,
        limit=limit,
    )


@router.post("", response_model=TaskOut, status_code=status.HTTP_201_CREATED)
async def post_task(
    req: TaskCreate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> TaskOut:
    return await create_task(db, current_user.id, req)


@router.get("/{task_id}", response_model=TaskDetailOut)
async def get_task_by_id(
    task_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> TaskDetailOut:
    return await get_task_detail(db, current_user.id, task_id)


@router.patch("/{task_id}", response_model=TaskOut)
async def patch_task(
    task_id: str,
    req: TaskUpdate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> TaskOut:
    return await update_task(db, current_user.id, task_id, req)


@router.delete("/{task_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_task_by_id(
    task_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    with_steps: bool = False,
) -> None:
    await delete_task(db, current_user.id, task_id, with_steps=with_steps)
