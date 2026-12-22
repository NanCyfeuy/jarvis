from datetime import datetime

from fastapi import APIRouter, HTTPException, Query, status

from app.api.deps import CurrentUserDep, DbSessionDep, SettingsDep
from app.schemas.calendar import CalendarConflictsResponse, CalendarEventListResponse
from app.services.calendar import detect_calendar_conflicts, list_calendar_events

router = APIRouter(prefix="/calendar", tags=["calendar"])


@router.get("/events", response_model=CalendarEventListResponse)
async def get_calendar_events(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
    time_min: datetime | None = None,
    time_max: datetime | None = None,
    max_results: int = Query(default=50, ge=1, le=250),
) -> CalendarEventListResponse:
    return await list_calendar_events(
        db,
        current_user.id,
        settings,
        time_min=time_min,
        time_max=time_max,
        max_results=max_results,
    )


@router.get("/conflicts", response_model=CalendarConflictsResponse)
async def get_calendar_conflicts(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
    time_min: datetime | None = None,
    time_max: datetime | None = None,
    proposed_start: datetime | None = None,
    proposed_end: datetime | None = None,
) -> CalendarConflictsResponse:
    if (proposed_start is None) != (proposed_end is None):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "INVALID_CONFLICT_QUERY",
                "message": "Both proposed_start and proposed_end must be provided together",
                "details": {},
            },
        )
    if proposed_start is not None and proposed_end is not None and proposed_end <= proposed_start:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "INVALID_CONFLICT_QUERY",
                "message": "proposed_end must be after proposed_start",
                "details": {},
            },
        )

    events_res = await list_calendar_events(
        db,
        current_user.id,
        settings,
        time_min=time_min,
        time_max=time_max,
        max_results=250,
    )
    if not events_res.connected:
        return CalendarConflictsResponse(
            connected=False,
            has_conflicts=False,
            conflicts=[],
            total=0,
        )

    conflicts = detect_calendar_conflicts(
        events_res.items,
        proposed_start=proposed_start,
        proposed_end=proposed_end,
    )
    return CalendarConflictsResponse(
        connected=True,
        has_conflicts=bool(conflicts),
        conflicts=conflicts,
        total=len(conflicts),
    )
