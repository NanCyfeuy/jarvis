import asyncio
from datetime import UTC, datetime, timedelta, tzinfo
from typing import Any
from urllib.parse import quote, urljoin

import httpx
from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.core.url_safety import validate_ics_url_async
from app.models.integration import IntegrationConnection
from app.schemas.calendar import (
    CalendarConflictItem,
    CalendarEventCreatePayload,
    CalendarEventDeletePayload,
    CalendarEventListResponse,
    CalendarEventOut,
    CalendarEventUpdatePayload,
)
from app.services.common import ensure_utc, resolve_timezone
from app.services.ics_feed import NotACalendarError, parse_ics_events
from app.services.integration import _sanitize_error_text, get_valid_credentials
from app.services.preference import get_user_preferences

GOOGLE_CALENDAR_EVENTS_URL = (
    "https://www.googleapis.com/calendar/v3/calendars/primary/events"
)

_REDIRECT_STATUS_CODES = frozenset({301, 302, 303, 307, 308})


async def _fetch_ics_with_safe_redirects(
    client: httpx.AsyncClient,
    ics_url: str,
    *,
    allow_private: bool,
    max_redirects: int = 3,
) -> httpx.Response:
    current_url = ics_url
    for _ in range(max_redirects + 1):
        resp = await client.get(current_url, follow_redirects=False)
        if resp.status_code not in _REDIRECT_STATUS_CODES:
            return resp
        location = resp.headers.get("location")
        if not location:
            return resp
        next_url = urljoin(current_url, location.strip())
        current_url = await validate_ics_url_async(next_url, allow_private=allow_private)
    raise HTTPException(
        status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
        detail={
            "code": "CALENDAR_UPSTREAM_UNAVAILABLE",
            "message": "Calendar feed exceeded maximum redirect limit",
            "details": {"provider": "google_calendar"},
        },
    )


def _parse_google_datetime(
    raw: dict[str, Any] | None,
    default_tz: tzinfo,
) -> tuple[datetime, bool] | None:
    if not isinstance(raw, dict):
        return None
    dt_str = raw.get("dateTime")
    if isinstance(dt_str, str) and dt_str.strip():
        try:
            parsed = datetime.fromisoformat(dt_str.strip().replace("Z", "+00:00"))
            if parsed.tzinfo is None:
                parsed = parsed.replace(tzinfo=default_tz)
            return parsed, False
        except ValueError:
            return None
    date_str = raw.get("date")
    if isinstance(date_str, str) and date_str.strip():
        try:
            parsed = datetime.strptime(date_str.strip()[:10], "%Y-%m-%d").replace(tzinfo=default_tz)
            return parsed, True
        except ValueError:
            return None
    return None


def _parse_google_event(
    item: dict[str, Any],
    default_tz: tzinfo,
) -> CalendarEventOut | None:
    if str(item.get("status") or "").lower() == "cancelled":
        return None
    parsed_start = _parse_google_datetime(item.get("start"), default_tz)
    if parsed_start is None:
        return None
    start_dt, all_day = parsed_start
    parsed_end = _parse_google_datetime(item.get("end"), default_tz)
    if parsed_end is not None:
        end_dt = parsed_end[0]
    else:
        end_dt = start_dt + (timedelta(days=1) if all_day else timedelta(hours=1))

    return CalendarEventOut(
        id=str(item.get("id") or ""),
        summary=str(item.get("summary") or "(No title)"),
        description=item.get("description") if isinstance(item.get("description"), str) else None,
        location=item.get("location") if isinstance(item.get("location"), str) else None,
        start=start_dt,
        end=end_dt,
        all_day=all_day,
        html_link=item.get("htmlLink") if isinstance(item.get("htmlLink"), str) else None,
        source="google_calendar",
    )


def _phone_events(
    creds: dict[str, Any], start: datetime, end: datetime, zone: tzinfo
) -> list[CalendarEventOut]:
    """What the app read last from the calendar of the phone, between two moments."""
    events: list[CalendarEventOut] = []
    for item in creds.get("instances") or []:
        first = datetime.fromtimestamp(item["begin_ms"] / 1000, UTC)
        last = datetime.fromtimestamp(item["end_ms"] / 1000, UTC)
        if item.get("all_day"):
            # Written as midnight UTC, and meant as a day.
            first = datetime.combine(first.date(), datetime.min.time(), zone)
            last = datetime.combine(last.date(), datetime.min.time(), zone)
        if first >= end or last <= start:
            continue
        events.append(
            CalendarEventOut(
                id=f"device:{item['row']}:{item['begin_ms']}",
                summary=item.get("title") or "(No title)",
                description=item.get("note") or None,
                location=item.get("place") or None,
                start=first.astimezone(zone),
                end=last.astimezone(zone),
                all_day=bool(item.get("all_day")),
                source="phone",
            )
        )
    events.sort(key=lambda event: (event.start.astimezone(UTC), event.summary))
    return events


async def list_calendar_events(
    db: AsyncSession,
    user_id: str,
    settings: Settings,
    *,
    time_min: datetime | None = None,
    time_max: datetime | None = None,
    max_results: int = 50,
    http_client: httpx.AsyncClient | None = None,
) -> CalendarEventListResponse:
    conn = (
        await db.execute(
            select(IntegrationConnection).where(
                IntegrationConnection.user_id == user_id,
                IntegrationConnection.provider == "google_calendar",
            )
        )
    ).scalar_one_or_none()
    if conn is None or conn.status == "disconnected":
        return CalendarEventListResponse(
            connected=False,
            auth_type=None,
            items=[],
            total=0,
        )

    pref = await get_user_preferences(db, user_id)
    user_tz, _ = resolve_timezone(pref.timezone)

    now_utc = datetime.now(UTC)
    effective_min = ensure_utc(time_min) or now_utc
    effective_max = ensure_utc(time_max) or (effective_min + timedelta(days=7))

    creds = await get_valid_credentials(
        db,
        user_id,
        "google_calendar",
        settings,
        http_client=http_client,
    )

    if conn.auth_type == "device":
        events = _phone_events(creds, effective_min, effective_max, user_tz)[:max_results]
        return CalendarEventListResponse(
            connected=True,
            auth_type="device",
            items=events,
            total=len(events),
        )

    if conn.auth_type == "ics_url":
        ics_url = str(creds.get("ics_url") or "").strip()
        if not ics_url:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail={
                    "code": "CALENDAR_UPSTREAM_UNAVAILABLE",
                    "message": "Calendar ICS URL credential is empty",
                    "details": {"provider": "google_calendar"},
                },
            )
        allow_private = settings.allow_private_ics_urls
        ics_url = await validate_ics_url_async(ics_url, allow_private=allow_private)
        try:
            if http_client is not None:
                if allow_private:
                    resp = await http_client.get(ics_url)
                else:
                    resp = await _fetch_ics_with_safe_redirects(
                        http_client,
                        ics_url,
                        allow_private=False,
                    )
            else:
                if allow_private:
                    async with httpx.AsyncClient(timeout=15.0, follow_redirects=True) as client:
                        resp = await client.get(ics_url)
                else:
                    async with httpx.AsyncClient(timeout=15.0, follow_redirects=False) as client:
                        resp = await _fetch_ics_with_safe_redirects(
                            client,
                            ics_url,
                            allow_private=False,
                        )
        except httpx.HTTPError as err:
            sanitized = _sanitize_error_text(str(err), (ics_url,))
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail={
                    "code": "CALENDAR_UPSTREAM_UNAVAILABLE",
                    "message": f"Calendar feed fetch failed: {sanitized}",
                    "details": {"provider": "google_calendar"},
                },
            ) from err

        if resp.status_code >= 400:
            sanitized = _sanitize_error_text(
                f"HTTP {resp.status_code}: {resp.text}",
                (ics_url,),
            )
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail={
                    "code": "CALENDAR_UPSTREAM_UNAVAILABLE",
                    "message": sanitized,
                    "details": {"provider": "google_calendar"},
                },
            )

        try:
            parsed_events = await asyncio.to_thread(
                parse_ics_events,
                resp.text,
                time_min=effective_min,
                time_max=effective_max,
                default_tz=user_tz,
            )
        except NotACalendarError as err:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail={
                    "code": "CALENDAR_UPSTREAM_UNAVAILABLE",
                    "message": "The calendar link did not return a calendar",
                    "details": {"provider": "google_calendar"},
                },
            ) from err
        events = parsed_events[:max_results]
        return CalendarEventListResponse(
            connected=True,
            auth_type="ics_url",
            items=events,
            total=len(events),
        )

    if conn.auth_type == "oauth2":
        access_token = str(creds.get("access_token") or "")
        params = {
            "singleEvents": "true",
            "orderBy": "startTime",
            "timeMin": effective_min.isoformat(),
            "timeMax": effective_max.isoformat(),
            "maxResults": str(max_results),
        }
        headers = {"Authorization": f"Bearer {access_token}"}
        try:
            if http_client is not None:
                resp = await http_client.get(
                    GOOGLE_CALENDAR_EVENTS_URL, params=params, headers=headers
                )
            else:
                async with httpx.AsyncClient(timeout=15.0) as client:
                    resp = await client.get(
                        GOOGLE_CALENDAR_EVENTS_URL, params=params, headers=headers
                    )
        except httpx.HTTPError as err:
            sanitized = _sanitize_error_text(str(err), (access_token,))
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail={
                    "code": "CALENDAR_UPSTREAM_UNAVAILABLE",
                    "message": f"Google Calendar request failed: {sanitized}",
                    "details": {"provider": "google_calendar"},
                },
            ) from err

        if resp.status_code >= 400:
            sanitized = _sanitize_error_text(
                f"HTTP {resp.status_code}: {resp.text}",
                (access_token,),
            )
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail={
                    "code": "CALENDAR_UPSTREAM_UNAVAILABLE",
                    "message": sanitized,
                    "details": {"provider": "google_calendar"},
                },
            )

        try:
            payload = resp.json()
        except ValueError as err:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail={
                    "code": "CALENDAR_UPSTREAM_UNAVAILABLE",
                    "message": "Invalid JSON returned by Google Calendar API",
                    "details": {"provider": "google_calendar"},
                },
            ) from err

        raw_items = payload.get("items") if isinstance(payload, dict) else []
        events: list[CalendarEventOut] = []
        if isinstance(raw_items, list):
            for raw_item in raw_items:
                if isinstance(raw_item, dict):
                    parsed = _parse_google_event(raw_item, user_tz)
                    if parsed is not None:
                        events.append(parsed)
        events.sort(
            key=lambda e: (ensure_utc(e.start) or datetime.min.replace(tzinfo=UTC), e.summary)
        )
        events = events[:max_results]
        return CalendarEventListResponse(
            connected=True,
            auth_type="oauth2",
            items=events,
            total=len(events),
        )

    raise HTTPException(
        status_code=status.HTTP_400_BAD_REQUEST,
        detail={
            "code": "UNSUPPORTED_CALENDAR_AUTH_TYPE",
            "message": f"Unsupported Google Calendar auth type '{conn.auth_type}'",
            "details": {"provider": "google_calendar", "auth_type": conn.auth_type},
        },
    )


def _compute_overlap(
    start_a: datetime,
    end_a: datetime,
    start_b: datetime,
    end_b: datetime,
) -> tuple[datetime, datetime, int] | None:
    a_start = ensure_utc(start_a)
    a_end = ensure_utc(end_a)
    b_start = ensure_utc(start_b)
    b_end = ensure_utc(end_b)
    if a_start is None or a_end is None or b_start is None or b_end is None:
        return None
    ov_start = max(a_start, b_start)
    ov_end = min(a_end, b_end)
    if ov_end <= ov_start:
        return None
    minutes = max(1, int((ov_end - ov_start).total_seconds() // 60))
    return ov_start, ov_end, minutes


def detect_calendar_conflicts(
    events: list[CalendarEventOut],
    *,
    proposed_start: datetime | None = None,
    proposed_end: datetime | None = None,
) -> list[CalendarConflictItem]:
    timed_events = [e for e in events if not e.all_day]
    timed_events.sort(
        key=lambda e: (ensure_utc(e.start) or datetime.min.replace(tzinfo=UTC), e.summary)
    )
    conflicts: list[CalendarConflictItem] = []

    if proposed_start is not None and proposed_end is not None:
        for ev in timed_events:
            overlap = _compute_overlap(ev.start, ev.end, proposed_start, proposed_end)
            if overlap is not None:
                ov_start, ov_end, mins = overlap
                conflicts.append(
                    CalendarConflictItem(
                        event_a=ev,
                        event_b=None,
                        overlap_start=ov_start,
                        overlap_end=ov_end,
                        overlap_minutes=mins,
                    )
                )
        return conflicts

    for i in range(len(timed_events)):
        ev_a = timed_events[i]
        for j in range(i + 1, len(timed_events)):
            ev_b = timed_events[j]
            overlap = _compute_overlap(ev_a.start, ev_a.end, ev_b.start, ev_b.end)
            if overlap is not None:
                ov_start, ov_end, mins = overlap
                conflicts.append(
                    CalendarConflictItem(
                        event_a=ev_a,
                        event_b=ev_b,
                        overlap_start=ov_start,
                        overlap_end=ov_end,
                        overlap_minutes=mins,
                    )
                )
    return conflicts


async def require_oauth_calendar_token(
    db: AsyncSession,
    user_id: str,
    settings: Settings,
    *,
    http_client: httpx.AsyncClient | None = None,
) -> str:
    conn = (
        await db.execute(
            select(IntegrationConnection).where(
                IntegrationConnection.user_id == user_id,
                IntegrationConnection.provider == "google_calendar",
            )
        )
    ).scalar_one_or_none()
    if conn is None or conn.status == "disconnected":
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "INTEGRATION_NOT_CONNECTED",
                "message": "Google Calendar is not connected",
                "details": {"provider": "google_calendar"},
            },
        )
    if conn.auth_type != "oauth2":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "CALENDAR_READ_ONLY",
                "message": (
                    "The calendar of the phone is changed in the app, or by adding an activity."
                    if conn.auth_type == "device"
                    else "Google Calendar connection is read-only (ICS URL). "
                    "Connect via OAuth2 to modify calendar events."
                ),
                "details": {"provider": "google_calendar", "auth_type": conn.auth_type},
            },
        )
    creds = await get_valid_credentials(
        db,
        user_id,
        "google_calendar",
        settings,
        http_client=http_client,
        commit=False,
    )
    access_token = str(creds.get("access_token") or "")
    if not access_token:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={
                "code": "INTEGRATION_REAUTH_REQUIRED",
                "message": "Google Calendar access token is missing",
                "details": {"provider": "google_calendar"},
            },
        )
    return access_token


async def execute_create_calendar_event(
    db: AsyncSession,
    user_id: str,
    payload: dict[str, Any],
    settings: Settings,
    *,
    http_client: httpx.AsyncClient | None = None,
) -> dict[str, Any]:
    req = CalendarEventCreatePayload.model_validate(payload)
    access_token = await require_oauth_calendar_token(
        db, user_id, settings, http_client=http_client
    )

    body: dict[str, Any] = {
        "summary": req.summary,
        "start": (
            {"date": req.start.date().isoformat()}
            if req.all_day
            else {"dateTime": req.start.isoformat()}
        ),
        "end": (
            {"date": req.end.date().isoformat()}
            if req.all_day
            else {"dateTime": req.end.isoformat()}
        ),
    }
    if req.description is not None:
        body["description"] = req.description
    if req.location is not None:
        body["location"] = req.location

    headers = {"Authorization": f"Bearer {access_token}"}
    try:
        if http_client is not None:
            resp = await http_client.post(GOOGLE_CALENDAR_EVENTS_URL, json=body, headers=headers)
        else:
            async with httpx.AsyncClient(timeout=15.0) as client:
                resp = await client.post(GOOGLE_CALENDAR_EVENTS_URL, json=body, headers=headers)
    except httpx.HTTPError as err:
        sanitized = _sanitize_error_text(str(err), (access_token,))
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "code": "CALENDAR_UPSTREAM_UNAVAILABLE",
                "message": f"Google Calendar create failed: {sanitized}",
                "details": {"provider": "google_calendar"},
            },
        ) from err

    if resp.status_code >= 400:
        sanitized = _sanitize_error_text(
            f"HTTP {resp.status_code}: {resp.text}",
            (access_token,),
        )
        raise HTTPException(
            status_code=(
                status.HTTP_503_SERVICE_UNAVAILABLE
                if resp.status_code >= 500
                else status.HTTP_400_BAD_REQUEST
            ),
            detail={
                "code": (
                    "CALENDAR_UPSTREAM_UNAVAILABLE"
                    if resp.status_code >= 500
                    else "CALENDAR_API_ERROR"
                ),
                "message": sanitized,
                "details": {"provider": "google_calendar"},
            },
        )

    data = resp.json() if resp.content else {}
    return {
        "event_id": data.get("id"),
        "summary": data.get("summary", req.summary),
        "html_link": data.get("htmlLink"),
        "start": data.get("start"),
        "end": data.get("end"),
    }


async def execute_update_calendar_event(
    db: AsyncSession,
    user_id: str,
    payload: dict[str, Any],
    settings: Settings,
    *,
    http_client: httpx.AsyncClient | None = None,
) -> dict[str, Any]:
    req = CalendarEventUpdatePayload.model_validate(payload)
    access_token = await require_oauth_calendar_token(
        db, user_id, settings, http_client=http_client
    )

    body: dict[str, Any] = {}
    if req.summary is not None:
        body["summary"] = req.summary
    if req.description is not None:
        body["description"] = req.description
    if req.location is not None:
        body["location"] = req.location
    if req.start is not None:
        body["start"] = (
            {"date": req.start.date().isoformat()}
            if req.all_day
            else {"dateTime": req.start.isoformat()}
        )
    if req.end is not None:
        body["end"] = (
            {"date": req.end.date().isoformat()}
            if req.all_day
            else {"dateTime": req.end.isoformat()}
        )

    url = f"{GOOGLE_CALENDAR_EVENTS_URL}/{quote(req.event_id, safe='')}"
    headers = {"Authorization": f"Bearer {access_token}"}
    try:
        if http_client is not None:
            resp = await http_client.patch(url, json=body, headers=headers)
        else:
            async with httpx.AsyncClient(timeout=15.0) as client:
                resp = await client.patch(url, json=body, headers=headers)
    except httpx.HTTPError as err:
        sanitized = _sanitize_error_text(str(err), (access_token,))
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "code": "CALENDAR_UPSTREAM_UNAVAILABLE",
                "message": f"Google Calendar update failed: {sanitized}",
                "details": {"provider": "google_calendar"},
            },
        ) from err

    if resp.status_code >= 400:
        sanitized = _sanitize_error_text(
            f"HTTP {resp.status_code}: {resp.text}",
            (access_token,),
        )
        raise HTTPException(
            status_code=(
                status.HTTP_503_SERVICE_UNAVAILABLE
                if resp.status_code >= 500
                else status.HTTP_400_BAD_REQUEST
            ),
            detail={
                "code": (
                    "CALENDAR_UPSTREAM_UNAVAILABLE"
                    if resp.status_code >= 500
                    else "CALENDAR_API_ERROR"
                ),
                "message": sanitized,
                "details": {"provider": "google_calendar"},
            },
        )

    data = resp.json() if resp.content else {}
    return {
        "event_id": data.get("id", req.event_id),
        "summary": data.get("summary", req.summary),
        "html_link": data.get("htmlLink"),
        "start": data.get("start"),
        "end": data.get("end"),
    }


async def execute_delete_calendar_event(
    db: AsyncSession,
    user_id: str,
    payload: dict[str, Any],
    settings: Settings,
    *,
    http_client: httpx.AsyncClient | None = None,
) -> dict[str, Any]:
    req = CalendarEventDeletePayload.model_validate(payload)
    access_token = await require_oauth_calendar_token(
        db, user_id, settings, http_client=http_client
    )

    url = f"{GOOGLE_CALENDAR_EVENTS_URL}/{quote(req.event_id, safe='')}"
    headers = {"Authorization": f"Bearer {access_token}"}
    try:
        if http_client is not None:
            resp = await http_client.delete(url, headers=headers)
        else:
            async with httpx.AsyncClient(timeout=15.0) as client:
                resp = await client.delete(url, headers=headers)
    except httpx.HTTPError as err:
        sanitized = _sanitize_error_text(str(err), (access_token,))
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "code": "CALENDAR_UPSTREAM_UNAVAILABLE",
                "message": f"Google Calendar delete failed: {sanitized}",
                "details": {"provider": "google_calendar"},
            },
        ) from err

    if resp.status_code >= 400:
        sanitized = _sanitize_error_text(
            f"HTTP {resp.status_code}: {resp.text}",
            (access_token,),
        )
        raise HTTPException(
            status_code=(
                status.HTTP_503_SERVICE_UNAVAILABLE
                if resp.status_code >= 500
                else status.HTTP_400_BAD_REQUEST
            ),
            detail={
                "code": (
                    "CALENDAR_UPSTREAM_UNAVAILABLE"
                    if resp.status_code >= 500
                    else "CALENDAR_API_ERROR"
                ),
                "message": sanitized,
                "details": {"provider": "google_calendar"},
            },
        )

    return {
        "event_id": req.event_id,
        "deleted": True,
    }
