import sqlite3
from contextlib import closing
from datetime import UTC, date, datetime, timedelta
from pathlib import Path

import pytest
from httpx import AsyncClient

from app.core.database import build_engine, build_session_factory
from app.services.habit import streaks
from app.services.tools import dispatch_tool_call
from tests.test_core_crud import _make_client, _register_user, _setup_owner
from tests.test_finance_wallet_budgets import _run_alembic

EVERY_DAY = [1, 2, 3, 4, 5, 6, 7]
MONDAY = date(2026, 12, 21)


def _days(*offsets: int) -> set[date]:
    return {MONDAY + timedelta(days=offset) for offset in offsets}


@pytest.mark.parametrize(
    ("done", "weekdays", "today", "expected"),
    [
        (set(), EVERY_DAY, 4, (0, 0)),
        (_days(0, 1, 2), EVERY_DAY, 2, (3, 3)),
        # Today is not over, so it does not end the run.
        (_days(0, 1, 2), EVERY_DAY, 3, (3, 3)),
        (_days(0, 1, 2), EVERY_DAY, 4, (0, 3)),
        (_days(0, 1, 3), EVERY_DAY, 3, (1, 2)),
        # Monday to Thursday: the days off between two weeks are no gap.
        (_days(0, 1, 2, 3, 7), [1, 2, 3, 4], 7, (5, 5)),
        (_days(0, 1, 2, 3), [1, 2, 3, 4], 6, (4, 4)),
        # A mark on a day off does not count.
        (_days(0, 5), [1], 6, (1, 1)),
    ],
)
def test_streaks(
    done: set[date], weekdays: list[int], today: int, expected: tuple[int, int]
) -> None:
    assert streaks(done, weekdays, MONDAY + timedelta(days=today)) == expected


async def _create(client: AsyncClient, headers: dict[str, str], **fields: object) -> dict:
    resp = await client.post("/api/v1/habits", json={"name": "Read", **fields}, headers=headers)
    assert resp.status_code == 201, resp.text
    return resp.json()


async def test_habit_life_cycle(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "habits.db"):
        assert (await client.get("/api/v1/habits")).status_code == 401
        headers, _ = await _setup_owner(client)
        habit = await _create(client, headers, name=" Read ", weekdays=[3, 1, 1], icon="book")
        assert habit["name"] == "Read"
        assert habit["weekdays"] == [1, 3]
        assert habit["share_with_ai"] is False
        assert habit["remind_time"] is None

        url = f"/api/v1/habits/{habit['id']}"
        changed = await client.patch(
            url, json={"weekdays": EVERY_DAY, "remind_time": "06:30"}, headers=headers
        )
        assert changed.json()["remind_time"] == "06:30"
        assert changed.json()["name"] == "Read"
        cleared = await client.patch(
            url, json={"remind_time": None, "name": None}, headers=headers
        )
        assert (cleared.json()["remind_time"], cleared.json()["name"]) == (None, "Read")

        listed = (await client.get("/api/v1/habits", headers=headers)).json()
        assert listed["timezone"] == "UTC"
        today = date.fromisoformat(listed["today"])
        yesterday = today - timedelta(days=1)
        for day in (yesterday, today, today):  # A second mark changes nothing.
            marked = await client.put(f"{url}/days/{day}", headers=headers)
            assert marked.status_code == 200
        assert marked.json()["current_streak"] == 2

        period = {"start": str(yesterday), "end": str(yesterday)}
        listed = (await client.get("/api/v1/habits", params=period, headers=headers)).json()
        assert listed["items"][0]["done_days"] == [str(yesterday)]
        assert listed["items"][0]["best_streak"] == 2

        future = await client.put(f"{url}/days/{today + timedelta(days=1)}", headers=headers)
        assert future.json()["error"]["code"] == "HABIT_DAY_IN_FUTURE"
        for _ in range(2):
            unmarked = await client.delete(f"{url}/days/{today}", headers=headers)
            assert unmarked.json()["current_streak"] == 1

        assert (await client.delete(url, headers=headers)).status_code == 204
        assert (await client.get("/api/v1/habits", headers=headers)).json()["items"] == []
        assert (await client.put(f"{url}/days/{today}", headers=headers)).status_code == 404


@pytest.mark.parametrize(
    "fields",
    [
        {"name": "  "},
        {"weekdays": []},
        {"weekdays": [0]},
        {"weekdays": [8]},
        {"remind_time": "24:00"},
    ],
)
async def test_habit_input_is_checked(tmp_path: Path, fields: dict[str, object]) -> None:
    async for client, _ in _make_client(tmp_path / "habits.db"):
        headers, _ = await _setup_owner(client)
        resp = await client.post("/api/v1/habits", json={"name": "Read", **fields}, headers=headers)
        assert resp.status_code == 422


async def test_habits_of_another_user_stay_hidden(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "habits.db", allow_signup=True):
        headers, _ = await _setup_owner(client)
        other, _ = await _register_user(client, "two@example.com", "two")
        habit = await _create(client, headers)
        url = f"/api/v1/habits/{habit['id']}"
        assert (await client.get("/api/v1/habits", headers=other)).json()["items"] == []
        assert (await client.patch(url, json={"name": "x"}, headers=other)).status_code == 404
        today = datetime.now(UTC).date()
        assert (await client.put(f"{url}/days/{today}", headers=other)).status_code == 404
        assert (await client.delete(url, headers=other)).status_code == 404


async def test_assistant_sees_and_marks_only_shared_habits(tmp_path: Path) -> None:
    async for client, settings in _make_client(tmp_path / "habits.db"):
        headers, user_id = await _setup_owner(client)
        private = await _create(client, headers, name="Private")
        shared = await _create(client, headers, name="Run", share_with_ai=True)

        engine = build_engine(settings)
        try:
            async with build_session_factory(engine)() as db:
                listed = await dispatch_tool_call(
                    db, user_id, tool_name="list_habits", arguments={}
                )
                assert [item["name"] for item in listed.output["items"]] == ["Run"]
                assert listed.output["not_shared"] == 1
                assert "Private" not in str(listed.output)

                refused = await dispatch_tool_call(
                    db, user_id, tool_name="mark_habit", arguments={"habit_id": private["id"]}
                )
                assert refused.state == "failed"

                marked = await dispatch_tool_call(
                    db, user_id, tool_name="mark_habit", arguments={"habit_id": shared["id"]}
                )
                assert marked.state == "completed"
                assert marked.proposal is not None
                assert marked.proposal.status == "executed"
        finally:
            await engine.dispose()

        def streak_of(listing: dict) -> dict[str, int]:
            return {item["name"]: item["current_streak"] for item in listing["items"]}

        listing = (await client.get("/api/v1/habits", headers=headers)).json()
        assert streak_of(listing) == {"Private": 0, "Run": 1}
        undone = await client.post(f"/api/v1/actions/{marked.proposal.id}/undo", headers=headers)
        assert undone.status_code == 200
        listing = (await client.get("/api/v1/habits", headers=headers)).json()
        assert streak_of(listing) == {"Private": 0, "Run": 0}


async def test_a_habit_keeps_its_own_colour(tmp_path: Path) -> None:
    async for client, settings in _make_client(tmp_path / "habits.db"):
        headers, user_id = await _setup_owner(client)
        habit = await _create(client, headers, icon="bike", color="red")
        url = f"/api/v1/habits/{habit['id']}"
        assert habit["color"] == "red"
        assert (await _create(client, headers, name="Plain"))["color"] is None
        bad = await client.post(
            "/api/v1/habits", json={"name": "Bad", "color": "#ff0000"}, headers=headers
        )
        assert bad.status_code == 422
        # Other changes leave it; null gives the colour of the symbol back.
        renamed = await client.patch(url, json={"name": "Ride"}, headers=headers)
        assert renamed.json()["color"] == "red"
        cleared = await client.patch(url, json={"color": None}, headers=headers)
        assert cleared.json()["color"] is None

        engine = build_engine(settings)
        try:
            async with build_session_factory(engine)() as db:
                for arguments in (
                    {"name": "Swim", "icon": "swim", "color": "cyan"},
                    {"name": "Odd", "icon": "unicorn", "color": "plaid"},
                    {"name": "Mix", "color": "custom:210:80"},
                ):
                    made = await dispatch_tool_call(
                        db, user_id, tool_name="create_habit", arguments=arguments
                    )
                    assert made.proposal is not None, made
        finally:
            await engine.dispose()

        listing = (await client.get("/api/v1/habits", headers=headers)).json()
        looks = {item["name"]: (item["icon"], item["color"]) for item in listing["items"]}
        assert looks["Swim"] == ("swim", "cyan")
        assert looks["Odd"] == ("check", None)
        assert looks["Mix"] == ("check", "custom:210:80")


@pytest.mark.parametrize(
    ("color", "status"),
    [
        *((name, 201) for name in ("pink", "yellow", "lime", "teal", "indigo", "brown")),
        ("custom:0:0", 201),
        ("custom:360:100", 201),
        ("custom:361:0", 422),
        ("custom:0:101", 422),
        ("custom:-1:5", 422),
        ("custom:10", 422),
        ("custom:1:2:3", 422),
        ("Custom:1:2", 422),
        ("plaid", 422),
        ("", 422),
    ],
)
async def test_which_colours_a_habit_takes(tmp_path: Path, color: str, status: int) -> None:
    async for client, _ in _make_client(tmp_path / "habits.db"):
        headers, _ = await _setup_owner(client)
        resp = await client.post(
            "/api/v1/habits", json={"name": "Read", "color": color}, headers=headers
        )
        assert resp.status_code == status, resp.text


def test_the_migration_adds_the_colour_and_takes_it_back(tmp_path: Path) -> None:
    path = tmp_path / "migration.db"

    def columns(*args: str) -> set[str]:
        result = _run_alembic(path, *args)
        assert result.returncode == 0, result.stderr
        with closing(sqlite3.connect(path)) as db:
            return {row[1] for row in db.execute("PRAGMA table_info(habits)")}

    assert "color" in columns("upgrade", "head")
    assert "color" not in columns("downgrade", "0028")
    assert "color" in columns("upgrade", "head")
