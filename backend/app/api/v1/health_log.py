"""The sleep, water and weight of the user. `/health` is about the server."""

from fastapi import APIRouter, status

from app.api.deps import CurrentUserDep, DbSessionDep
from app.models.health import SleepEntry, WeightEntry
from app.schemas.health import (
    HealthOut,
    HealthSettingsUpdate,
    SleepOut,
    SleepWrite,
    WaterChange,
    WaterOut,
    WeightOut,
    WeightWrite,
)
from app.schemas.journal import Day
from app.services import health

router = APIRouter(prefix="/health-log", tags=["health-log"])


@router.get("", response_model=HealthOut)
async def get_health_log(current_user: CurrentUserDep, db: DbSessionDep) -> HealthOut:
    return await health.get_health(db, current_user.id)


@router.patch("/settings", response_model=HealthOut)
async def patch_settings(
    req: HealthSettingsUpdate, current_user: CurrentUserDep, db: DbSessionDep
) -> HealthOut:
    return await health.update_settings(db, current_user.id, req)


@router.post("/water", response_model=WaterOut)
async def post_water(req: WaterChange, current_user: CurrentUserDep, db: DbSessionDep) -> WaterOut:
    return await health.add_water(db, current_user.id, req.day, req.change)


@router.put("/sleep/{day}", response_model=SleepOut)
async def put_sleep(
    day: Day, req: SleepWrite, current_user: CurrentUserDep, db: DbSessionDep
) -> SleepOut:
    return await health.write_sleep(db, current_user.id, day, req.start, req.end)


@router.delete("/sleep/{day}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_sleep(day: Day, current_user: CurrentUserDep, db: DbSessionDep) -> None:
    await health.delete_entry(db, SleepEntry, current_user.id, day)


@router.put("/weight/{day}", response_model=WeightOut)
async def put_weight(
    day: Day, req: WeightWrite, current_user: CurrentUserDep, db: DbSessionDep
) -> WeightOut:
    return await health.write_weight(db, current_user.id, day, req.kg)


@router.delete("/weight/{day}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_weight(day: Day, current_user: CurrentUserDep, db: DbSessionDep) -> None:
    await health.delete_entry(db, WeightEntry, current_user.id, day)
