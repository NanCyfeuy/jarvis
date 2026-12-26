from fastapi import APIRouter, HTTPException, Query, Request, status

from app.api.deps import CurrentUserDep, DbSessionDep, SettingsDep
from app.schemas.routine import (
    DeviceWorkResponse,
    RoutineCreate,
    RoutineExecuteRequest,
    RoutineListResponse,
    RoutineOut,
    RoutinePresetListResponse,
    RoutineRunListResponse,
    RoutineRunOut,
    RoutineUpdate,
)
from app.services.finance_recurring import run_due_recurring_transactions
from app.services.routine import (
    create_routine,
    delete_routine,
    execute_routine,
    get_routine,
    install_preset_routine,
    list_presets,
    list_routine_runs,
    list_routines,
    update_routine,
)
from app.services.routine_scheduler import get_next_wake_up, run_due_scheduled_routines

router = APIRouter(prefix="/routines", tags=["routines"])


@router.get("", response_model=RoutineListResponse)
async def get_routines(
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> RoutineListResponse:
    return await list_routines(db, current_user.id)


@router.post("", response_model=RoutineOut, status_code=status.HTTP_201_CREATED)
async def post_routine(
    req: RoutineCreate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> RoutineOut:
    return await create_routine(db, current_user.id, req)


@router.get("/presets", response_model=RoutinePresetListResponse)
async def get_routine_presets(
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> RoutinePresetListResponse:
    return await list_presets(db, current_user.id)


@router.post("/presets/{slug}/install", response_model=RoutineOut)
async def post_install_routine_preset(
    slug: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> RoutineOut:
    return await install_preset_routine(db, current_user.id, slug)


@router.post("/run-due", response_model=RoutineRunListResponse)
async def post_run_due_routines(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> RoutineRunListResponse:
    runs = await run_due_scheduled_routines(db, settings, user_id=current_user.id)
    return RoutineRunListResponse(items=runs, total=len(runs))


@router.post("/device-work", response_model=DeviceWorkResponse)
async def post_device_work(
    request: Request,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> DeviceWorkResponse:
    """Finish everything that is due, while Android lets the closed app work."""
    if not settings.jarvis_on_device:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "NOT_ON_DEVICE",
                "message": "A server runs due work on its own",
                "details": {},
            },
        )
    # The server's own loop starts with a tick. Android may freeze the app after this answer, so
    # it waits until that tick has finished too.
    async with request.app.state.routine_tick_lock:
        runs = await run_due_scheduled_routines(db, settings, user_id=current_user.id)
        recurring = await run_due_recurring_transactions(db, user_id=current_user.id)
    return DeviceWorkResponse(
        routine_runs=len(runs),
        transactions_created=recurring.created,
        next_wake_up_at=await get_next_wake_up(db, current_user.id),
    )


@router.get("/{routine_id}", response_model=RoutineOut)
async def get_routine_by_id(
    routine_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> RoutineOut:
    return await get_routine(db, current_user.id, routine_id)


@router.patch("/{routine_id}", response_model=RoutineOut)
async def patch_routine(
    routine_id: str,
    req: RoutineUpdate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> RoutineOut:
    return await update_routine(db, current_user.id, routine_id, req)


@router.delete("/{routine_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_routine_by_id(
    routine_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> None:
    await delete_routine(db, current_user.id, routine_id)


@router.post("/{routine_id}/run", response_model=RoutineRunOut)
async def post_run_routine(
    routine_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
    req: RoutineExecuteRequest | None = None,
) -> RoutineRunOut:
    body = req or RoutineExecuteRequest()
    return await execute_routine(
        db,
        current_user.id,
        routine_id,
        settings,
        dry_run=body.dry_run,
        conversation_id=body.conversation_id,
        triggered_by="manual",
    )


@router.get("/{routine_id}/runs", response_model=RoutineRunListResponse)
async def get_routine_runs(
    routine_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    limit: int = Query(default=20, ge=1, le=100),
) -> RoutineRunListResponse:
    return await list_routine_runs(db, current_user.id, routine_id, limit=limit)
