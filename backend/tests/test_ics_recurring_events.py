"""Calendar feeds: repeating events, their exceptions, and the parts around them."""

import time
from datetime import UTC, datetime, timedelta
from zoneinfo import ZoneInfo

from app.schemas.calendar import CalendarEventOut
from app.services.calendar import detect_calendar_conflicts, parse_ics_events

SINGAPORE = ZoneInfo("Asia/Singapore")
# Monday 21 December 2026 to the next Monday.
WEEK_START = datetime(2026, 12, 21, tzinfo=SINGAPORE)
STANDUP = (
    "UID:standup",
    "SUMMARY:Standup",
    "DTSTART;TZID=Asia/Singapore:20261102T090000",
    "DTEND;TZID=Asia/Singapore:20261102T093000",
    "RRULE:FREQ=WEEKLY;BYDAY=MO,WE",
)


def _event(*lines: str) -> str:
    return "\r\n".join(("BEGIN:VEVENT", *lines, "END:VEVENT"))


def _parse(
    *events: str, start: datetime = WEEK_START, days: int = 7
) -> list[CalendarEventOut]:
    feed = "\r\n".join(("BEGIN:VCALENDAR", "VERSION:2.0", *events, "END:VCALENDAR", ""))
    return parse_ics_events(
        feed, time_min=start, time_max=start + timedelta(days=days), default_tz=SINGAPORE
    )


def _times(events: list[CalendarEventOut]) -> list[str]:
    return [e.start.astimezone(SINGAPORE).strftime("%d %H:%M") for e in events]


def test_a_repeating_event_is_listed_on_each_of_its_days() -> None:
    events = _parse(_event(*STANDUP))
    assert _times(events) == ["21 09:00", "23 09:00"]
    assert {e.end - e.start for e in events} == {timedelta(minutes=30)}
    assert len({e.id for e in events}) == 2
    assert all(e.id.startswith("standup") for e in events)


def test_a_single_event_keeps_its_id() -> None:
    single = _event("UID:one", "SUMMARY:One", "DTSTART:20261222T010000Z", "DTEND:20261222T020000Z")
    assert [e.id for e in _parse(single)] == ["one"]


def test_removed_and_added_dates() -> None:
    events = _parse(
        _event(
            *STANDUP,
            "EXDATE;TZID=Asia/Singapore:20261221T090000,20261228T090000",
            "RDATE;TZID=Asia/Singapore:20261225T110000",
        )
    )
    assert _times(events) == ["23 09:00", "25 11:00"]


def test_a_changed_occurrence_replaces_the_original() -> None:
    def changed(original: str, start: str) -> str:
        return _event(
            "UID:standup",
            f"RECURRENCE-ID;TZID=Asia/Singapore:{original}T090000",
            "SUMMARY:Moved",
            f"DTSTART;TZID=Asia/Singapore:{start}",
            "DURATION:PT1H",
        )

    events = _parse(
        changed("20261223", "20261224T150000"),
        _event(*STANDUP),
        changed("20261221", "20261229T150000"),
        changed("20261230", "20261226T100000"),
    )
    assert _times(events) == ["24 15:00", "26 10:00"]
    assert {e.summary for e in events} == {"Moved"}
    assert len({e.id for e in events}) == 2


def test_a_cancelled_occurrence_is_left_out() -> None:
    cancelled = _event(
        "UID:standup",
        "RECURRENCE-ID:20261223T010000Z",
        "STATUS:CANCELLED",
        "DTSTART:20261223T010000Z",
    )
    assert _times(_parse(_event(*STANDUP), cancelled)) == ["21 09:00"]


def test_a_rule_that_ends() -> None:
    def ending(rule_end: str) -> str:
        return _event(*STANDUP[:-1], f"RRULE:FREQ=WEEKLY;BYDAY=MO,WE;{rule_end}")

    assert _parse(ending("UNTIL=20261201T000000Z")) == []
    assert _parse(ending("COUNT=4")) == []
    assert _times(_parse(ending("COUNT=15"))) == ["21 09:00"]
    # A plain date is common in feeds although the start has a time.
    assert _times(_parse(ending("UNTIL=20261221"))) == ["21 09:00"]


def test_a_yearly_all_day_event() -> None:
    birthday = _event(
        "UID:b", "SUMMARY:Birthday", "DTSTART;VALUE=DATE:19901225", "RRULE:FREQ=YEARLY"
    )
    (event,) = _parse(birthday)
    assert event.all_day is True
    assert event.start == datetime(2026, 12, 25, tzinfo=SINGAPORE)
    assert event.end == datetime(2026, 12, 26, tzinfo=SINGAPORE)


def test_the_local_hour_stays_when_the_clocks_change() -> None:
    review = _event(
        "UID:r",
        "SUMMARY:Review",
        "DTSTART;TZID=Europe/Berlin:20260302T090000",
        "DTEND;TZID=Europe/Berlin:20260302T100000",
        "RRULE:FREQ=WEEKLY",
    )
    events = _parse(review, start=datetime(2026, 3, 23, tzinfo=UTC), days=14)
    assert [e.start.astimezone(UTC).hour for e in events] == [8, 7]


def test_an_occurrence_that_began_before_the_window_is_listed() -> None:
    night = _event(
        "UID:n",
        "SUMMARY:Night shift",
        "DTSTART;TZID=Asia/Singapore:20261101T230000",
        "DTEND;TZID=Asia/Singapore:20261102T020000",
        "RRULE:FREQ=WEEKLY",
    )
    assert _times(_parse(night)) == ["20 23:00", "27 23:00"]


def test_the_text_of_an_alarm_is_not_the_description() -> None:
    (event,) = _parse(
        _event(
            "UID:a",
            "SUMMARY:Plan\\, review",
            "DESCRIPTION:Bring notes",
            "DTSTART:20261222T010000Z",
            "DURATION:PT3H",
            "BEGIN:VALARM",
            "ACTION:DISPLAY",
            "DESCRIPTION:This is an event reminder",
            "TRIGGER:-PT10M",
            "END:VALARM",
        )
    )
    assert event.summary == "Plan, review"
    assert event.description == "Bring notes"
    assert event.end - event.start == timedelta(hours=3)


def test_a_windows_time_zone_name() -> None:
    (event,) = _parse(
        _event(
            "UID:w", "SUMMARY:Call", "DTSTART;TZID=W. Europe Standard Time:20261222T090000"
        )
    )
    assert event.start.astimezone(UTC).hour == 8


def test_a_broken_event_does_not_hide_the_others() -> None:
    events = _parse(
        _event("UID:x", "SUMMARY:Broken date", "DTSTART:2026xx"),
        _event("UID:y", "SUMMARY:Broken rule", "DTSTART:20261222T030000Z", "RRULE:FREQ=OFTEN"),
        _event("UID:z", "SUMMARY:No start"),
        _event(*STANDUP),
    )
    assert _times(events) == ["21 09:00", "22 11:00", "23 09:00"]


def test_a_rule_below_one_day_is_not_expanded() -> None:
    ticking = _event(
        "UID:t", "SUMMARY:Tick", "DTSTART:20160101T000000Z", "RRULE:FREQ=SECONDLY"
    )
    started = time.monotonic()
    events = _parse(ticking, _event(*STANDUP))
    assert time.monotonic() - started < 2
    assert _times(events) == ["21 09:00", "23 09:00"]


def test_repeating_events_are_checked_for_conflicts() -> None:
    dentist = _event(
        "UID:d", "SUMMARY:Dentist", "DTSTART:20261223T011500Z", "DTEND:20261223T021500Z"
    )
    (conflict,) = detect_calendar_conflicts(_parse(_event(*STANDUP), dentist))
    assert conflict.overlap_minutes == 15
