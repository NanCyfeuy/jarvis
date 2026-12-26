from datetime import date

from fastapi import APIRouter, status

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.habit import HabitCreate, HabitListResponse, HabitOut, HabitUpdate
from app.services.habit import (
    create_habit,
    delete_habit,
    find_habit,
    habit_out,
    list_habits,
    set_habit_day,
    update_habit,
)

router = APIRouter(prefix="/habits", tags=["habits"])


@router.get("", response_model=HabitListResponse)
async def get_habits(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    start: date | None = None,
    end: date | None = None,
) -> HabitListResponse:
    return await list_habits(db, current_user.id, start=start, end=end)


@router.post("", response_model=HabitOut, status_code=status.HTTP_201_CREATED)
async def post_habit(req: HabitCreate, current_user: CurrentUserDep, db: DbSessionDep) -> HabitOut:
    return await create_habit(db, current_user.id, req)


@router.patch("/{habit_id}", response_model=HabitOut)
async def patch_habit(
    habit_id: str, req: HabitUpdate, current_user: CurrentUserDep, db: DbSessionDep
) -> HabitOut:
    return await update_habit(db, current_user.id, habit_id, req)


@router.delete("/{habit_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_habit_by_id(
    habit_id: str, current_user: CurrentUserDep, db: DbSessionDep
) -> None:
    await delete_habit(db, current_user.id, habit_id)


async def _set_day(
    db: DbSessionDep, user_id: str, habit_id: str, day: date, done: bool
) -> HabitOut:
    await set_habit_day(db, user_id, habit_id, day, done)
    return await habit_out(db, user_id, await find_habit(db, user_id, habit_id))


@router.put("/{habit_id}/days/{day}", response_model=HabitOut)
async def put_habit_day(
    habit_id: str, day: date, current_user: CurrentUserDep, db: DbSessionDep
) -> HabitOut:
    return await _set_day(db, current_user.id, habit_id, day, True)


@router.delete("/{habit_id}/days/{day}", response_model=HabitOut)
async def delete_habit_day(
    habit_id: str, day: date, current_user: CurrentUserDep, db: DbSessionDep
) -> HabitOut:
    return await _set_day(db, current_user.id, habit_id, day, False)
