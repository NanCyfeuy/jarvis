"""Repeat rules for reminders: parsing, canonical form, and the next times.

The supported subset of RFC 5545 is ``FREQ=DAILY|WEEKLY|MONTHLY`` with an optional
``INTERVAL`` (1-366) and, for monthly rules, an optional ``BYMONTHDAY`` (1-31).
Unlike RFC 5545, a month shorter than ``BYMONTHDAY`` uses its last day.
"""

import calendar
import logging
import re
from collections.abc import Iterator
from dataclasses import dataclass
from datetime import date, datetime, timedelta, tzinfo

from app.schemas.finance import RecurringFrequency
from app.services.common import ensure_utc
from app.services.finance_recurring import next_occurrence_after

logger = logging.getLogger(__name__)

_FREQUENCIES: dict[str, RecurringFrequency] = {
    "DAILY": "daily",
    "WEEKLY": "weekly",
    "MONTHLY": "monthly",
}
_PREFIX = "RRULE:"
_NUMBER = re.compile(r"[0-9]{1,3}")
_MAX_INTERVAL = 366
_MAX_MONTH_DAY = 31


@dataclass(frozen=True)
class RecurrenceRule:
    frequency: RecurringFrequency
    interval: int = 1
    by_month_day: int | None = None

    def format(self) -> str:
        parts = [f"FREQ={self.frequency.upper()}"]
        if self.interval != 1:
            parts.append(f"INTERVAL={self.interval}")
        if self.by_month_day is not None:
            parts.append(f"BYMONTHDAY={self.by_month_day}")
        return ";".join(parts)


def _parse_number(name: str, raw: str, maximum: int) -> int:
    if _NUMBER.fullmatch(raw) is None or not 1 <= int(raw) <= maximum:
        raise ValueError(f"{name} must be a whole number from 1 to {maximum}")
    return int(raw)


def parse_rule(rule: str | None) -> RecurrenceRule | None:
    """Return the parsed rule, ``None`` for a blank one, or raise ``ValueError``."""
    text = (rule or "").strip().upper()
    if not text:
        return None

    parts: dict[str, str] = {}
    for part in text.removeprefix(_PREFIX).split(";"):
        name, separator, value = part.partition("=")
        if not separator or name not in ("FREQ", "INTERVAL", "BYMONTHDAY"):
            raise ValueError("Only FREQ, INTERVAL and BYMONTHDAY are supported")
        if name in parts:
            raise ValueError(f"{name} is repeated")
        parts[name] = value

    frequency = _FREQUENCIES.get(parts.get("FREQ", ""))
    if frequency is None:
        raise ValueError("FREQ must be DAILY, WEEKLY or MONTHLY")
    interval = _parse_number("INTERVAL", parts.get("INTERVAL", "1"), _MAX_INTERVAL)

    by_month_day: int | None = None
    if "BYMONTHDAY" in parts:
        if frequency != "monthly":
            raise ValueError("BYMONTHDAY is only allowed with FREQ=MONTHLY")
        by_month_day = _parse_number("BYMONTHDAY", parts["BYMONTHDAY"], _MAX_MONTH_DAY)
    return RecurrenceRule(frequency, interval, by_month_day)


def parse_stored_rule(rule: str | None) -> RecurrenceRule | None:
    """Like :func:`parse_rule`, but an unsupported stored value means "does not repeat"."""
    try:
        return parse_rule(rule)
    except ValueError as exc:
        logger.warning("Ignoring unsupported recurrence rule %r: %s", rule, exc)
        return None


def month_day_on(day: int, month: date) -> int:
    """``day``, limited to the last day of the month that ``month`` is in."""
    return min(day, calendar.monthrange(month.year, month.month)[1])


def _occurrence_dates(start: date, rule: RecurrenceRule, from_date: date) -> Iterator[date]:
    """Dates after ``start`` on the rule's grid, beginning close to ``from_date``."""
    monthly = rule.frequency == "monthly"
    anchor = rule.by_month_day or start.day
    # Monthly rules step through first-of-month dates so that the anchor day does
    # not depend on how long the month of ``start`` is.
    base = start.replace(day=1) if monthly else start
    if monthly:
        from_date = from_date.replace(day=1)

    cursor: date | None = base
    if from_date > base:
        cursor = next_occurrence_after(
            base, rule.frequency, rule.interval, from_date - timedelta(days=1), None
        )
    while cursor is not None:
        day = cursor.replace(day=month_day_on(anchor, cursor)) if monthly else cursor
        if day > start:
            yield day
        cursor = next_occurrence_after(base, rule.frequency, rule.interval, cursor, None)


def next_occurrences(
    remind_at: datetime,
    rule: str | None,
    tz: tzinfo,
    *,
    after: datetime,
    count: int,
    lead: timedelta = timedelta(0),
    until: date | None = None,
) -> list[datetime]:
    """Up to ``count`` UTC times later than ``after``, starting at ``remind_at``.

    Repeats keep the local clock time of ``remind_at`` in ``tz``. The list ends
    early when a date would fall outside the supported range.

    With ``lead`` the rule and ``until``, the last local date, are those of an event
    that starts so much later than the reminder.
    """
    first = ensure_utc(remind_at)
    lower = ensure_utc(after)
    assert first is not None and lower is not None
    if lead or until is not None:
        starts = _times_after(first + lead, rule, tz, lower=lower + lead, count=count)
        return [
            start - lead
            for start in starts
            if until is None or start.astimezone(tz).date() <= until
        ]
    return _times_after(first, rule, tz, lower=lower, count=count)


def _times_after(
    first: datetime, rule: str | None, tz: tzinfo, *, lower: datetime, count: int
) -> list[datetime]:

    results = [first] if first > lower and count > 0 else []
    parsed = parse_stored_rule(rule)
    if parsed is None or len(results) >= count:
        return results

    try:
        local = first.astimezone(tz)
        # One day of slack covers the offset between local and UTC dates.
        from_date = max(first, lower).astimezone(tz).date() - timedelta(days=1)
        for day in _occurrence_dates(local.date(), parsed, from_date):
            occurrence = ensure_utc(datetime.combine(day, local.timetz()))
            assert occurrence is not None
            if occurrence > lower and occurrence > first:
                results.append(occurrence)
                if len(results) >= count:
                    break
    except OverflowError:
        # Converting a time at the edge of the calendar can leave the supported range.
        logger.info("Repeat times stop at the end of the supported date range")
    return results


def repeat_days(start: date, rule: RecurrenceRule | None, first: date, last: date) -> list[date]:
    """The days from ``first`` to ``last`` on which something that began on ``start`` is."""
    days = [start] if first <= start <= last else []
    if rule is not None:
        for day in _occurrence_dates(start, rule, first):
            if day > last:
                break
            if day >= first:
                days.append(day)
    return days
