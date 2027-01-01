import json
from datetime import UTC, date, datetime, timedelta
from pathlib import Path
from typing import Any
from zoneinfo import ZoneInfo

import httpx
import pytest
from sqlalchemy import select

from app.core.security import encrypt_secret
from app.models.event import DeletedEvent, Event
from app.models.integration import IntegrationConnection
from app.services import event_sync
from app.services.context_builder import build_chat_messages
from app.services.event_sync import google_body, read_google
from tests.assistant import Assistant, assistant
from tests.test_calendar import _make_app_client, _patch_httpx, _setup_owner

ZONE = ZoneInfo("Asia/Jakarta")
NOW = datetime.now(ZONE)
SOON = NOW.date() + timedelta(days=3)


def _on(day: date) -> dict[str, str]:
    start = datetime(day.year, day.month, day.day, tzinfo=ZONE)
    return {
        "time_min": start.isoformat(),
        "time_max": (start + timedelta(days=1)).isoformat(),
    }


async def _zone(ai: Assistant) -> None:
    await ai.send("PATCH", "/preferences", {"timezone": "Asia/Jakarta", "language": "id"})


async def _make(ai: Assistant, **fields: Any) -> dict[str, Any]:
    body = {"title": "Rapat", "day": SOON.isoformat(), "start_time": "14:00", **fields}
    return await ai.send("POST", "/events", body)


async def test_event_life_cycle_without_google(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await _zone(ai)
        made = await _make(ai, title=" Rapat tim ", place=" Aula ", remind_minutes=30)
        assert made == {
            "id": made["id"],
            "title": "Rapat tim",
            "day": SOON.isoformat(),
            "end_day": SOON.isoformat(),
            "start_time": "14:00",
            "end_time": "15:00",
            "place": "Aula",
            "note": None,
            "remind_minutes": 30,
            "repeat": None,
            "repeat_every": 1,
            "repeat_until": None,
            "sync": "local",
            "sync_error": None,
        }
        listed = await ai.get("/calendar/events", **_on(SOON))
        assert listed["connected"] is False and listed["warning"] is None
        [item] = listed["items"]
        assert (item["summary"], item["source"], item["event"]) == ("Rapat tim", "jarvis", made)
        assert datetime.fromisoformat(item["start"]) == datetime.combine(
            SOON, datetime.strptime("14:00", "%H:%M").time(), ZONE
        )
        [reminder] = (await ai.get("/reminders"))["items"]
        assert reminder["event_id"] == made["id"]
        assert reminder["title"] == "Rapat tim jam 14:00"
        assert datetime.fromisoformat(reminder["remind_at"]).astimezone(ZONE).hour == 13

        # A new start keeps the length, and moves the reminder.
        path = f"/events/{made['id']}"
        moved = await ai.send("PATCH", path, {"start_time": "23:30", "remind_minutes": 1440})
        next_day = (SOON + timedelta(days=1)).isoformat()
        assert (moved["end_day"], moved["end_time"]) == (next_day, "00:30")
        [reminder] = (await ai.get("/reminders"))["items"]
        assert reminder["title"] == "Rapat tim besok jam 23:30"
        # It is on both days.
        for day in (SOON, SOON + timedelta(days=1)):
            assert len((await ai.get("/calendar/events", **_on(day)))["items"]) == 1

        whole = await ai.send("PATCH", path, {"start_time": None, "end_day": SOON.isoformat()})
        assert (whole["start_time"], whole["end_time"]) == (None, None)
        assert (await ai.get("/calendar/events", **_on(SOON)))["items"][0]["all_day"] is True
        assert (await ai.get("/calendar/events", **_on(SOON + timedelta(days=1))))["items"] == []

        found = await ai.get("/search", q="aula")
        assert [hit["id"] for hit in found["events"]["items"]] == [made["id"]]

        denied = await ai.client.delete(f"/api/v1{path}", headers=ai.other_headers)
        assert denied.status_code == 404
        await ai.send("DELETE", path)
        assert (await ai.get("/reminders"))["items"] == []
        assert (await ai.get("/calendar/events", **_on(SOON)))["items"] == []


async def test_wrong_events_are_refused(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        for wrong in (
            {"title": "  "},
            {"start_time": "25:00"},
            {"end_time": "14:00"},
            {"end_day": (SOON - timedelta(days=1)).isoformat(), "end_time": "15:00"},
            {"start_time": None, "end_time": "15:00"},
            {"repeat": "weekly", "repeat_until": (SOON - timedelta(days=1)).isoformat()},
            {"repeat": "yearly"},
            {"end_day": (SOON + timedelta(days=99)).isoformat(), "end_time": "15:00"},
        ):
            body = {"title": "Rapat", "day": SOON.isoformat(), "start_time": "14:00", **wrong}
            refused = await ai.client.post("/api/v1/events", headers=ai.headers, json=body)
            assert refused.status_code == 422, wrong
        made = await _make(ai)
        refused = await ai.client.patch(
            f"/api/v1/events/{made['id']}", headers=ai.headers, json={"end_time": "14:00"}
        )
        assert refused.status_code == 422
        # One that ends past midnight.
        late = await _make(ai, start_time="22:00", end_time="01:00")
        assert late["end_day"] == (SOON + timedelta(days=1)).isoformat()


async def test_repeating_events_and_their_reminders(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await _zone(ai)
        until = SOON + timedelta(days=30)
        await _make(
            ai,
            title="Futsal",
            repeat="weekly",
            repeat_every=2,
            repeat_until=until.isoformat(),
            remind_minutes=60,
        )
        for days, count in ((0, 1), (7, 0), (14, 1), (28, 1), (42, 0)):
            listed = await ai.get("/calendar/events", **_on(SOON + timedelta(days=days)))
            assert len(listed["items"]) == count, days
        [reminder] = (await ai.get("/reminders"))["items"]
        rings = [
            datetime.fromisoformat(at).astimezone(ZONE) for at in reminder["next_occurrences"]
        ]
        assert [(at.date() - SOON).days for at in rings] == [0, 14, 28]
        assert {at.hour for at in rings} == {13}

        # One that began long ago rings before its next time. The last day of short months counts.
        await _make(
            ai,
            title="Gajian",
            day="2026-01-31",
            start_time="00:30",
            repeat="monthly",
            remind_minutes=60,
        )
        items = (await ai.get("/reminders"))["items"]
        [reminder] = [item for item in items if item["title"].startswith("Gajian")]
        for at in reminder["next_occurrences"]:
            start = datetime.fromisoformat(at).astimezone(ZONE) + timedelta(hours=1)
            assert (start + timedelta(days=1)).day == 1, start


@pytest.mark.parametrize(
    "fields",
    [
        {"day": date(2026, 1, 31), "repeat": "monthly", "start_time": "09:00"},
        {"day": date(2026, 1, 5), "repeat": "monthly", "repeat_every": 12},
        {"day": date(2026, 1, 5), "end_day": date(2026, 1, 7)},
        {
            "day": date(2026, 1, 5),
            "repeat": "weekly",
            "repeat_until": date(2026, 3, 1),
            "start_time": "09:00",
        },
        {"day": date(2026, 1, 5), "repeat": "daily", "repeat_until": date(2026, 3, 1)},
    ],
)
def test_google_gives_back_what_it_got(fields: dict[str, Any]) -> None:
    end = {"end_time": "10:30"} if "start_time" in fields else {}
    given = {"title": "Rapat", "end_day": fields["day"], "repeat_every": 1, **end, **fields}
    body = google_body(Event(**given), ZONE, "Asia/Jakarta")
    for side in ("start", "end"):
        if body[side]["dateTime"]:
            body[side]["dateTime"] += "+07:00"
    read = read_google(body, ZONE)
    assert read is not None
    assert {key: read[key] for key in given} == given


def test_rules_that_were_written_in_google() -> None:
    def read(rule: str) -> dict[str, Any] | None:
        start, end = {"date": "2026-01-05"}, {"date": "2026-01-06"}
        return read_google({"start": start, "end": end, "recurrence": [f"RRULE:{rule}"]}, ZONE)

    weekly = read("FREQ=WEEKLY;WKST=SU;COUNT=3;BYDAY=MO")
    assert weekly and (weekly["repeat"], weekly["repeat_until"]) == ("weekly", date(2026, 1, 19))
    yearly = read("FREQ=YEARLY")
    assert yearly and (yearly["repeat"], yearly["repeat_every"]) == ("monthly", 12)
    for other in ("FREQ=WEEKLY;BYDAY=MO,WE", "FREQ=MONTHLY;BYDAY=1MO", "FREQ=HOURLY"):
        assert read(other) is None, other


class FakeGoogle:
    """A calendar that keeps what it is sent, and can be out of reach."""

    def __init__(self) -> None:
        self.events: dict[str, dict[str, Any]] = {}
        self.calls: list[str] = []
        self.is_down = False
        self.refuses = False
        self._mark = 0

    def touch(self, event_id: str, **changes: Any) -> None:
        self._mark += 1
        self.events[event_id].update(changes, updated=f"mark-{self._mark}")

    def __call__(self, request: httpx.Request) -> httpx.Response:
        if self.is_down:
            raise httpx.ConnectError("no network", request=request)
        found = request.url.path.rpartition("/events")[2].strip("/")
        self.calls.append(request.method)
        if self.refuses and request.method != "GET":
            return httpx.Response(400, json={"error": {"message": "Bad title"}})
        if request.method == "POST":
            body = json.loads(request.content)
            if body["id"] in self.events:
                return httpx.Response(409, json={})
            self.events[body["id"]] = body
            self.touch(body["id"])
            return httpx.Response(200, json=body)
        if not found:
            items = [item for item in self.events.values() if item["status"] != "cancelled"]
            if "privateExtendedProperty" in request.url.params:
                items = [item for item in items if "extendedProperties" in item]
            return httpx.Response(200, json={"items": items})
        if found not in self.events:
            return httpx.Response(404, json={})
        if request.method == "PATCH":
            self.touch(found, **json.loads(request.content))
        if request.method == "DELETE":
            self.touch(found, status="cancelled")
            return httpx.Response(204)
        return httpx.Response(200, json=self.events[found])


async def test_events_go_to_google_and_come_back(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    google = FakeGoogle()
    monkeypatch.setattr(event_sync, "_PULL_EVERY_SECONDS", 0)
    async for client, app, cfg in _make_app_client(tmp_path / "sync.db"):
        headers, user_id = await _setup_owner(client)

        async def send(
            method: str, path: str, body: Any = None, client: Any = client, headers: Any = headers
        ) -> Any:
            sent = await client.request(method, f"/api/v1{path}", headers=headers, json=body)
            assert sent.is_success, sent.text
            return sent.json() if sent.content else None

        async def listed(
            day: date = SOON, client: Any = client, headers: Any = headers
        ) -> dict[str, Any]:
            found = await client.get("/api/v1/calendar/events", headers=headers, params=_on(day))
            assert found.status_code == 200, found.text
            return found.json()

        await send("PATCH", "/preferences", {"timezone": "Asia/Jakarta"})
        body = {"title": "Rapat", "day": SOON.isoformat(), "start_time": "14:00"}
        made = await send("POST", "/events", {**body, "remind_minutes": 10})
        copy_id = made["id"].replace("-", "")
        async with app.state.db_session_factory() as db:
            db.add(
                IntegrationConnection(
                    user_id=user_id,
                    provider="google_calendar",
                    auth_type="oauth2",
                    status="connected",
                    scopes_json=[],
                    encrypted_credentials=encrypt_secret(
                        json.dumps({"access_token": "token"}), cfg.jarvis_encryption_key
                    ),
                    expires_at=datetime.now(UTC) + timedelta(hours=1),
                )
            )
            await db.commit()
        _patch_httpx(monkeypatch, google)

        # Without a network it is there, and waits.
        google.is_down = True
        offline = await listed()
        assert offline["warning"] and offline["warning_code"] == "CALENDAR_UPSTREAM_UNAVAILABLE"
        assert [item["event"]["sync"] for item in offline["items"]] == ["waiting"]
        own = {**_on(SOON), "only_own": "true"}
        quick = await client.get("/api/v1/calendar/events", headers=headers, params=own)
        assert quick.json()["warning"] is None and quick.json()["total"] == 1

        # Back online it goes by itself, once.
        google.is_down = False
        google.events["other"] = {
            "id": "other",
            "status": "confirmed",
            "summary": "Dokter",
            "start": {"dateTime": f"{SOON}T08:00:00+07:00"},
            "end": {"dateTime": f"{SOON}T09:00:00+07:00"},
        }
        online = await listed()
        assert [(i["summary"], i["source"]) for i in online["items"]] == [
            ("Dokter", "google_calendar"),
            ("Rapat", "jarvis"),
        ]
        assert online["items"][1]["event"]["sync"] == "synced"
        assert google.events[copy_id]["start"]["dateTime"] == f"{SOON}T14:00:00"
        assert google.events[copy_id]["start"]["timeZone"] == "Asia/Jakarta"
        await listed()
        assert google.calls.count("POST") == 1 and "PATCH" not in google.calls

        # A change in Google is taken over, with the reminder.
        google.touch(
            copy_id,
            summary="Rapat besar",
            start={"dateTime": f"{SOON}T16:00:00+07:00"},
            end={"dateTime": f"{SOON}T17:00:00+07:00"},
        )
        [_, item] = (await listed())["items"]
        assert (item["event"]["title"], item["event"]["start_time"]) == ("Rapat besar", "16:00")
        reminders = await client.get("/api/v1/reminders", headers=headers)
        assert reminders.json()["items"][0]["title"] == "Rapat besar at 16:00"

        # A change here goes there, also one that was made while it was out of reach.
        google.is_down = True
        await send("PATCH", f"/events/{made['id']}", {"title": "Rapat kecil", "start_time": None})
        await listed()
        google.is_down = False
        await listed()
        assert google.events[copy_id]["summary"] == "Rapat kecil"
        assert google.events[copy_id]["start"]["date"] == SOON.isoformat()
        assert google.events[copy_id]["start"]["dateTime"] is None

        # One that Google refuses stays here, and tells why.
        google.refuses = True
        await send("PATCH", f"/events/{made['id']}", {"title": "Rapat aneh"})
        own = [i["event"] for i in (await listed())["items"] if i["event"]]
        assert [(e["title"], e["sync"], e["sync_error"]) for e in own] == [
            ("Rapat aneh", "refused", "Bad title")
        ]
        google.refuses = False
        await listed()
        assert google.events[copy_id]["summary"] == "Rapat aneh"

        # Another account knows nothing of it, so it is sent again rather than deleted here.
        copy = google.events.pop(copy_id)
        await listed()
        await listed()
        assert google.events[copy_id]["summary"] == copy["summary"]

        # Deleted while out of reach: gone here at once, and there later.
        second = await send("POST", "/events", {**body, "title": "Batal"})
        await listed()
        google.is_down = True
        await send("DELETE", f"/events/{second['id']}")
        google.is_down = False
        assert "Batal" not in [i["summary"] for i in (await listed())["items"]]
        assert google.events[second["id"].replace("-", "")]["status"] == "cancelled"
        async with app.state.db_session_factory() as db:
            assert (await db.scalars(select(DeletedEvent))).all() == []

        # Deleted there: gone here with its reminder.
        google.touch(copy_id, status="cancelled")
        assert [i["summary"] for i in (await listed())["items"]] == ["Dokter"]
        assert (await client.get("/api/v1/reminders", headers=headers)).json()["items"] == []

        # Without the account the events stay.
        await send("POST", "/events", body)
        await listed()
        await send("DELETE", "/integrations/google_calendar")
        left = await listed()
        assert [i["event"]["sync"] for i in left["items"]] == ["local"]


async def test_the_assistant_plans_events(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await _zone(ai)
        events = [
            {"title": "Rapat himpunan", "day": SOON.isoformat(), "start_time": "19:00"},
            {
                "title": "Futsal",
                "day": SOON.isoformat(),
                "start_time": "07:00",
                "repeat": "weekly",
                "remind_minutes": 30,
                "note": "",
            },
        ]
        made = await ai.runs("add_events", events=events)
        assert len((await ai.get("/calendar/events", **_on(SOON)))["items"]) == 2
        listed = await ai.call("list_calendar_events", **_on(SOON))
        [futsal, meeting] = listed.output["items"]
        assert (futsal["repeat"], futsal["remind_minutes"]) == ("weekly", 30)

        changed = await ai.runs("update_event", event="rapat himpunan", start_time="20:00")
        assert changed.payload["before"] == {"start_time": "19:00", "end_time": "20:00"}
        assert changed.payload["end_time"] == "21:00"
        await ai.undo(changed)
        event = await ai.get(f"/events/{meeting['event_id']}")
        assert (event["start_time"], event["end_time"]) == ("19:00", "20:00")

        assert "it is already so" in await ai.fails(
            "update_event", event=futsal["event_id"], repeat="weekly"
        )
        assert "No event fits" in await ai.fails("update_event", event="Renang", place="Kolam")
        assert "update_event" in await ai.fails(
            "delete_calendar_event", event_id=f"{futsal['event_id'].replace('-', '')}_20260101"
        )

        gone = await ai.approve(await ai.asks("delete_item", kind="event", item="Futsal"))
        assert (await ai.get("/reminders"))["items"] == []
        await ai.undo(gone)
        assert len((await ai.get("/reminders"))["items"]) == 1

        await ai.undo(made)
        assert (await ai.get("/calendar/events", **_on(SOON)))["items"] == []
        assert (await ai.get("/reminders"))["items"] == []


async def test_the_day_tells_of_events(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await _zone(ai)
        today = datetime.now(ZONE).date()
        await _make(ai, title="Seminar", day=today.isoformat(), start_time=None)
        day = await ai.get("/briefings/today")
        assert "Seminar" in json.dumps(day)
        conversation = await ai.send("POST", "/conversations", {"title": "x"})
        messages = await build_chat_messages(
            ai.db, ai.user_id, conversation["id"], user_message="Halo"
        )
        assert "Seminar" in messages[0]["content"]
