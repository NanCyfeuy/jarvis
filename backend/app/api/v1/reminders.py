from datetime import datetime

from fastapi import APIRouter, Query, status

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.reminder import (
    ReminderCreate,
    ReminderListResponse,
    ReminderOut,
    ReminderStatus,
    ReminderUpdate,
)
from app.services.reminder import (
    create_reminder,
    delete_reminder,
    get_reminder,
    list_reminders,
    update_reminder,
)

router = APIRouter(prefix="/reminders", tags=["reminders"])


@router.get("", response_model=ReminderListResponse)
async def get_reminders(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    status: ReminderStatus | None = None,
    from_time: datetime | None = None,
    to_time: datetime | None = None,
    upcoming_hours: int | None = Query(default=None, ge=1, le=720),
    limit: int = Query(default=100, ge=1, le=500),
) -> ReminderListResponse:
    return await list_reminders(
        db,
        current_user.id,
        status_filter=status,
        from_time=from_time,
        to_time=to_time,
        upcoming_hours=upcoming_hours,
        limit=limit,
    )


@router.post("", response_model=ReminderOut, status_code=status.HTTP_201_CREATED)
async def post_reminder(
    req: ReminderCreate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> ReminderOut:
    return await create_reminder(db, current_user.id, req)


@router.get("/{reminder_id}", response_model=ReminderOut)
async def get_reminder_by_id(
    reminder_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> ReminderOut:
    return await get_reminder(db, current_user.id, reminder_id)


@router.patch("/{reminder_id}", response_model=ReminderOut)
async def patch_reminder(
    reminder_id: str,
    req: ReminderUpdate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> ReminderOut:
    return await update_reminder(db, current_user.id, reminder_id, req)


@router.delete("/{reminder_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_reminder_by_id(
    reminder_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> None:
    await delete_reminder(db, current_user.id, reminder_id)
