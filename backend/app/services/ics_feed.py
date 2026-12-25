"""Read an ICS calendar feed into events, with repeating events expanded for a time window."""

import logging
import threading
from collections.abc import Iterator
from dataclasses import dataclass, field
from datetime import UTC, date, datetime, time, timedelta, tzinfo
from typing import Any

from dateutil.rrule import rrule, rrulestr
from icalendar import Calendar, ComponentFactory, vRecur
from icalendar.prop import vBroken
from icalendar.timezone import tzp
from icalendar.timezone.zoneinfo import ZONEINFO

from app.schemas.calendar import CalendarEventOut
from app.services.common import ensure_utc

logger = logging.getLogger(__name__)

MAX_OCCURRENCES_PER_EVENT = 500
_SUB_DAILY = frozenset({"SECONDLY", "MINUTELY", "HOURLY"})
# Room for the difference between local and absolute time around the window.
_SLACK = timedelta(days=2)


class NotACalendarError(ValueError):
    """The text is not an iCalendar document."""


class _ZoneProvider(ZONEINFO):
    """Time zones for one feed: an unusable name or definition counts as unknown."""

    def timezone(self, name: str) -> tzinfo | None:
        try:
            return super().timezone(name)
        except OSError:
            # A name such as "America" is a directory in the zone database.
            return None

    def create_timezone(self, tz: Any) -> tzinfo | None:
        try:
            return super().create_timezone(tz)
        except Exception as exc:
            logger.warning("Skipped an unreadable time zone definition (%s)", type(exc).__name__)
            return None


class _TolerantFactory(ComponentFactory):
    """Components that keep an unreadable line to themselves instead of failing the feed."""

    def get_component_class(self, name: str) -> Any:
        cls = super().get_component_class(name)
        if not cls.ignore_exceptions:
            cls = type(cls.__name__, (cls,), {"ignore_exceptions": True})
            self[name] = cls
        return cls


class _FeedCalendar(Calendar):
    @classmethod
    def _get_component_factory(cls) -> ComponentFactory:
        return _TolerantFactory()


# icalendar keeps time zones in one process-wide cache.
_PARSE_LOCK = threading.Lock()


def _read_components(ics_text: str) -> list[Any]:
    with _PARSE_LOCK:
        # A new provider also empties the cache, so the zones a feed defines
        # never reach another feed.
        tzp.use(_ZoneProvider())
        try:
            components = _FeedCalendar.from_ical(ics_text.lstrip("\ufeff"), multiple=True)
        except Exception as exc:
            logger.warning("Could not read the calendar feed (%s)", type(exc).__name__)
            raise NotACalendarError("not an iCalendar document") from exc
    calendars = [c for c in components if c.name == "VCALENDAR"]
    if not calendars:
        raise NotACalendarError("not an iCalendar document")
    return calendars


@dataclass
class _Event:
    uid: str
    summary: str
    description: str | None
    location: str | None
    html_link: str | None
    start: datetime
    all_day: bool
    # Whole days are counted on the local clock, the rest as elapsed time.
    days: int
    elapsed: timedelta
    cancelled: bool
    recurrence_id: datetime | None = None
    rules: list[vRecur] = field(default_factory=list)
    unreadable_rule: bool = False
    added: list[tuple[datetime, datetime | None]] = field(default_factory=list)
    removed: list[datetime] = field(default_factory=list)

    def end_of(self, start: datetime) -> datetime:
        end = start + timedelta(days=self.days)
        if self.elapsed:
            end = (end.astimezone(UTC) + self.elapsed).astimezone(end.tzinfo)
        return end

    def key(self, moment: datetime, default_tz: tzinfo) -> date | datetime:
        """The value that identifies one occurrence of this series."""
        if self.all_day:
            return moment.astimezone(default_tz).date()
        return moment.astimezone(UTC)


def _values(component: Any, name: str) -> list[Any]:
    """The readable values of a property, which may occur more than once."""
    raw = component.get(name)
    if raw is None:
        return []
    values = raw if isinstance(raw, list) else [raw]
    readable = [v for v in values if not isinstance(v, vBroken)]
    if len(readable) < len(values):
        logger.warning("Skipped an unreadable %s line in a calendar event", name)
    return readable


def _last(component: Any, name: str) -> Any:
    values = _values(component, name)
    return values[-1] if values else None


def _text(component: Any, name: str) -> str:
    value = _last(component, name)
    return "" if value is None else str(value)


def _moment(value: date, params: Any, default_tz: tzinfo) -> datetime:
    if not isinstance(value, datetime):
        return datetime.combine(value, time.min, tzinfo=default_tz)
    if value.tzinfo is not None:
        return value
    # A zone name nobody knows is read as UTC; no zone at all means the user's zone.
    return value.replace(tzinfo=UTC if params.get("TZID") else default_tz)


def _date_list(component: Any, name: str, default_tz: tzinfo) -> list[tuple[datetime, Any]]:
    """EXDATE or RDATE entries as (start, end or duration of a period)."""
    entries: list[tuple[datetime, Any]] = []
    for prop in _values(component, name):
        for item in getattr(prop, "dts", []):
            value, extra = item.dt if isinstance(item.dt, tuple) else (item.dt, None)
            if isinstance(extra, datetime):
                extra = _moment(extra, prop.params, default_tz)
            entries.append((_moment(value, prop.params, default_tz), extra))
    return entries


def _read_event(component: Any, position: int, default_tz: tzinfo) -> _Event | None:
    start_prop = _last(component, "DTSTART")
    if start_prop is None:
        logger.warning("Skipped a calendar event without a readable start")
        return None
    start = _moment(start_prop.dt, start_prop.params, default_tz)
    all_day = not isinstance(start_prop.dt, datetime)

    days, elapsed = (1, timedelta()) if all_day else (0, timedelta(hours=1))
    end_prop = _last(component, "DTEND")
    duration_prop = _last(component, "DURATION")
    if end_prop is not None:
        end = _moment(end_prop.dt, end_prop.params, default_tz)
        if all_day:
            span = end.astimezone(default_tz).date() - start.date()
            days, elapsed = max(span.days, 0), timedelta()
        else:
            days, elapsed = 0, max(end.astimezone(UTC) - start.astimezone(UTC), timedelta())
    elif duration_prop is not None:
        length = max(duration_prop.dt, timedelta())
        days, elapsed = length.days, length - timedelta(days=length.days)

    recurrence_id = None
    if component.get("RECURRENCE-ID") is not None:
        prop = _last(component, "RECURRENCE-ID")
        if prop is None:
            # Without it, the occurrence this event replaces is unknown.
            return None
        recurrence_id = _moment(prop.dt, prop.params, default_tz)

    rule_lines = component.get("RRULE")
    rule_lines = rule_lines if isinstance(rule_lines, list) else [rule_lines]
    rules = _values(component, "RRULE")

    event = _Event(
        uid=_text(component, "UID").strip() or f"ics-event-{position}",
        summary=_text(component, "SUMMARY").strip() or "(No title)",
        description=_text(component, "DESCRIPTION") or None,
        location=_text(component, "LOCATION").strip() or None,
        html_link=_text(component, "URL").strip() or None,
        start=start,
        all_day=all_day,
        days=days,
        elapsed=elapsed,
        cancelled=_text(component, "STATUS").strip().upper() == "CANCELLED",
        recurrence_id=recurrence_id,
        rules=rules,
        unreadable_rule=any(isinstance(line, vBroken) for line in rule_lines),
    )
    event.removed = [moment for moment, _ in _date_list(component, "EXDATE", default_tz)]
    for moment, extra in _date_list(component, "RDATE", default_tz):
        end = moment + extra if isinstance(extra, timedelta) else extra
        event.added.append((moment, end))
    return event


def _rule_starts(
    event: _Event, recur: vRecur, window: tuple[datetime, datetime], default_tz: tzinfo
) -> Iterator[datetime]:
    """Starts of one rule up to the end of the window, on the clock of the event's start."""
    freq = str(recur.get("FREQ", [""])[0]).upper()
    interval = int(recur.get("INTERVAL", [1])[0])
    if freq in _SUB_DAILY or interval < 1:
        raise ValueError("unsupported rule")

    zone = event.start.tzinfo
    first = event.start.replace(tzinfo=None)
    low = window[0].astimezone(zone).replace(tzinfo=None) - _SLACK
    low -= event.end_of(event.start) - event.start
    until = window[1].astimezone(zone).replace(tzinfo=None) + _SLACK

    for value in recur.get("UNTIL", [])[:1]:
        if not isinstance(value, datetime):
            value = datetime.combine(value, time.max)
        elif value.tzinfo is not None:
            value = value.astimezone(zone).replace(tzinfo=None)
        until = min(until, value)

    # UNTIL is applied above; dateutil cannot mix it with a start without a zone.
    parts = {k: v for k, v in recur.items() if k.upper() not in ("UNTIL", "COUNT")}
    text = vRecur(parts).to_ical().decode()

    def build(dtstart: datetime, **limits: Any) -> rrule:
        return rrulestr(text, dtstart=dtstart).replace(**limits)

    count = recur.get("COUNT", [None])[0]
    if count is not None:
        count = int(count)
        # The start is the first of the counted events, even when the rule skips its day.
        if next(iter(build(first, until=first)), None) != first:
            count -= 1
        if count < 1:
            return
        rule = build(first, count=count)
    else:
        start = first
        if freq in ("DAILY", "WEEKLY") and low > first:
            # Jump whole periods, so an old series does not cost a step for every past date.
            period = timedelta(days=interval * (7 if freq == "WEEKLY" else 1))
            start = first + (low - first) // period * period
        rule = build(start, until=until)

    for occurrence in rule:
        if occurrence > until:
            return
        yield occurrence.replace(tzinfo=zone)


def _output(event: _Event, event_id: str, start: datetime, end: datetime) -> CalendarEventOut:
    return CalendarEventOut(
        id=event_id,
        summary=event.summary,
        description=event.description,
        location=event.location,
        start=start,
        end=end,
        all_day=event.all_day,
        html_link=event.html_link,
        source="google_calendar",
    )


def _overlaps(
    start: datetime, end: datetime, time_min: datetime | None, time_max: datetime | None
) -> bool:
    if time_min is not None and ensure_utc(end) <= time_min:
        return False
    return time_max is None or ensure_utc(start) < time_max


def _occurrence_id(uid: str, original: datetime) -> str:
    return f"{uid}_{original.astimezone(UTC):%Y%m%dT%H%M%SZ}"


def _series_events(
    event: _Event,
    replaced: set[datetime],
    time_min: datetime | None,
    time_max: datetime | None,
    default_tz: tzinfo,
) -> list[CalendarEventOut]:
    """The events of one VEVENT that is not itself an exception."""
    skip = {event.key(moment, default_tz) for moment in [*event.removed, *replaced]}
    # The start is always part of the series, whether or not the rule names its day.
    starts: dict[date | datetime, tuple[datetime, datetime]] = {}

    def add(start: datetime, end: datetime | None = None) -> bool:
        key = event.key(start, default_tz)
        end = end or event.end_of(start)
        if key in skip or key in starts or not _overlaps(start, end, time_min, time_max):
            return False
        starts[key] = (start, end)
        return True

    add(event.start)
    for start, end in event.added:
        add(start, end)

    expanded = False
    if event.rules and not event.unreadable_rule and time_min and time_max:
        try:
            for recur in event.rules:
                found = 0
                for start in _rule_starts(event, recur, (time_min, time_max), default_tz):
                    found += add(start)
                    if found >= MAX_OCCURRENCES_PER_EVENT:
                        break
            expanded = True
        except Exception as exc:
            logger.warning("Did not expand a calendar rule (%s)", type(exc).__name__)
    elif event.unreadable_rule:
        logger.warning("Did not expand an unreadable calendar rule")

    repeats = expanded or bool(event.added) or len(starts) > 1
    ordered = sorted(starts.values(), key=lambda pair: ensure_utc(pair[0]))
    return [
        _output(event, _occurrence_id(event.uid, start) if repeats else event.uid, start, end)
        for start, end in ordered[:MAX_OCCURRENCES_PER_EVENT]
    ]


def parse_ics_events(
    ics_text: str,
    *,
    time_min: datetime | None = None,
    time_max: datetime | None = None,
    default_tz: tzinfo = UTC,
) -> list[CalendarEventOut]:
    """Events of the feed that overlap the window, ordered by start and title.

    Rules are expanded only when both ends of the window are given.
    Raises NotACalendarError when the text holds no calendar.
    """
    min_utc = ensure_utc(time_min)
    max_utc = ensure_utc(time_max)

    series: list[_Event] = []
    exceptions: list[_Event] = []
    position = 0
    for calendar in _read_components(ics_text):
        for component in calendar.walk("VEVENT"):
            position += 1
            try:
                event = _read_event(component, position, default_tz)
            except Exception as exc:
                logger.warning("Skipped an unreadable calendar event (%s)", type(exc).__name__)
                continue
            if event is not None:
                (series if event.recurrence_id is None else exceptions).append(event)

    replaced: dict[str, set[datetime]] = {}
    for event in exceptions:
        replaced.setdefault(event.uid, set()).add(event.recurrence_id)

    events: list[CalendarEventOut] = []
    for event in series:
        if event.cancelled:
            continue
        try:
            events += _series_events(
                event, replaced.get(event.uid, set()), min_utc, max_utc, default_tz
            )
        except Exception as exc:
            logger.warning("Skipped an unreadable calendar event (%s)", type(exc).__name__)

    for event in exceptions:
        if event.cancelled:
            continue
        try:
            end = event.end_of(event.start)
            if _overlaps(event.start, end, min_utc, max_utc):
                event_id = _occurrence_id(event.uid, event.recurrence_id)
                events.append(_output(event, event_id, event.start, end))
        except Exception as exc:
            logger.warning("Skipped an unreadable calendar event (%s)", type(exc).__name__)

    events.sort(key=lambda e: (ensure_utc(e.start), e.summary))
    return events
