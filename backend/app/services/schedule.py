"""The events of JARVIS and of the connected calendar in one list."""

from datetime import UTC, datetime, timedelta, tzinfo

from fastapi import HTTPException
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.models.event import DeletedEvent, Event
from app.schemas.calendar import CalendarEventListResponse, CalendarEventOut
from app.services.calendar import list_calendar_events
from app.services.common import ensure_utc
from app.services.event_sync import sync_events
from app.services.events import event_out, events_between, id_in, is_linked, spans_between
from app.services.reminder import get_user_zone


def _entry_id(event: Event, start: datetime, zone: tzinfo | None) -> str:
    return f"{event.id}_{start.astimezone(zone):%Y%m%d}"


def _entry(
    event: Event, start: datetime, end: datetime, *, linked: bool
) -> CalendarEventOut:
    return CalendarEventOut(
        id=_entry_id(event, start, start.tzinfo),
        summary=event.title,
        description=event.note,
        location=event.place,
        start=start,
        end=end,
        all_day=event.start_time is None,
        source="jarvis",
        event=event_out(event, linked=linked),
    )


async def list_schedule(
    db: AsyncSession,
    user_id: str,
    settings: Settings | None,
    *,
    time_min: datetime | None = None,
    time_max: datetime | None = None,
    max_results: int = 50,
    sync: bool = False,
) -> CalendarEventListResponse:
    """What takes place between two moments.

    The events of JARVIS are there even if the calendar cannot be reached. Then ``warning``
    tells why the others are missing.
    """
    start = ensure_utc(time_min) or datetime.now(UTC)
    end = ensure_utc(time_max) or start + timedelta(days=7)
    calendar = CalendarEventListResponse(connected=False)
    if settings is not None:
        try:
            if sync:
                await sync_events(db, user_id, settings)
            calendar = await list_calendar_events(
                db, user_id, settings, time_min=start, time_max=end, max_results=max_results
            )
        except HTTPException as error:
            detail = error.detail if isinstance(error.detail, dict) else {}
            calendar = CalendarEventListResponse(
                connected=True,
                warning=str(detail.get("message") or "The calendar could not be read"),
                warning_code=str(detail.get("code") or "CALENDAR_UPSTREAM_UNAVAILABLE"),
            )
    zone: tzinfo = await get_user_zone(db, user_id)
    linked = await is_linked(db, user_id)
    copied = {id_in(item.id) for item in calendar.items}
    events = {
        event.id: event
        for event in await db.scalars(
            select(Event).where(Event.user_id == user_id, Event.id.in_(copied - {None}))
        )
    }
    gone = set(
        await db.scalars(select(DeletedEvent.id).where(DeletedEvent.user_id == user_id))
    )
    items: list[CalendarEventOut] = []
    seen: set[str] = set()
    for item in calendar.items:
        event_id = id_in(item.id)
        event = events.get(event_id or "")
        if event is not None and not event.needs_push:
            # As Google has it, where a single time of a series can differ.
            seen.add(event.id)
            own = {"source": "jarvis", "event": event_out(event, linked=linked)}
            own["id"] = _entry_id(event, item.start, zone)
            items.append(item.model_copy(update=own))
        elif event is None and event_id not in gone:
            items.append(item)
    can_miss_times = calendar.auth_type == "oauth2" and calendar.warning is None
    for event in await events_between(
        db, user_id, start.astimezone(zone).date(), end.astimezone(zone).date()
    ):
        if event.id in seen or (
            can_miss_times and event.repeat is not None and not event.needs_push
        ):
            continue
        items += [
            _entry(event, *span, linked=linked)
            for span in spans_between(event, start, end, zone)
        ]
    items.sort(key=lambda item: (item.start.astimezone(UTC), item.summary))
    items = items[:max_results]
    return calendar.model_copy(update={"items": items, "total": len(items)})
