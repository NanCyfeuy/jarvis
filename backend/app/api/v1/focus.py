from fastapi import APIRouter, status

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.focus import FocusLengths, FocusOut, FocusPeriod, FocusStart, FocusStats
from app.services import focus as service

router = APIRouter(prefix="/focus", tags=["focus"])


@router.get("", response_model=FocusOut)
async def get_focus(current_user: CurrentUserDep, db: DbSessionDep) -> FocusOut:
    return await service.get_focus(db, current_user.id)


@router.post("/start", response_model=FocusOut, status_code=status.HTTP_201_CREATED)
async def post_start(req: FocusStart, current_user: CurrentUserDep, db: DbSessionDep) -> FocusOut:
    await service.start_focus(db, current_user.id, req)
    return await service.get_focus(db, current_user.id)


@router.post("/pause", response_model=FocusOut)
async def post_pause(current_user: CurrentUserDep, db: DbSessionDep) -> FocusOut:
    await service.pause_focus(db, current_user.id)
    return await service.get_focus(db, current_user.id)


@router.post("/resume", response_model=FocusOut)
async def post_resume(current_user: CurrentUserDep, db: DbSessionDep) -> FocusOut:
    await service.resume_focus(db, current_user.id)
    return await service.get_focus(db, current_user.id)


@router.post("/stop", response_model=FocusOut)
async def post_stop(current_user: CurrentUserDep, db: DbSessionDep) -> FocusOut:
    await service.stop_focus(db, current_user.id)
    return await service.get_focus(db, current_user.id)


@router.post("/restart", response_model=FocusOut)
async def post_restart(current_user: CurrentUserDep, db: DbSessionDep) -> FocusOut:
    await service.restart_focus(db, current_user.id)
    return await service.get_focus(db, current_user.id)


@router.put("/lengths", response_model=FocusOut)
async def put_lengths(
    req: FocusLengths, current_user: CurrentUserDep, db: DbSessionDep
) -> FocusOut:
    await service.set_lengths(db, current_user.id, req)
    return await service.get_focus(db, current_user.id)


@router.get("/stats", response_model=FocusStats)
async def get_stats(
    current_user: CurrentUserDep, db: DbSessionDep, period: FocusPeriod = "week"
) -> FocusStats:
    return await service.get_focus_stats(db, current_user.id, period)


@router.delete("/sessions/{session_id}", response_model=FocusOut)
async def delete_session_by_id(
    session_id: str, current_user: CurrentUserDep, db: DbSessionDep
) -> FocusOut:
    await service.delete_session(db, current_user.id, session_id)
    return await service.get_focus(db, current_user.id)
