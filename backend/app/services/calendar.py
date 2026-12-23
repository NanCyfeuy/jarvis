import re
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
from app.services.integration import _sanitize_error_text, get_valid_credentials
from app.services.preference import get_user_preferences

GOOGLE_CALENDAR_EVENTS_URL = (
    "https://www.googleapis.com/calendar/v3/calendars/primary/events"
)

_ICS_UNESCAPE_RE = re.compile(r"\\([\\,;nN])")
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


def _unescape_ics_text(value: str) -> str:
    def _replace(match: re.Match[str]) -> str:
        ch = match.group(1)
        if ch in ("n", "N"):
            return "\n"
        return ch

    return _ICS_UNESCAPE_RE.sub(_replace, value)


def _unfold_ics_lines(ics_text: str) -> list[str]:
    normalized = ics_text.replace("\r\n", "\n").replace("\r", "\n")
    unfolded = re.sub(r"\n[ \t]", "", normalized)
    return unfolded.split("\n")


def _parse_ics_datetime(
    raw_value: str,
    params: dict[str, str],
    default_tz: tzinfo,
) -> tuple[datetime, bool] | None:
    value = raw_value.strip()
    if not value:
        return None

    is_date_only = params.get("VALUE", "").upper() == "DATE" or (
        len(value) == 8 and value.isdigit()
    )
    if is_date_only:
        try:
            dt = datetime.strptime(value[:8], "%Y%m%d").replace(tzinfo=default_tz)
            return dt, True
        except ValueError:
            return None

    if value.endswith("Z"):
        try:
            dt = datetime.strptime(value, "%Y%m%dT%H%M%SZ").replace(tzinfo=UTC)
            return dt, False
        except ValueError:
            return None

    tz_param = params.get("TZID")
    target_tz = resolve_timezone(tz_param)[0] if tz_param else default_tz
    try:
        dt = datetime.strptime(value, "%Y%m%dT%H%M%S").replace(tzinfo=target_tz)
        return dt, False
    except ValueError:
        return None


def parse_ics_events(
    ics_text: str,
    *,
    time_min: datetime | None = None,
    time_max: datetime | None = None,
    default_tz: tzinfo = UTC,
) -> list[CalendarEventOut]:
    lines = _unfold_ics_lines(ics_text)
    min_utc = ensure_utc(time_min)
    max_utc = ensure_utc(time_max)

    events: list[CalendarEventOut] = []
    in_vevent = False
    props: dict[str, tuple[str, dict[str, str]]] = {}
    event_idx = 0

    for line in lines:
        stripped = line.strip()
        upper = stripped.upper()
        if upper == "BEGIN:VEVENT":
            in_vevent = True
            props = {}
            continue
        if upper == "END:VEVENT":
            if in_vevent:
                event_idx += 1
                status_entry = props.get("STATUS")
                if status_entry and status_entry[0].strip().upper() == "CANCELLED":
                    in_vevent = False
                    props = {}
                    continue

                dtstart_entry = props.get("DTSTART")
                if dtstart_entry is not None:
                    parsed_start = _parse_ics_datetime(
                        dtstart_entry[0], dtstart_entry[1], default_tz
                    )
                    if parsed_start is not None:
                        start_dt, all_day = parsed_start
                        dtend_entry = props.get("DTEND")
                        end_dt: datetime | None = None
                        if dtend_entry is not None:
                            parsed_end = _parse_ics_datetime(
                                dtend_entry[0], dtend_entry[1], default_tz
                            )
                            if parsed_end is not None:
                                end_dt = parsed_end[0]
                        if end_dt is None:
                            end_dt = start_dt + (
                                timedelta(days=1) if all_day else timedelta(hours=1)
                            )
                        if end_dt < start_dt:
                            end_dt = start_dt

                        start_utc = ensure_utc(start_dt)
                        end_utc = ensure_utc(end_dt)
                        assert start_utc is not None and end_utc is not None

                        overlaps = True
                        if min_utc is not None and end_utc <= min_utc:
                            overlaps = False
                        if max_utc is not None and start_utc >= max_utc:
                            overlaps = False

                        if overlaps:
                            uid_entry = props.get("UID")
                            summary_entry = props.get("SUMMARY")
                            desc_entry = props.get("DESCRIPTION")
                            loc_entry = props.get("LOCATION")
                            url_entry = props.get("URL")

                            event_id = (
                                uid_entry[0].strip()
                                if uid_entry and uid_entry[0].strip()
                                else f"ics-event-{event_idx}"
                            )
                            summary = (
                                _unescape_ics_text(summary_entry[0]).strip()
                                if summary_entry and summary_entry[0].strip()
                                else "(No title)"
                            )
                            description = (
                                _unescape_ics_text(desc_entry[0])
                                if desc_entry and desc_entry[0]
                                else None
                            )
                            location = (
                                _unescape_ics_text(loc_entry[0]).strip()
                                if loc_entry and loc_entry[0].strip()
                                else None
                            )
                            html_link = (
                                url_entry[0].strip()
                                if url_entry and url_entry[0].strip()
                                else None
                            )

                            events.append(
                                CalendarEventOut(
                                    id=event_id,
                                    summary=summary,
                                    description=description,
                                    location=location,
                                    start=start_dt,
                                    end=end_dt,
                                    all_day=all_day,
                                    html_link=html_link,
                                    source="google_calendar",
                                )
                            )
            in_vevent = False
            props = {}
            continue

        if not in_vevent or ":" not in line:
            continue

        left, raw_val = line.split(":", 1)
        parts = left.split(";")
        prop_name = parts[0].strip().upper()
        params: dict[str, str] = {}
        for part in parts[1:]:
            if "=" in part:
                k, v = part.split("=", 1)
                params[k.strip().upper()] = v.strip().strip('"')
        props[prop_name] = (raw_val, params)

    events.sort(key=lambda e: (ensure_utc(e.start) or datetime.min.replace(tzinfo=UTC), e.summary))
    return events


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

        events = parse_ics_events(
            resp.text,
            time_min=effective_min,
            time_max=effective_max,
            default_tz=user_tz,
        )[:max_results]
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


async def _require_oauth_calendar_token(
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
                    "Google Calendar connection is read-only (ICS URL). "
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
    access_token = await _require_oauth_calendar_token(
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
    access_token = await _require_oauth_calendar_token(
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
    access_token = await _require_oauth_calendar_token(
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
