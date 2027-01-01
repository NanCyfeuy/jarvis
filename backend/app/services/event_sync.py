"""Keeps the events of JARVIS and their copies in Google Calendar the same.

What was changed here goes to Google first. Then what was changed or deleted there is taken
over. A copy has the ID of its event, so sending it twice does not make a second one.
"""

import asyncio
import logging
import time as clock
from collections import defaultdict
from datetime import UTC, date, datetime, time, timedelta, tzinfo
from typing import Any

import httpx
from fastapi import HTTPException, status
from pydantic import ValidationError
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.models.event import DeletedEvent, Event
from app.models.user import UserPreference
from app.schemas.event import EventFields
from app.services.audit import record_audit_log
from app.services.calendar import GOOGLE_CALENDAR_EVENTS_URL, require_oauth_calendar_token
from app.services.common import resolve_timezone
from app.services.events import linked_by, remove_event, rule_of, set_reminder, values_of
from app.services.reminder_recurrence import repeat_days

logger = logging.getLogger(__name__)

_MARK = "jarvis"
_PULL_EVERY_SECONDS = 60
_TIMEOUT_SECONDS = 10.0
_READ_FIELDS = "id,status,updated,summary,description,location,start,end,recurrence"
_NO_TITLE = "(No title)"

# One at a time for each user, so that two pages do not send the same change.
_locks: defaultdict[str, asyncio.Lock] = defaultdict(asyncio.Lock)
_pulled_at: dict[str, float] = {}


def lock_of(user_id: str) -> asyncio.Lock:
    return _locks[user_id]


def google_id(event_id: str) -> str:
    """The ID of the copy. Google takes the letters a to v and digits."""
    return event_id.replace("-", "").lower()


def recurrence_of(event: Event, zone: tzinfo) -> list[str] | None:
    rule = rule_of(event)
    if rule is None:
        return None
    parts = [f"RRULE:FREQ={rule.frequency.upper()}"]
    if rule.interval != 1:
        parts.append(f"INTERVAL={rule.interval}")
    if rule.by_month_day is not None:
        if rule.by_month_day > 28:
            # The last of these days that the month has.
            days = ",".join(str(day) for day in range(28, rule.by_month_day + 1))
            parts.append(f"BYMONTHDAY={days};BYSETPOS=-1")
        else:
            parts.append(f"BYMONTHDAY={rule.by_month_day}")
    if event.repeat_until is not None:
        if event.start_time is None:
            parts.append(f"UNTIL={event.repeat_until:%Y%m%d}")
        else:
            last = datetime.combine(event.repeat_until, time(23, 59, 59), zone).astimezone(UTC)
            parts.append(f"UNTIL={last:%Y%m%dT%H%M%SZ}")
    return [";".join(parts)]


def _moment(day: date, at: str | None, zone_name: str) -> dict[str, Any]:
    if at is None:
        return {"date": day.isoformat(), "dateTime": None, "timeZone": None}
    return {"date": None, "dateTime": f"{day.isoformat()}T{at}:00", "timeZone": zone_name}


def google_body(event: Event, zone: tzinfo, zone_name: str) -> dict[str, Any]:
    # The last day of an event that lasts all day is not included there.
    end_day = event.end_day + timedelta(days=int(event.start_time is None))
    return {
        "summary": event.title,
        "description": event.note,
        "location": event.place,
        "start": _moment(event.day, event.start_time, zone_name),
        "end": _moment(end_day, event.end_time, zone_name),
        "recurrence": recurrence_of(event, zone),
        # JARVIS rings itself.
        "reminders": {"useDefault": False, "overrides": []},
        "extendedProperties": {"private": {_MARK: "1"}},
        "status": "confirmed",
    }


def _without_empty(value: Any) -> Any:
    if isinstance(value, dict):
        return {key: _without_empty(item) for key, item in value.items() if item is not None}
    return value


def _read_rule(lines: Any, start: date, zone: tzinfo) -> dict[str, Any] | None:
    """The repetition as an event holds it, or None if it cannot."""
    if not lines:
        return {"repeat": None, "repeat_every": 1, "repeat_until": None}
    if len(lines) != 1 or not str(lines[0]).upper().startswith("RRULE:"):
        return None
    rule = str(lines[0]).upper().removeprefix("RRULE:")
    parts = dict(part.split("=", 1) for part in rule.split(";") if "=" in part)
    parts.pop("WKST", None)
    frequency = parts.pop("FREQ", "").lower()
    every = int(parts.pop("INTERVAL", "1"))
    if frequency == "yearly":
        frequency, every = "monthly", every * 12
    if frequency not in ("daily", "weekly", "monthly"):
        return None
    if frequency == "weekly":
        weekday = ("MO", "TU", "WE", "TH", "FR", "SA", "SU")[start.weekday()]
        if parts.pop("BYDAY", weekday) != weekday:
            return None
    if frequency == "monthly":
        last_of = ",".join(str(day) for day in range(28, start.day + 1))
        month_days = parts.pop("BYMONTHDAY", str(start.day))
        if parts.pop("BYSETPOS", None) == "-1":
            if month_days != last_of:
                return None
        elif month_days != str(start.day):
            return None
        if parts.pop("BYMONTH", str(start.month)) != str(start.month):
            return None
    until: date | None = None
    if "UNTIL" in parts:
        raw = parts.pop("UNTIL")
        if len(raw) == len("20260131"):
            until = datetime.strptime(raw, "%Y%m%d").date()
        else:
            moment = datetime.strptime(raw.rstrip("Z"), "%Y%m%dT%H%M%S").replace(tzinfo=UTC)
            until = moment.astimezone(zone).date()
    count = int(parts.pop("COUNT", "0"))
    if parts:
        return None
    found = {"repeat": frequency, "repeat_every": every, "repeat_until": until}
    if count:
        probe = Event(day=start, **found)
        days = repeat_days(start, rule_of(probe), start, start + timedelta(days=366 * 10))
        if len(days) < count:
            return None
        found["repeat_until"] = days[count - 1]
    return found


def read_google(item: dict[str, Any], zone: tzinfo) -> dict[str, Any] | None:
    """What Google holds, as the fields of an event. None if an event cannot hold it."""
    try:
        start, end = item["start"], item["end"]
        if start.get("date"):
            day = date.fromisoformat(start["date"])
            end_day = date.fromisoformat(end["date"]) - timedelta(days=1)
            times: tuple[str | None, str | None] = (None, None)
        else:
            first = datetime.fromisoformat(start["dateTime"]).astimezone(zone)
            last = datetime.fromisoformat(end["dateTime"]).astimezone(zone)
            day, end_day = first.date(), last.date()
            times = (f"{first:%H:%M}", f"{last:%H:%M}")
        rule = _read_rule(item.get("recurrence"), day, zone)
        if rule is None:
            return None
        fields = EventFields(
            title=(str(item.get("summary") or "").strip() or _NO_TITLE)[:300],
            day=day,
            end_day=max(end_day, day),
            start_time=times[0],
            end_time=times[1],
            place=str(item.get("location") or "")[:1000],
            note=str(item.get("description") or "")[:8000],
            **rule,
        )
    except (KeyError, TypeError, ValueError, AttributeError, ValidationError):
        return None
    return fields.model_dump(exclude={"remind_minutes"})


class _Refused(Exception):
    """Google does not take this one event."""


class _Google:
    def __init__(self, client: httpx.AsyncClient, token: str) -> None:
        self._client = client
        self._headers = {"Authorization": f"Bearer {token}"}

    async def _send(self, method: str, path: str = "", **options: Any) -> httpx.Response:
        response = await self._client.request(
            method, f"{GOOGLE_CALENDAR_EVENTS_URL}{path}", headers=self._headers, **options
        )
        # Such an answer is not about the event, so the next one would get it, too.
        if response.status_code in (401, 403, 429) or response.status_code >= 500:
            response.raise_for_status()
        return response

    async def push(self, event_id: str, body: dict[str, Any], *, is_known: bool) -> str:
        """Make or change the copy, and return its mark."""
        path = f"/{google_id(event_id)}"
        new = {"id": google_id(event_id), **_without_empty(body)}
        response = (
            await self._send("PATCH", path, json=body)
            if is_known
            else await self._send("POST", json=new)
        )
        if is_known and response.status_code in (404, 410):
            response = await self._send("POST", json=new)
        elif not is_known and response.status_code == 409:
            response = await self._send("PATCH", path, json=body)
        if response.status_code >= 400:
            raise _Refused(_reason(response))
        return str(response.json().get("updated") or "")

    async def delete(self, event_id: str) -> None:
        response = await self._send("DELETE", f"/{google_id(event_id)}")
        if response.status_code >= 400 and response.status_code not in (404, 410):
            raise _Refused(_reason(response))

    async def copies(self) -> dict[str, dict[str, Any]]:
        """Every copy that is there, by its ID."""
        params = {
            "privateExtendedProperty": f"{_MARK}=1",
            "maxResults": "2500",
            "fields": f"nextPageToken,items({_READ_FIELDS})",
        }
        found: dict[str, dict[str, Any]] = {}
        while True:
            response = await self._send("GET", params=params)
            response.raise_for_status()
            page = response.json()
            for item in page.get("items") or []:
                if item.get("status") != "cancelled":
                    found[str(item.get("id"))] = item
            if not page.get("nextPageToken"):
                return found
            params["pageToken"] = page["nextPageToken"]

    async def is_deleted(self, event_id: str) -> bool:
        """Whether the user deleted it there. One that Google does not know was not."""
        response = await self._send(
            "GET", f"/{google_id(event_id)}", params={"fields": _READ_FIELDS}
        )
        return response.is_success and response.json().get("status") == "cancelled"


def _reason(response: httpx.Response) -> str:
    try:
        return str(response.json()["error"]["message"])[:300]
    except (ValueError, KeyError, TypeError):
        return f"HTTP {response.status_code}"


async def sync_events(db: AsyncSession, user_id: str, settings: Settings) -> None:
    """Bring both sides in line. Raises an HTTPException if Google cannot be reached."""
    if await linked_by(db, user_id) != "oauth2":
        return
    async with lock_of(user_id):
        waiting = await db.scalar(
            select(Event.id).where(Event.user_id == user_id, Event.needs_push).limit(1)
        ) or await db.scalar(
            select(DeletedEvent.id).where(DeletedEvent.user_id == user_id).limit(1)
        )
        has_copies = await db.scalar(
            select(Event.id).where(Event.user_id == user_id, ~Event.needs_push).limit(1)
        )
        pulled_at = _pulled_at.get(user_id)
        is_pull_due = pulled_at is None or clock.monotonic() - pulled_at >= _PULL_EVERY_SECONDS
        if not waiting and not (has_copies and is_pull_due):
            return
        token = await require_oauth_calendar_token(db, user_id, settings)
        zone_name = await db.scalar(
            select(UserPreference.timezone).where(UserPreference.user_id == user_id)
        )
        zone, zone_name = resolve_timezone(zone_name)
        # Nothing stays locked while Google is asked.
        await db.commit()
        try:
            async with httpx.AsyncClient(timeout=_TIMEOUT_SECONDS) as client:
                google = _Google(client, token)
                await _push(db, user_id, google, zone, zone_name)
                if is_pull_due:
                    await _pull(db, user_id, google, zone)
                    _pulled_at[user_id] = clock.monotonic()
        except (httpx.HTTPError, ValueError) as error:
            await db.rollback()
            # Without the text of the error, which can hold an address.
            logger.info("Google Calendar was not synced: %s", type(error).__name__)
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail={
                    "code": "CALENDAR_UPSTREAM_UNAVAILABLE",
                    "message": "Google Calendar could not be reached",
                    "details": {"provider": "google_calendar"},
                },
            ) from error


async def _push(
    db: AsyncSession, user_id: str, google: _Google, zone: tzinfo, zone_name: str
) -> None:
    gone = await db.scalars(select(DeletedEvent.id).where(DeletedEvent.user_id == user_id))
    for event_id in gone.all():
        try:
            await google.delete(event_id)
        except _Refused as error:
            logger.warning("Google Calendar kept a deleted event: %s", error)
        mark = await db.get(DeletedEvent, event_id, populate_existing=True)
        if mark is not None:
            await db.delete(mark)
        await db.commit()
    waiting = await db.scalars(
        select(Event.id).where(Event.user_id == user_id, Event.needs_push).order_by(Event.day)
    )
    for event_id in waiting.all():
        event = await db.get(Event, event_id, populate_existing=True)
        if event is None:
            continue
        body = google_body(event, zone, zone_name)
        is_known = event.google_updated is not None
        await db.commit()
        updated, refusal = None, None
        try:
            updated = await google.push(event_id, body, is_known=is_known)
        except _Refused as error:
            refusal = str(error)
        event = await db.get(Event, event_id, populate_existing=True)
        if event is None:
            # Deleted meanwhile, which left a mark for the next time.
            continue
        if updated is not None:
            event.google_updated = updated
        # A change made meanwhile still has to go.
        if google_body(event, zone, zone_name) == body:
            event.sync_error = refusal
            event.needs_push = refusal is not None
        await db.commit()


async def _pull(db: AsyncSession, user_id: str, google: _Google, zone: tzinfo) -> None:
    copies = await google.copies()
    synced = await db.scalars(
        select(Event.id).where(Event.user_id == user_id, ~Event.needs_push)
    )
    for event_id in synced.all():
        copy = copies.get(google_id(event_id))
        is_deleted = copy is None and await google.is_deleted(event_id)
        event = await db.get(Event, event_id, populate_existing=True)
        if event is None or event.needs_push:
            continue
        if copy is None:
            if is_deleted:
                await log_taken(db, event, "google_calendar.event_deleted")
                await remove_event(db, event)
            else:
                # Google lost it, or it is another account.
                event.needs_push = True
                event.google_updated = None
        elif copy.get("updated") != event.google_updated:
            mark = str(copy.get("updated") or "")
            await take_over(db, event, read_google(copy, zone), mark, "google_calendar")
        await db.commit()


async def take_over(
    db: AsyncSession,
    event: Event,
    fields: dict[str, Any] | None,
    mark: str,
    source: str,
) -> str | None:
    """Take what the calendar holds now. Returns "changed", "left" or None."""
    if fields is None:
        # It repeats in a way that only the calendar can hold, so it lives there from now on.
        await log_taken(db, event, f"{source}.event_left")
        await remove_event(db, event)
        return "left"
    event.google_updated = mark
    if all(values_of(event)[field] == value for field, value in fields.items()):
        return None
    for field, value in fields.items():
        setattr(event, field, value)
    await set_reminder(db, event)
    await log_taken(db, event, f"{source}.event_changed")
    return "changed"


async def log_taken(db: AsyncSession, event: Event, action_type: str) -> None:
    await record_audit_log(
        db,
        event.user_id,
        actor="system",
        action_type=action_type,
        target_type="event",
        target_id=event.id,
        status="success",
        details={"title": event.title, "day": event.day.isoformat()},
        commit=False,
    )
