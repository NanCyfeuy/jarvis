from datetime import UTC, datetime
from pathlib import Path

import pytest
from httpx import AsyncClient
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.database import build_engine, build_session_factory
from app.services.briefing import get_or_generate_today_briefing
from app.services.context_builder import build_chat_messages
from app.services.tools import dispatch_tool_call
from tests.test_core_crud import _make_client, _register_user, _setup_owner

URL = "/api/v1/classes"
CALCULUS = {
    "course": "Calculus",
    "weekdays": [1],
    "start_time": "08:00",
    "end_time": "09:40",
}


async def _create(client: AsyncClient, headers: dict[str, str], **fields: object) -> list[dict]:
    resp = await client.post(URL, json={**CALCULUS, **fields}, headers=headers)
    assert resp.status_code == 201, resp.text
    return resp.json()["items"]


async def test_class_life_cycle(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "classes.db"):
        assert (await client.get(URL)).status_code == 401
        headers, _ = await _setup_owner(client)
        created = await _create(
            client,
            headers,
            course=" Calculus ",
            weekdays=[4, 1, 4],
            place=" Room 201 ",
            note=" ",
            remind_minutes=15,
            until="2027-01-31",
        )
        assert [item["weekday"] for item in created] == [1, 4]
        monday = created[0]
        assert monday == {
            "id": monday["id"],
            "course": "Calculus",
            "weekday": 1,
            "start_time": "08:00",
            "end_time": "09:40",
            "place": "Room 201",
            "note": None,
            "remind_minutes": 15,
            "since": None,
            "until": "2027-01-31",
            "semester_id": None,
            "follows_semester": False,
        }

        # An overlap is allowed.
        await _create(client, headers, course="Physics", start_time="07:30")
        listed = (await client.get(URL, headers=headers)).json()
        assert listed["timezone"] == "UTC"
        assert [(item["weekday"], item["course"]) for item in listed["items"]] == [
            (1, "Physics"),
            (1, "Calculus"),
            (4, "Calculus"),
        ]

        url = f"{URL}/{monday['id']}"
        changed = await client.patch(
            url,
            json={"weekday": 2, "end_time": "10:00", "course": None, "until": None, "place": ""},
            headers=headers,
        )
        assert changed.status_code == 200
        assert changed.json() == {
            **monday,
            "weekday": 2,
            "end_time": "10:00",
            "until": None,
            "place": None,
        }

        assert (await client.delete(url, headers=headers)).status_code == 204
        assert (await client.delete(url, headers=headers)).status_code == 404
        assert len((await client.get(URL, headers=headers)).json()["items"]) == 2


@pytest.mark.parametrize(
    "fields",
    [
        {"course": "  "},
        {"course": "x" * 101},
        {"weekdays": []},
        {"weekdays": [0]},
        {"weekdays": [8]},
        {"start_time": "8:00"},
        {"end_time": "24:00"},
        {"end_time": "08:00"},
        {"place": "x" * 101},
        {"remind_minutes": -1},
        {"remind_minutes": 181},
        {"until": "soon"},
    ],
)
async def test_class_input_is_checked(tmp_path: Path, fields: dict[str, object]) -> None:
    async for client, _ in _make_client(tmp_path / "classes.db"):
        headers, _ = await _setup_owner(client)
        resp = await client.post(URL, json={**CALCULUS, **fields}, headers=headers)
        assert resp.status_code == 422


async def test_a_changed_class_still_ends_after_it_starts(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "classes.db"):
        headers, _ = await _setup_owner(client)
        [item] = await _create(client, headers)
        resp = await client.patch(
            f"{URL}/{item['id']}", json={"start_time": "10:00"}, headers=headers
        )
        assert resp.status_code == 422
        assert resp.json()["error"]["code"] == "CLASS_END_BEFORE_START"


async def test_classes_of_another_user_stay_hidden(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "classes.db", allow_signup=True):
        headers, _ = await _setup_owner(client)
        other, _ = await _register_user(client, "two@example.com", "two")
        [item] = await _create(client, headers)
        url = f"{URL}/{item['id']}"
        assert (await client.get(URL, headers=other)).json()["items"] == []
        assert (await client.patch(url, json={"course": "x"}, headers=other)).status_code == 404
        assert (await client.delete(url, headers=other)).status_code == 404


SEMESTER = {"name": "Semester 6", "start_day": "2027-02-08", "end_day": "2027-06-18"}


async def test_a_semester_gives_its_classes_their_days_and_reminder(tmp_path: Path) -> None:
    async for client, settings in _make_client(tmp_path / "classes.db"):
        headers, user_id = await _setup_owner(client)
        resp = await client.post(
            "/api/v1/semesters", json={**SEMESTER, "remind_minutes": 30}, headers=headers
        )
        assert resp.status_code == 201, resp.text
        semester = resp.json()
        assert semester == {**SEMESTER, "id": semester["id"], "remind_minutes": 30}
        url = f"/api/v1/semesters/{semester['id']}"

        [item] = await _create(
            client, headers, semester_id=semester["id"], follows_semester=True, until="2026-01-01"
        )
        [own] = await _create(
            client, headers, course="Own", semester_id=semester["id"], remind_minutes=5
        )
        assert (item["since"], item["until"]) == ("2027-02-08", "2027-06-18")
        assert (item["remind_minutes"], own["remind_minutes"]) == (30, 5)

        changed = {**SEMESTER, "end_day": "2027-02-15", "remind_minutes": None}
        assert (await client.put(url, json=changed, headers=headers)).status_code == 200
        listed = (await client.get(URL, headers=headers)).json()
        assert [entry["id"] for entry in listed["semesters"]] == [semester["id"]]
        assert [entry["remind_minutes"] for entry in listed["items"]] == [None, 5]

        engine = build_engine(settings)
        try:
            async with build_session_factory(engine)() as db:
                # Mondays before, on the first and the last day, and after it.
                counts = [
                    len(await _listed(db, user_id, day=day))
                    for day in ("2027-02-01", "2027-02-08", "2027-02-15", "2027-02-22")
                ]
                assert counts == [0, 2, 2, 0]
        finally:
            await engine.dispose()

        # Without a semester a class has its own days again.
        free = await client.patch(
            f"{URL}/{own['id']}", json={"semester_id": None}, headers=headers
        )
        assert (free.json()["since"], free.json()["until"]) == (None, None)
        assert (await client.delete(url, headers=headers)).status_code == 204
        listed = (await client.get(URL, headers=headers)).json()
        assert listed["semesters"] == []
        assert [entry["course"] for entry in listed["items"]] == ["Own"]


@pytest.mark.parametrize(
    "fields",
    [
        {"name": "  "},
        {"end_day": "2027-02-08"},
        {"start_day": "soon"},
        {"remind_minutes": 181},
    ],
)
async def test_semester_input_is_checked(tmp_path: Path, fields: dict[str, object]) -> None:
    async for client, _ in _make_client(tmp_path / "classes.db"):
        headers, _ = await _setup_owner(client)
        resp = await client.post("/api/v1/semesters", json={**SEMESTER, **fields}, headers=headers)
        assert resp.status_code == 422


async def test_semesters_of_another_user_stay_hidden(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "classes.db", allow_signup=True):
        headers, _ = await _setup_owner(client)
        other, _ = await _register_user(client, "two@example.com", "two")
        made = await client.post("/api/v1/semesters", json=SEMESTER, headers=headers)
        semester_id = made.json()["id"]
        url = f"/api/v1/semesters/{semester_id}"
        assert (await client.get(URL, headers=other)).json()["semesters"] == []
        assert (await client.put(url, json=SEMESTER, headers=other)).status_code == 404
        assert (await client.delete(url, headers=other)).status_code == 404
        taken = await client.post(
            URL, json={**CALCULUS, "semester_id": semester_id}, headers=other
        )
        assert taken.status_code == 404
        assert taken.json()["error"]["code"] == "SEMESTER_NOT_FOUND"


async def _listed(db: AsyncSession, user_id: str, **arguments: object) -> list[str]:
    """The courses that the assistant gets."""
    result = await dispatch_tool_call(db, user_id, tool_name="list_classes", arguments=arguments)
    assert result.state == "completed"
    return [item["course"] for item in result.output["items"]]


async def test_assistant_and_briefing_know_the_classes_of_a_day(tmp_path: Path) -> None:
    async for client, settings in _make_client(tmp_path / "classes.db"):
        headers, user_id = await _setup_owner(client)
        await client.patch(
            "/api/v1/preferences",
            json={"timezone": "Asia/Makassar", "language": "en"},
            headers=headers,
        )
        await _create(client, headers, until="2026-12-28")
        await _create(client, headers, course="Every day", weekdays=[1, 2, 3, 4, 5, 6, 7])

        engine = build_engine(settings)
        try:
            async with build_session_factory(engine)() as db:
                assert len(await _listed(db, user_id)) == 8
                # A Monday on the last day of the term, and the Monday after it.
                assert await _listed(db, user_id, day="2026-12-28") == ["Calculus", "Every day"]
                assert await _listed(db, user_id, day="2027-01-04") == ["Every day"]
                assert await _listed(db, user_id, day="2026-12-29") == ["Every day"]
                failed = await dispatch_tool_call(
                    db, user_id, tool_name="list_classes", arguments={"day": "tomorrow"}
                )
                assert failed.state == "failed"

                # Monday 00:30 in Makassar is still Sunday in UTC.
                briefing = await get_or_generate_today_briefing(
                    db, user_id, settings, now_utc=datetime(2026, 12, 27, 16, 30, tzinfo=UTC)
                )
                assert "Classes today (2): 08:00 Calculus, 08:00 Every day" in briefing.highlights
                assert "2 class(es) today, starting at 08:00 with Calculus" in briefing.summary_text

                messages = await build_chat_messages(
                    db, user_id, "none", user_message="What classes do I have tomorrow?"
                )
                assert "- Today: Every day, 08:00 to 09:40" in messages[0]["content"]
                assert "- Tomorrow: Every day, 08:00 to 09:40" in messages[0]["content"]
        finally:
            await engine.dispose()
