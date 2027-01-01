from datetime import UTC, date, datetime, timedelta
from pathlib import Path
from typing import Any
from zoneinfo import ZoneInfo

from tests.assistant import Assistant, assistant

ZONE = ZoneInfo("Asia/Jakarta")
SOON = datetime.now(ZONE).date() + timedelta(days=3)
PHONE = "installation-one"


def _ms(moment: datetime) -> int:
    return int(moment.timestamp()) * 1000


def _at(day: date, hour: int, zone: ZoneInfo = ZONE) -> int:
    return _ms(datetime(day.year, day.month, day.day, hour, tzinfo=zone))


def _on(day: date) -> dict[str, str]:
    start = datetime(day.year, day.month, day.day, tzinfo=ZONE)
    return {"time_min": start.isoformat(), "time_max": (start + timedelta(days=1)).isoformat()}


async def _connect(ai: Assistant, calendar: str = "7", phone: str = PHONE) -> dict[str, Any]:
    return await ai.send(
        "PUT",
        "/calendar/device",
        {
            "installation_id": phone,
            "calendar_id": calendar,
            "calendar_name": "Personal",
            "account_name": "someone@example.com",
        },
    )


async def _ready(ai: Assistant, zone: str = "Asia/Jakarta") -> None:
    await ai.send("PATCH", "/preferences", {"timezone": zone, "language": "id"})
    await _connect(ai)


async def _make(ai: Assistant, **fields: Any) -> dict[str, Any]:
    body = {"title": "Rapat", "day": SOON.isoformat(), "start_time": "14:00", **fields}
    return await ai.send("POST", "/events", body)


async def _changes(ai: Assistant, phone: str = PHONE) -> dict[str, Any]:
    return await ai.get("/calendar/device/changes", installation_id=phone)


async def _report(ai: Assistant, calendar: str = "7", **parts: Any) -> dict[str, Any]:
    body = {"installation_id": PHONE, "calendar_id": calendar, **parts}
    return await ai.send("POST", "/calendar/device/report", body)


def _row(sent: dict[str, Any], row: int = 100, **changed: Any) -> dict[str, Any]:
    """The row that the phone holds after it wrote what was sent."""
    keys = ("title", "note", "place", "start_ms", "end_ms", "duration", "all_day")
    kept = {key: sent[key] for key in (*keys, "time_zone", "rrule")}
    return {**kept, "row": row, "calendar_id": "7", **changed}


async def _copy(ai: Assistant, row: int = 100) -> tuple[dict[str, Any], dict[str, Any]]:
    """Send the one waiting event to the phone, and return what was sent and written."""
    [sent] = (await _changes(ai))["events"]
    written = _row(sent, row)
    await _report(ai, written=[{"id": sent["id"], "version": sent["version"], "row": written}])
    return sent, written


async def _event(ai: Assistant, event_id: str) -> dict[str, Any]:
    return await ai.get(f"/events/{event_id}")


async def _exists(ai: Assistant, event_id: str) -> bool:
    answer = await ai.client.get(f"/api/v1/events/{event_id}", headers=ai.headers)
    return answer.status_code == 200


async def test_first_copy_and_a_change_here(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await _ready(ai)
        made = await _make(ai, place="Aula")
        assert made["sync"] == "waiting"
        sent, _ = await _copy(ai)
        assert (sent["start_ms"], sent["end_ms"]) == (_at(SOON, 14), _at(SOON, 15))
        assert (sent["time_zone"], sent["rrule"], sent["copy"]) == ("Asia/Jakarta", None, None)
        assert (await _event(ai, made["id"]))["sync"] == "synced"
        changes = await _changes(ai)
        assert changes["events"] == [] and changes["deleted"] == []
        assert [(c["id"], c["copy"]["row"]) for c in changes["copies"]] == [(made["id"], 100)]

        await ai.send("PATCH", f"/events/{made['id']}", {"title": "Rapat tim"})
        [again] = (await _changes(ai))["events"]
        assert again["title"] == "Rapat tim" and again["copy"]["row"] == 100
        # One that the phone refused stays, and says why.
        refused = {"id": made["id"], "version": again["version"], "error": "Refused"}
        await _report(ai, written=[refused])
        assert (await _event(ai, made["id"]))["sync"] == "refused"
        # A report about an older state does not settle a newer one.
        await ai.send("PATCH", f"/events/{made['id']}", {"title": "Rapat besar"})
        done = {"id": made["id"], "version": again["version"], "row": _row(again)}
        await _report(ai, written=[done])
        assert (await _event(ai, made["id"]))["sync"] == "waiting"


async def test_change_and_deletion_in_the_calendar(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await _ready(ai)
        made = await _make(ai, remind_minutes=30)
        _, written = await _copy(ai)
        same = {"id": made["id"], "row": written}
        assert await _report(ai, copies=[same]) == {"changed": 0, "deleted": 0}

        # Moved one hour, and written as a calendar app can write it.
        moved = {
            **written,
            "title": "Rapat pindah",
            "start_ms": _at(SOON, 16),
            "end_ms": _at(SOON, 17),
        }
        result = await _report(ai, copies=[{"id": made["id"], "row": moved}])
        assert result == {"changed": 1, "deleted": 0}
        event = await _event(ai, made["id"])
        assert (event["title"], event["start_time"], event["end_time"]) == (
            "Rapat pindah",
            "16:00",
            "17:00",
        )
        assert event["sync"] == "synced" and event["remind_minutes"] == 30
        [reminder] = (await ai.get("/reminders"))["items"]
        assert datetime.fromisoformat(reminder["remind_at"]).astimezone(ZONE).hour == 15

        result = await _report(ai, copies=[{"id": made["id"], "gone": True}])
        assert result == {"changed": 0, "deleted": 1}
        assert not await _exists(ai, made["id"])
        assert (await ai.get("/reminders"))["items"] == []
        assert (await _changes(ai))["deleted"] == []


async def test_deletion_here(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await _ready(ai)
        made = await _make(ai)
        await _copy(ai)
        await ai.send("DELETE", f"/events/{made['id']}")
        [gone] = (await _changes(ai))["deleted"]
        assert (gone["id"], gone["copy"]["row"]) == (made["id"], 100)
        # Nothing is forgotten until the phone tells that it did it.
        await _report(ai)
        assert len((await _changes(ai))["deleted"]) == 1
        await _report(ai, deleted=[made["id"]])
        assert (await _changes(ai))["deleted"] == []


async def test_a_store_that_tells_nothing_deletes_nothing(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await _ready(ai)
        made = await _make(ai)
        _, written = await _copy(ai)
        for silent in (
            {},
            {"copies": []},
            {"copies": [{"id": made["id"]}]},
            # A row that does not tell when it is.
            {"copies": [{"id": made["id"], "row": {**written, "start_ms": None}}]},
            {"copies": [{"id": made["id"], "row": {**written, "calendar_id": "9"}}]},
            {"instances": []},
        ):
            assert (await _report(ai, **silent))["deleted"] == 0
            assert await _exists(ai, made["id"])
        # The calendar was changed meanwhile, so what was read is of the old one.
        await _connect(ai, calendar="8")
        late = await ai.client.post(
            "/api/v1/calendar/device/report",
            headers=ai.headers,
            json={
                "installation_id": PHONE,
                "calendar_id": "7",
                "copies": [{"id": made["id"], "gone": True}],
            },
        )
        assert late.status_code == 409 and await _exists(ai, made["id"])
        # Everything goes to the new one. Where it was is told, and left alone there.
        changes = await _changes(ai)
        [sent] = changes["events"]
        assert changes["calendar_id"] == "8" and sent["copy"]["calendar_id"] == "7"
        assert changes["copies"] == []
        await _report(ai, calendar="8", copies=[{"id": made["id"], "gone": True}])
        assert await _exists(ai, made["id"])


async def test_only_the_installation_that_connected(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await _ready(ai)
        made = await _make(ai)
        await _copy(ai)
        other = await _changes(ai, "installation-two")
        assert other["active"] is False and other["events"] == [] and other["copies"] == []
        refused = await ai.client.post(
            "/api/v1/calendar/device/report",
            headers=ai.headers,
            json={
                "installation_id": "installation-two",
                "calendar_id": "7",
                "copies": [{"id": made["id"], "gone": True}],
            },
        )
        assert refused.status_code == 409 and await _exists(ai, made["id"])
        # Connecting the same calendar again changes nothing.
        await _connect(ai)
        assert (await _changes(ai))["events"] == []
        await ai.send("DELETE", "/integrations/google_calendar")
        assert (await _changes(ai))["active"] is False
        assert (await _event(ai, made["id"]))["sync"] == "local"
        # The copy is still known afterwards, so none is made twice.
        await _connect(ai)
        [sent] = (await _changes(ai))["events"]
        assert sent["copy"]["row"] == 100


async def test_other_events_are_listed(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await _ready(ai)
        made = await _make(ai)
        await _copy(ai)
        next_day = SOON + timedelta(days=1)
        other = {"row": 5, "title": "Dokter", "begin_ms": _at(SOON, 9), "end_ms": _at(SOON, 10)}
        whole = {
            "row": 6,
            "title": "Libur",
            "begin_ms": _ms(datetime(next_day.year, next_day.month, next_day.day, tzinfo=UTC)),
            "end_ms": _ms(datetime(next_day.year, next_day.month, next_day.day, tzinfo=UTC))
            + 86_400_000,
            "all_day": True,
        }
        copy = {**other, "row": 100, "title": "Rapat"}
        marked = {**other, "row": 101, "title": "Rapat", "copy_of": made["id"]}
        await _report(ai, instances=[other, whole, copy, marked])
        listed = await ai.get("/calendar/events", **_on(SOON))
        assert listed["auth_type"] == "device" and listed["warning"] is None
        assert [(i["summary"], i["source"]) for i in listed["items"]] == [
            ("Dokter", "phone"),
            ("Rapat", "jarvis"),
        ]
        [item] = (await ai.get("/calendar/events", **_on(next_day)))["items"]
        assert (item["summary"], item["all_day"]) == ("Libur", True)
        assert (await ai.get("/calendar/events", **_on(next_day + timedelta(days=1))))[
            "items"
        ] == []
        # A report without them keeps what was told before.
        await _report(ai)
        assert len((await ai.get("/calendar/events", **_on(SOON)))["items"]) == 2


async def test_repeating_and_all_day_events(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await _ready(ai)
        weekly = await _make(ai, title="Futsal", repeat="weekly")
        sent, written = await _copy(ai)
        assert (sent["end_ms"], sent["duration"]) == (None, "P3600S")
        assert sent["rrule"] == "FREQ=WEEKLY"
        # As a sync with Google writes it back: the same, in other words.
        weekday = ("MO", "TU", "WE", "TH", "FR", "SA", "SU")[SOON.weekday()]
        reworded = {**written, "duration": "PT1H", "rrule": f"FREQ=WEEKLY;WKST=SU;BYDAY={weekday}"}
        state = {"id": weekly["id"], "row": reworded}
        assert await _report(ai, copies=[state]) == {"changed": 0, "deleted": 0}
        await ai.send("DELETE", f"/events/{weekly['id']}")
        await _report(ai, deleted=[weekly["id"]])

        last = SOON + timedelta(days=2)
        whole = await _make(ai, title="Libur", start_time=None, end_day=last.isoformat())
        sent, written = await _copy(ai, row=101)
        midnight = datetime(SOON.year, SOON.month, SOON.day, tzinfo=UTC)
        assert (sent["all_day"], sent["time_zone"]) == (True, "UTC")
        assert sent["start_ms"] == _ms(midnight)
        assert sent["end_ms"] == _ms(midnight + timedelta(days=3))
        assert (await _report(ai, copies=[{"id": whole["id"], "row": written}]))["changed"] == 0
        event = await _event(ai, whole["id"])
        assert (event["end_day"], event["start_time"]) == (last.isoformat(), None)
        shorter = {**written, "end_ms": _ms(midnight + timedelta(days=1))}
        await _report(ai, copies=[{"id": whole["id"], "row": shorter}])
        assert (await _event(ai, whole["id"]))["end_day"] == SOON.isoformat()


async def test_a_day_with_a_change_of_summer_time(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        zone = ZoneInfo("Europe/Berlin")
        await _ready(ai, "Europe/Berlin")
        # The clocks go forward on 28 March 2027 at 02:00.
        day = date(2027, 3, 27)
        made = await _make(
            ai, day=day.isoformat(), start_time="22:00", end_time="06:00", repeat="daily"
        )
        sent, written = await _copy(ai)
        assert sent["start_ms"] == _at(day, 22, zone)
        # Eight hours between the times of day, also on the shorter night.
        assert sent["duration"] == "P28800S"
        await ai.send("PATCH", f"/events/{made['id']}", {"repeat": None})
        [sent] = (await _changes(ai))["events"]
        assert sent["end_ms"] - sent["start_ms"] == 7 * 3_600_000
        written = _row(sent)
        done = {"id": made["id"], "version": sent["version"], "row": written}
        await _report(ai, written=[done])
        assert await _report(ai, copies=[{"id": made["id"], "row": written}]) == {
            "changed": 0,
            "deleted": 0,
        }
        event = await _event(ai, made["id"])
        assert (event["start_time"], event["end_time"]) == ("22:00", "06:00")
