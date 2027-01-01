"""Keeps the events of JARVIS and their copies in the calendar of a phone the same.

The app reads and writes that calendar. It asks what has to go there, and reports what it
wrote and what it found. The rules for what is taken over are those of Google Calendar.
"""

import hashlib
import json
import re
from datetime import UTC, date, datetime, timedelta, tzinfo
from typing import Any

from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.core.security import decrypt_secret, encrypt_secret
from app.models.event import DeletedEvent, Event
from app.models.integration import IntegrationConnection
from app.models.user import UserPreference
from app.schemas.device_calendar import (
    DeviceCalendarConnect,
    DeviceChanges,
    DeviceCopy,
    DeviceEvent,
    DeviceKnownCopy,
    DeviceReport,
    DeviceReportResult,
    DeviceRow,
)
from app.schemas.integration import IntegrationConnectionOut
from app.services.audit import record_audit_log
from app.services.common import resolve_timezone
from app.services.event_sync import lock_of, log_taken, read_google, recurrence_of, take_over
from app.services.events import forget_copies, remove_event, span_on
from app.services.integration import to_connection_out

_SOURCE = "phone_calendar"
_DURATION = re.compile(r"(\d+)([WDHMS])")
_SECONDS = {"W": 604_800, "D": 86_400, "H": 3_600, "M": 60, "S": 1}


async def _connection(db: AsyncSession, user_id: str) -> IntegrationConnection | None:
    return await db.scalar(
        select(IntegrationConnection).where(
            IntegrationConnection.user_id == user_id,
            IntegrationConnection.provider == "google_calendar",
        )
    )


def _read_credentials(conn: IntegrationConnection, settings: Settings) -> dict[str, Any]:
    raw = decrypt_secret(conn.encrypted_credentials, settings.jarvis_encryption_key)
    return json.loads(raw) if raw else {}


async def _device_connection(
    db: AsyncSession, user_id: str, settings: Settings, installation_id: str
) -> tuple[IntegrationConnection, dict[str, Any]] | None:
    """The connection, only for the installation that made it."""
    conn = await _connection(db, user_id)
    if conn is None or conn.auth_type != "device" or conn.status == "disconnected":
        return None
    creds = _read_credentials(conn, settings)
    if creds.get("installation_id") != installation_id:
        return None
    return conn, creds


async def connect_device_calendar(
    db: AsyncSession, user_id: str, req: DeviceCalendarConnect, settings: Settings
) -> IntegrationConnectionOut:
    creds = req.model_dump()
    conn = await _connection(db, user_id)
    is_same = False
    if conn is not None and conn.auth_type == "device":
        old = _read_credentials(conn, settings)
        is_same = all(old.get(key) == creds[key] for key in ("installation_id", "calendar_id"))
    if not is_same:
        # Every event goes to the new calendar. Where its copy was is still known.
        await forget_copies(db, user_id)
    if conn is None:
        conn = IntegrationConnection(user_id=user_id, provider="google_calendar")
        db.add(conn)
    conn.auth_type = "device"
    conn.status = "connected"
    label = " - ".join(part for part in (req.calendar_name, req.account_name) if part)
    conn.account_label = label[:255] or None
    conn.scopes_json = []
    conn.encrypted_credentials = encrypt_secret(json.dumps(creds), settings.jarvis_encryption_key)
    conn.expires_at = None
    conn.last_error = None
    await db.flush()
    await record_audit_log(
        db,
        user_id,
        actor="user",
        action_type="integration.connected",
        target_type="integration",
        target_id=conn.id,
        status="success",
        details={"provider": "google_calendar", "auth_type": "device"},
        commit=False,
    )
    await db.commit()
    await db.refresh(conn)
    return to_connection_out(conn, has_refresh_token=False)


def _digest(value: Any) -> str:
    return hashlib.sha1(json.dumps(value, sort_keys=True, default=str).encode()).hexdigest()


def _millis(moment: datetime) -> int:
    return int(moment.timestamp()) * 1000


def _outgoing(event: Event, zone: tzinfo, zone_name: str) -> dict[str, Any]:
    """An event as the calendar of Android takes it."""
    all_day = event.start_time is None
    # The days of one that lasts all day are written as midnight UTC.
    start, end = span_on(event, event.day, UTC if all_day else zone)
    rule = recurrence_of(event, zone)
    duration = None
    if rule is not None:
        # Between the times of day, as a change of summer time must not stretch every time.
        length = end.replace(tzinfo=None) - start.replace(tzinfo=None)
        duration = f"P{length.days}D" if all_day else f"P{int(length.total_seconds())}S"
    return {
        "title": event.title,
        "note": event.note,
        "place": event.place,
        "start_ms": _millis(start),
        "end_ms": None if rule else _millis(end),
        "duration": duration,
        "all_day": all_day,
        "time_zone": "UTC" if all_day else zone_name,
        "rrule": rule[0].removeprefix("RRULE:") if rule else None,
    }


def _known(copy: str | None) -> DeviceKnownCopy | None:
    return DeviceKnownCopy.model_validate_json(copy) if copy else None


def _copy_of(row: DeviceRow) -> str:
    return DeviceKnownCopy(
        row=row.row,
        calendar_id=row.calendar_id,
        sync_id=row.sync_id,
        title=row.title,
        start_ms=row.start_ms,
    ).model_dump_json()


def _end_of(row: DeviceRow) -> int | None:
    if row.end_ms is not None:
        return row.end_ms
    parts = _DURATION.findall((row.duration or "").upper())
    if row.start_ms is None or not parts:
        return None
    return row.start_ms + 1000 * sum(int(count) * _SECONDS[unit] for count, unit in parts)


def _read_row(row: DeviceRow, zone: tzinfo) -> tuple[dict[str, Any] | None, str] | None:
    """The row as the fields of an event, and the mark of this state.

    None for a row that does not tell when it is, from which nothing may be concluded. The
    fields are None if an event cannot hold them.
    """
    end_ms = _end_of(row)
    if row.start_ms is None or end_ms is None:
        return None
    try:
        start = datetime.fromtimestamp(row.start_ms / 1000, UTC)
        end = datetime.fromtimestamp(end_ms / 1000, UTC)
    except (OverflowError, OSError, ValueError):
        return None
    if row.all_day:
        last: date = max(end.date(), start.date() + timedelta(days=1))
        span = {"start": {"date": start.date().isoformat()}, "end": {"date": last.isoformat()}}
    else:
        span = {
            "start": {"dateTime": start.astimezone(zone).isoformat()},
            "end": {"dateTime": end.astimezone(zone).isoformat()},
        }
    item = {
        "summary": row.title,
        "description": row.note,
        "location": row.place,
        "recurrence": [f"RRULE:{row.rrule.removeprefix('RRULE:')}"] if row.rrule else None,
        **span,
    }
    try:
        fields = read_google(item, zone)
    except ArithmeticError:
        fields = None
    return fields, _digest(fields if fields is not None else item)


async def _zone(db: AsyncSession, user_id: str) -> tuple[tzinfo, str]:
    return resolve_timezone(
        await db.scalar(select(UserPreference.timezone).where(UserPreference.user_id == user_id))
    )


async def list_device_changes(
    db: AsyncSession, user_id: str, settings: Settings, installation_id: str
) -> DeviceChanges:
    found = await _device_connection(db, user_id, settings, installation_id)
    if found is None:
        return DeviceChanges(active=False)
    creds = found[1]
    calendar_id = str(creds["calendar_id"])
    zone, zone_name = await _zone(db, user_id)
    changes = DeviceChanges(
        active=True, calendar_id=calendar_id, account_name=str(creds.get("account_name") or "")
    )
    for event in await db.scalars(
        select(Event).where(Event.user_id == user_id).order_by(Event.day, Event.id)
    ):
        known = _known(event.device_copy)
        if event.needs_push:
            body = _outgoing(event, zone, zone_name)
            changes.events.append(
                DeviceEvent(id=event.id, version=_digest(body), copy_=known, **body)
            )
        elif known is not None and known.calendar_id == calendar_id:
            changes.copies.append(DeviceCopy(id=event.id, copy_=known))
    for mark in await db.scalars(select(DeletedEvent).where(DeletedEvent.user_id == user_id)):
        changes.deleted.append(DeviceCopy(id=mark.id, copy_=_known(mark.device_copy)))
    return changes


async def take_device_report(
    db: AsyncSession, user_id: str, settings: Settings, req: DeviceReport
) -> DeviceReportResult:
    async with lock_of(user_id):
        found = await _device_connection(db, user_id, settings, req.installation_id)
        if found is None or str(found[1]["calendar_id"]) != req.calendar_id:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail={
                    "code": "DEVICE_CALENDAR_CHANGED",
                    "message": "This calendar of a phone is not the connected one",
                    "details": {},
                },
            )
        conn, creds = found
        zone, zone_name = await _zone(db, user_id)
        result = DeviceReportResult()
        await _take_deleted(db, user_id, req)
        await _take_written(db, user_id, req, zone, zone_name)
        await _take_copies(db, user_id, req, zone, result)
        if req.instances is not None:
            await _keep_instances(db, user_id, conn, creds, req, settings)
        await db.commit()
        return result


async def _own_event(db: AsyncSession, user_id: str, event_id: str) -> Event | None:
    event = await db.get(Event, event_id, populate_existing=True)
    return event if event is not None and event.user_id == user_id else None


async def _take_deleted(db: AsyncSession, user_id: str, req: DeviceReport) -> None:
    for event_id in req.deleted:
        mark = await db.get(DeletedEvent, event_id)
        if mark is not None and mark.user_id == user_id:
            await db.delete(mark)


async def _take_written(
    db: AsyncSession, user_id: str, req: DeviceReport, zone: tzinfo, zone_name: str
) -> None:
    for written in req.written:
        row = written.row
        if row is not None and row.calendar_id != req.calendar_id:
            row = None
        event = await _own_event(db, user_id, written.id)
        if event is None:
            # Deleted meanwhile, which left a mark for the next time.
            mark = await db.get(DeletedEvent, written.id)
            if row is not None and mark is not None and mark.user_id == user_id:
                mark.device_copy = _copy_of(row)
            continue
        read = None if row is None else _read_row(row, zone)
        if row is not None:
            event.device_copy = _copy_of(row)
        if read is not None:
            event.google_updated = read[1]
        # A change made meanwhile still has to go.
        if _digest(_outgoing(event, zone, zone_name)) != written.version:
            continue
        if written.error is not None:
            event.sync_error = written.error or "The calendar did not take it"
        elif read is not None:
            event.needs_push = False
            event.sync_error = None


async def _take_copies(
    db: AsyncSession,
    user_id: str,
    req: DeviceReport,
    zone: tzinfo,
    result: DeviceReportResult,
) -> None:
    for state in req.copies:
        event = await _own_event(db, user_id, state.id)
        # What was changed here goes first.
        if event is None or event.needs_push:
            continue
        known = _known(event.device_copy)
        # A copy in a calendar that is not connected now tells nothing.
        if known is None or known.calendar_id != req.calendar_id:
            continue
        row = state.row
        if row is not None and row.calendar_id != req.calendar_id:
            continue
        if state.gone or (row is not None and row.canceled):
            await log_taken(db, event, f"{_SOURCE}.event_deleted")
            await remove_event(db, event)
            result.deleted += 1
            continue
        if row is None:
            continue
        read = _read_row(row, zone)
        if read is None:
            continue
        event.device_copy = _copy_of(row)
        fields, mark = read
        if mark != event.google_updated:
            outcome = await take_over(db, event, fields, mark, _SOURCE)
            result.changed += outcome == "changed"
            result.deleted += outcome == "left"


async def _keep_instances(
    db: AsyncSession,
    user_id: str,
    conn: IntegrationConnection,
    creds: dict[str, Any],
    req: DeviceReport,
    settings: Settings,
) -> None:
    """Keep the times of other events, for the assistant and the pages that cannot ask."""
    ids: set[str] = set()
    rows: set[int] = set()
    for event_id, copy in await db.execute(
        select(Event.id, Event.device_copy).where(Event.user_id == user_id)
    ):
        ids.add(event_id)
        known = _known(copy)
        if known is not None and known.calendar_id == req.calendar_id:
            rows.add(known.row)
    instances = [
        item.model_dump(exclude={"copy_of"})
        for item in req.instances or []
        if item.copy_of not in ids and item.row not in rows
    ]
    if instances == creds.get("instances"):
        return
    creds = {**creds, "instances": instances, "instances_at": datetime.now(UTC).isoformat()}
    conn.encrypted_credentials = encrypt_secret(json.dumps(creds), settings.jarvis_encryption_key)
