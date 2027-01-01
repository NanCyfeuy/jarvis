"""Calendar feeds through the API, and feeds that are unusual or damaged."""

from datetime import UTC, datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

import httpx
import pytest

from app.schemas.calendar import CalendarEventOut
from app.services.calendar import parse_ics_events
from app.services.ics_feed import MAX_OCCURRENCES_PER_EVENT, NotACalendarError
from tests.test_calendar import _make_app_client, _patch_httpx, _setup_owner

SINGAPORE = ZoneInfo("Asia/Singapore")
WEEK_START = datetime(2026, 12, 21, tzinfo=SINGAPORE)


def _event(*lines: str) -> str:
    return "\r\n".join(("BEGIN:VEVENT", *lines, "END:VEVENT"))


def _calendar(*parts: str) -> str:
    return "\r\n".join(("BEGIN:VCALENDAR", "VERSION:2.0", *parts, "END:VCALENDAR", ""))


def _parse(text: str, start: datetime = WEEK_START, days: int = 7) -> list[CalendarEventOut]:
    return parse_ics_events(
        text, time_min=start, time_max=start + timedelta(days=days), default_tz=SINGAPORE
    )


def _times(events: list[CalendarEventOut]) -> list[str]:
    return [e.start.astimezone(SINGAPORE).strftime("%d %H:%M") for e in events]


async def _get(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, body: str, path: str
) -> httpx.Response:
    ics_url = "https://calendar.example.com/private/basic.ics"
    _patch_httpx(monkeypatch, lambda request: httpx.Response(200, text=body))
    async for client, _app, _cfg in _make_app_client(tmp_path / "feed.db"):
        headers, _uid = await _setup_owner(client)
        connected = await client.post(
            "/api/v1/integrations/google_calendar/connect",
            headers=headers,
            json={"auth_type": "ics_url", "credential": ics_url},
        )
        assert connected.status_code == 200, connected.text
        response = await client.get(
            f"/api/v1/calendar/{path}",
            headers=headers,
            params={"time_min": "2026-12-21T00:00:00Z", "time_max": "2026-12-28T00:00:00Z"},
        )
    assert ics_url not in response.text
    return response


@pytest.mark.parametrize(
    "body",
    ["<!DOCTYPE html><html><body>Sign in: to continue</body></html>", ""],
    ids=["login-page", "empty"],
)
async def test_a_link_that_gives_no_calendar_is_an_error(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, body: str
) -> None:
    response = await _get(tmp_path, monkeypatch, body, "events")
    assert response.status_code == 200, response.text
    assert response.json()["warning_code"] == "CALENDAR_UPSTREAM_UNAVAILABLE"
    assert "The calendar link did not return a calendar" in response.text


REPEATING = _calendar(
    _event(
        "UID:standup",
        "SUMMARY:Standup",
        "DTSTART:20261102T010000Z",
        "DTEND:20261102T013000Z",
        "RRULE:FREQ=WEEKLY;BYDAY=MO,WE",
    ),
    _event("UID:d", "SUMMARY:Dentist", "DTSTART:20261223T011500Z", "DTEND:20261223T021500Z"),
)


async def test_a_repeating_event_through_the_events_route(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    response = await _get(tmp_path, monkeypatch, REPEATING, "events")
    assert response.status_code == 200, response.text
    assert [item["id"] for item in response.json()["items"]] == [
        "standup_20261221T010000Z",
        "standup_20261223T010000Z",
        "d",
    ]


async def test_a_repeating_event_through_the_conflicts_route(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    response = await _get(tmp_path, monkeypatch, REPEATING, "conflicts")
    assert response.status_code == 200, response.text
    (conflict,) = response.json()["conflicts"]
    assert conflict["overlap_minutes"] == 15
    assert conflict["event_a"]["id"] == "standup_20261223T010000Z"


def test_an_all_day_series_with_an_all_day_exception_date() -> None:
    feed = _calendar(
        _event(
            "UID:x",
            "DTSTART;VALUE=DATE:20261221",
            "RRULE:FREQ=DAILY;COUNT=3",
            "EXDATE;VALUE=DATE:20261222",
        )
    )
    events = _parse(feed)
    assert _times(events) == ["21 00:00", "23 00:00"]
    assert all(e.all_day and e.end - e.start == timedelta(days=1) for e in events)


def test_two_calendars_in_one_text() -> None:
    feed = _calendar(_event("UID:a", "DTSTART:20261222T010000Z")) + _calendar(
        _event("UID:b", "DTSTART:20261223T010000Z")
    )
    assert [e.id for e in _parse(feed)] == ["a", "b"]


def test_events_without_an_id() -> None:
    feed = _calendar(
        _event("SUMMARY:First", "DTSTART:20261222T010000Z"),
        _event("SUMMARY:Second", "DTSTART:20261223T010000Z", "RRULE:FREQ=DAILY;COUNT=2"),
    )
    assert [e.id for e in _parse(feed)] == [
        "ics-event-1",
        "ics-event-2_20261223T010000Z",
        "ics-event-2_20261224T010000Z",
    ]


OFFICE_ZONE = "\r\n".join(
    (
        "BEGIN:VTIMEZONE",
        "TZID:Office Zone",
        "BEGIN:STANDARD",
        "DTSTART:19701025T030000",
        "TZOFFSETFROM:+0200",
        "TZOFFSETTO:+0100",
        "RRULE:FREQ=YEARLY;BYDAY=-1SU;BYMONTH=10",
        "END:STANDARD",
        "BEGIN:DAYLIGHT",
        "DTSTART:19700329T020000",
        "TZOFFSETFROM:+0100",
        "TZOFFSETTO:+0200",
        "RRULE:FREQ=YEARLY;BYDAY=-1SU;BYMONTH=3",
        "END:DAYLIGHT",
        "END:VTIMEZONE",
    )
)
OFFICE_EVENT = _event("UID:o", "DTSTART;TZID=Office Zone:20260323T090000", "RRULE:FREQ=WEEKLY")


def test_a_time_zone_defined_by_the_feed() -> None:
    start = datetime(2026, 3, 23, tzinfo=UTC)
    events = _parse(_calendar(OFFICE_ZONE, OFFICE_EVENT), start=start, days=14)
    assert [e.start.astimezone(UTC).hour for e in events] == [8, 7]
    # The definition belongs to that feed only: elsewhere the name is unknown.
    other = _parse(_calendar(OFFICE_EVENT), start=start, days=14)
    assert [e.start.astimezone(UTC).hour for e in other] == [9, 9]


def test_a_monthly_rule_on_the_31st_skips_shorter_months() -> None:
    feed = _calendar(_event("UID:m", "DTSTART:20260131T010000Z", "RRULE:FREQ=MONTHLY"))
    events = _parse(feed, start=datetime(2026, 1, 1, tzinfo=UTC), days=181)
    assert [e.start.astimezone(UTC).strftime("%m-%d") for e in events] == [
        "01-31",
        "03-31",
        "05-31",
    ]


@pytest.mark.parametrize(
    ("rule", "expected"),
    [
        ("FREQ=WEEKLY;BYDAY=WE", ["21 09:00", "23 09:00"]),
        ("FREQ=WEEKLY;BYDAY=WE;COUNT=2", ["21 09:00", "23 09:00"]),
        ("FREQ=WEEKLY;BYDAY=WE;COUNT=1", ["21 09:00"]),
    ],
)
def test_the_start_is_listed_when_the_rule_names_another_day(
    rule: str, expected: list[str]
) -> None:
    feed = _calendar(
        _event("UID:s", "DTSTART;TZID=Asia/Singapore:20261221T090000", f"RRULE:{rule}")
    )
    assert _times(_parse(feed)) == expected


def test_no_rule_is_expanded_without_both_ends_of_the_window() -> None:
    feed = _calendar(_event("UID:a", "DTSTART:20261221T010000Z", "RRULE:FREQ=DAILY"))
    events = parse_ics_events(feed, time_min=WEEK_START)
    assert [e.id for e in events] == ["a"]


def test_the_number_of_occurrences_is_limited() -> None:
    feed = _calendar(_event("UID:a", "DTSTART:20200101T010000Z", "RRULE:FREQ=DAILY"))
    events = _parse(feed, start=datetime(2024, 1, 1, tzinfo=UTC), days=900)
    assert len(events) == MAX_OCCURRENCES_PER_EVENT


def test_damaged_parts_do_not_hide_the_calendar() -> None:
    alarm = ("BEGIN:VALARM", "ACTION:DISPLAY", "TRIGGER:soon", "END:VALARM")
    feed = "\ufeff" + _calendar(
        "a line that means nothing",
        _event("UID:zone", "DTSTART;TZID=America:20261222T010000"),
        _event("UID:alarm", "DTSTART:20261222T020000Z", *alarm),
        _event("UID:exception", "RECURRENCE-ID:never", "DTSTART:20261222T030000Z"),
    )
    assert [e.id for e in _parse(feed)] == ["zone", "alarm"]


@pytest.mark.parametrize(
    "text",
    ["BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:cut", "plain words"],
    ids=["cut-off", "plain-text"],
)
def test_text_without_a_whole_calendar_is_refused(text: str) -> None:
    with pytest.raises(NotACalendarError):
        _parse(text)
