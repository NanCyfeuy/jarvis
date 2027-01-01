from datetime import datetime

from fastapi import APIRouter, HTTPException, Query, status

from app.api.deps import CurrentUserDep, DbSessionDep, SettingsDep
from app.schemas.calendar import CalendarConflictsResponse, CalendarEventListResponse
from app.schemas.device_calendar import (
    DeviceCalendarConnect,
    DeviceChanges,
    DeviceReport,
    DeviceReportResult,
)
from app.schemas.integration import IntegrationConnectionOut
from app.services.calendar import detect_calendar_conflicts
from app.services.device_calendar import (
    connect_device_calendar,
    list_device_changes,
    take_device_report,
)
from app.services.schedule import list_schedule

router = APIRouter(prefix="/calendar", tags=["calendar"])


@router.get("/events", response_model=CalendarEventListResponse)
async def get_calendar_events(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
    time_min: datetime | None = None,
    time_max: datetime | None = None,
    max_results: int = Query(default=50, ge=1, le=250),
    # Only the events of JARVIS, which need no network.
    only_own: bool = False,
) -> CalendarEventListResponse:
    return await list_schedule(
        db,
        current_user.id,
        None if only_own else settings,
        time_min=time_min,
        time_max=time_max,
        max_results=max_results,
        sync=True,
    )


@router.put("/device", response_model=IntegrationConnectionOut)
async def put_device_calendar(
    req: DeviceCalendarConnect,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> IntegrationConnectionOut:
    return await connect_device_calendar(db, current_user.id, req, settings)


@router.get("/device/changes", response_model=DeviceChanges)
async def get_device_changes(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
    installation_id: str = Query(min_length=8, max_length=64),
) -> DeviceChanges:
    return await list_device_changes(db, current_user.id, settings, installation_id)


@router.post("/device/report", response_model=DeviceReportResult)
async def post_device_report(
    req: DeviceReport,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> DeviceReportResult:
    return await take_device_report(db, current_user.id, settings, req)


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

    events_res = await list_schedule(
        db,
        current_user.id,
        settings,
        time_min=time_min,
        time_max=time_max,
        max_results=250,
    )
    conflicts = detect_calendar_conflicts(
        events_res.items,
        proposed_start=proposed_start,
        proposed_end=proposed_end,
    )
    return CalendarConflictsResponse(
        connected=events_res.connected,
        has_conflicts=bool(conflicts),
        conflicts=conflicts,
        total=len(conflicts),
    )
