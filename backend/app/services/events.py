"""The activities of the user, with their reminders. They work without a calendar service."""

import re
from datetime import UTC, date, datetime, time, timedelta, tzinfo
from typing import Any
from uuid import UUID

from fastapi import HTTPException, status
from fastapi.exceptions import RequestValidationError
from pydantic import ValidationError
from sqlalchemy import or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.event import DeletedEvent, Event
from app.models.integration import IntegrationConnection
from app.models.productivity import Reminder
from app.schemas.event import EventFields, EventOut, EventUpdate, SyncState
from app.services.audit import record_audit_log
from app.services.common import store
from app.services.preference import get_or_create_preference
from app.services.reminder import get_user_zone
from app.services.reminder_recurrence import RecurrenceRule, next_occurrences, repeat_days

# From when the reminder of an event that lasts all day counts.
_ALL_DAY_FROM = "08:00"
# With what Google adds for one time of a series, or in a calendar file.
_COPY_ID = re.compile(r"([0-9a-f]{32})(?:[_@].*)?")
CAN_BE_EMPTIED = frozenset(
    {"start_time", "end_time", "place", "note", "remind_minutes", "repeat", "repeat_until"}
)
FIELDS = tuple(EventFields.model_fields)


def rule_of(event: Event) -> RecurrenceRule | None:
    if event.repeat is None:
        return None
    # In a shorter month it is on the last day.
    month_day = event.day.day if event.repeat == "monthly" else None
    return RecurrenceRule(event.repeat, event.repeat_every, month_day)  # type: ignore[arg-type]


def span_on(event: Event, day: date, zone: tzinfo) -> tuple[datetime, datetime]:
    """From when to when it is if it begins on a day. The end of a whole day is not included."""
    last = day + (event.end_day - event.day)
    if event.start_time is None or event.end_time is None:
        return (
            datetime.combine(day, time(), zone),
            datetime.combine(last + timedelta(days=1), time(), zone),
        )
    return (
        datetime.combine(day, time.fromisoformat(event.start_time), zone),
        datetime.combine(last, time.fromisoformat(event.end_time), zone),
    )


def spans_between(
    event: Event, start: datetime, end: datetime, zone: tzinfo
) -> list[tuple[datetime, datetime]]:
    """Each time that the event takes place at least partly between two moments."""
    first = start.astimezone(zone).date() - (event.end_day - event.day) - timedelta(days=1)
    last = end.astimezone(zone).date()
    if event.repeat_until is not None:
        last = min(last, event.repeat_until)
    spans = [
        span_on(event, day, zone) for day in repeat_days(event.day, rule_of(event), first, last)
    ]
    return [span for span in spans if span[0] < end and span[1] > start]


async def events_between(
    db: AsyncSession, user_id: str, first: date, last: date
) -> list[Event]:
    """The events that can take place from a day to another one."""
    rows = await db.scalars(
        select(Event)
        .where(
            Event.user_id == user_id,
            Event.day <= last,
            or_(Event.end_day >= first, Event.repeat.is_not(None)),
        )
        .order_by(Event.day, Event.start_time, Event.id)
    )
    return list(rows)


async def linked_by(db: AsyncSession, user_id: str) -> str | None:
    """How events get into a calendar: by Google, by the phone, or not at all."""
    return await db.scalar(
        select(IntegrationConnection.auth_type).where(
            IntegrationConnection.user_id == user_id,
            IntegrationConnection.provider == "google_calendar",
            IntegrationConnection.auth_type.in_(("oauth2", "device")),
            IntegrationConnection.status != "disconnected",
        )
    )


async def is_linked(db: AsyncSession, user_id: str) -> bool:
    """Whether there is a calendar that events can be written to."""
    return await linked_by(db, user_id) is not None


def event_out(event: Event, *, linked: bool) -> EventOut:
    sync: SyncState = (
        "local"
        if not linked
        else "synced"
        if not event.needs_push
        else "refused"
        if event.sync_error
        else "waiting"
    )
    return EventOut(
        id=event.id,
        **{field: getattr(event, field) for field in FIELDS},
        sync=sync,
        sync_error=event.sync_error if sync == "refused" else None,
    )


async def find_event(db: AsyncSession, user_id: str, event_id: str) -> Event:
    found = await db.scalar(select(Event).where(Event.id == event_id, Event.user_id == user_id))
    if found is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={"code": "EVENT_NOT_FOUND", "message": "Event not found", "details": {}},
        )
    return found


async def get_event(db: AsyncSession, user_id: str, event_id: str) -> EventOut:
    event = await find_event(db, user_id, event_id)
    return event_out(event, linked=await is_linked(db, user_id))


def id_in(calendar_id: str) -> str | None:
    """The ID of the event that an entry of a calendar could be a copy of."""
    found = _COPY_ID.fullmatch(calendar_id.replace("-", "").lower())
    return str(UUID(found.group(1))) if found else None


def values_of(event: Event) -> dict[str, Any]:
    return {field: getattr(event, field) for field in FIELDS}


def with_changes(event: Event, given: dict[str, Any]) -> EventFields:
    """The event with other values. When only its start moves, it keeps its length."""
    new = values_of(event) | {
        field: value
        for field, value in given.items()
        if value is not None or field in CAN_BE_EMPTIED
    }
    if "start_time" in given and given["start_time"] is None:
        new["end_time"] = None
    if "end_day" not in given:
        new["end_day"] = new["day"] + (event.end_day - event.day)
    if new["start_time"] is not None and "end_time" not in given:
        if event.start_time is None:
            # It lasted all day, so there is no length to keep.
            new["end_time"] = None
            if "end_day" not in given:
                new["end_day"] = None
        elif "end_day" not in given:
            start, end = span_on(event, event.day, UTC)
            moved = datetime.combine(new["day"], time.fromisoformat(new["start_time"]))
            moved += end - start
            new["end_day"], new["end_time"] = moved.date(), f"{moved:%H:%M}"
    return EventFields.model_validate(new)


def _write(event: Event, fields: EventFields) -> None:
    for field in FIELDS:
        setattr(event, field, getattr(fields, field))


async def set_reminder(db: AsyncSession, event: Event) -> None:
    """Make the one reminder of the event fit its next time."""
    reminder = await db.scalar(
        select(Reminder).where(Reminder.event_id == event.id).order_by(Reminder.created_at)
    )
    lead = event.remind_minutes
    rule = rule_of(event)
    coming: list[datetime] = []
    if lead is not None:
        zone = await get_user_zone(db, event.user_id)
        clock = time.fromisoformat(event.start_time or _ALL_DAY_FROM)
        coming = next_occurrences(
            datetime.combine(event.day, clock, zone) - timedelta(minutes=lead),
            rule.format() if rule else None,
            zone,
            after=datetime.now(UTC),
            count=1,
            lead=timedelta(minutes=lead),
            until=event.repeat_until,
        )
    if not coming:
        if reminder is not None:
            await db.delete(reminder)
        return
    preference = await get_or_create_preference(db, event.user_id)
    if reminder is None:
        reminder = Reminder(user_id=event.user_id, event_id=event.id)
        db.add(reminder)
    reminder.title = _reminder_title(event, lead or 0, is_id=preference.language == "id")
    reminder.remind_at = coming[0]
    reminder.lead_minutes = lead
    reminder.recurrence_rule = rule.format() if rule else None
    reminder.repeat_until = event.repeat_until
    reminder.status = "scheduled"


def _reminder_title(event: Event, lead: int, *, is_id: bool) -> str:
    clock = time.fromisoformat(event.start_time or _ALL_DAY_FROM)
    minutes = clock.hour * 60 + clock.minute
    # How many midnights there are between the reminder and the start.
    days = -((minutes - lead) // (24 * 60))
    parts: list[str] = []
    if days or event.start_time is None:
        if is_id:
            parts.append({0: "hari ini", 1: "besok"}.get(days, f"{days} hari lagi"))
        else:
            parts.append({0: "today", 1: "tomorrow"}.get(days, f"in {days} days"))
    if event.start_time is not None:
        parts.append(f"jam {event.start_time}" if is_id else f"at {event.start_time}")
    when = " ".join(parts)
    return f"{event.title[: 254 - len(when)]} {when}"


async def create_event(
    db: AsyncSession, user_id: str, req: EventFields, *, is_tool: bool = False
) -> Event:
    event = Event(user_id=user_id, needs_push=True)
    _write(event, req)
    db.add(event)
    await db.flush()
    await set_reminder(db, event)
    if not is_tool:
        await _audit(db, "create_event", event)
    await store(db, is_tool=is_tool)
    return event


async def update_event(
    db: AsyncSession, user_id: str, event_id: str, req: EventUpdate, *, is_tool: bool = False
) -> Event:
    event = await find_event(db, user_id, event_id)
    try:
        fields = with_changes(event, req.model_dump(exclude_unset=True))
    except ValidationError as error:
        if is_tool:
            raise
        raise RequestValidationError(error.errors()) from error
    if fields.model_dump() != values_of(event):
        _write(event, fields)
        event.needs_push = True
        event.sync_error = None
        await set_reminder(db, event)
        if not is_tool:
            await _audit(db, "update_event", event)
    await store(db, is_tool=is_tool)
    return event


async def remove_event(db: AsyncSession, event: Event) -> None:
    """Delete an event with its reminder, and nothing else."""
    for reminder in await db.scalars(select(Reminder).where(Reminder.event_id == event.id)):
        await db.delete(reminder)
    await db.flush()
    await db.delete(event)
    await db.flush()


async def delete_event(
    db: AsyncSession, user_id: str, event_id: str, *, is_tool: bool = False
) -> None:
    event = await find_event(db, user_id, event_id)
    if not is_tool:
        await _audit(db, "delete_event", event)
    # A copy may be there although nothing confirmed it.
    if await is_linked(db, user_id):
        db.add(DeletedEvent(id=event.id, user_id=user_id, device_copy=event.device_copy))
    await remove_event(db, event)
    await store(db, is_tool=is_tool)


async def after_undo(db: AsyncSession, user_id: str, event_id: str) -> None:
    """Bring the reminder and the copy in Google Calendar in line with what was undone."""
    event = await db.get(Event, event_id, populate_existing=True)
    mark = await db.get(DeletedEvent, event_id)
    if event is not None and event.user_id == user_id:
        if mark is not None:
            await db.delete(mark)
        event.needs_push = True
        event.sync_error = None
        await set_reminder(db, event)
    elif event is None and mark is None and await is_linked(db, user_id):
        db.add(DeletedEvent(id=event_id, user_id=user_id))
    await db.flush()


async def forget_copies(db: AsyncSession, user_id: str) -> None:
    """After the account was taken away. The next one gets all events."""
    for event in await db.scalars(select(Event).where(Event.user_id == user_id)):
        event.needs_push = True
        event.google_updated = None
        event.sync_error = None
    for mark in await db.scalars(select(DeletedEvent).where(DeletedEvent.user_id == user_id)):
        await db.delete(mark)


async def _audit(db: AsyncSession, action_type: str, event: Event) -> None:
    await record_audit_log(
        db,
        event.user_id,
        actor="user",
        action_type=action_type,
        target_type="event",
        target_id=event.id,
        status="success",
        details={"title": event.title, "day": event.day.isoformat()},
        commit=False,
    )
