import sqlite3
from datetime import date, timedelta
from pathlib import Path

import pytest
from httpx import AsyncClient

from tests.test_core_crud import _make_client, _register_user, _setup_owner
from tests.test_finance_wallet_budgets import _run_alembic

PUSH_UP = {"name": "Push-up", "muscles": ["chest"], "target": {"sets": 3, "min": 8, "max": 12}}
PLANK = {
    "name": "Plank",
    "muscles": ["core"],
    "unit": "seconds",
    "target": {"sets": 3, "min": 45, "max": 60},
}


async def _send(
    client: AsyncClient,
    headers: dict[str, str],
    call: str,
    body: object = None,
    status: int = 200,
) -> dict:
    method, path = call.split(" ")
    resp = await client.request(method, f"/api/v1{path}", json=body, headers=headers)
    assert resp.status_code == status, resp.text
    return resp.json() if resp.content else {}


async def _today(client: AsyncClient, headers: dict[str, str]) -> date:
    return date.fromisoformat((await _send(client, headers, "GET /workouts"))["today"])


async def test_workouts_share_exercises_with_their_own_targets(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "workouts.db"):
        assert (await client.get("/api/v1/workouts")).status_code == 401
        headers, _ = await _setup_owner(client)
        push_up = await _send(client, headers, "POST /exercises", PUSH_UP, 201)
        plank = await _send(client, headers, "POST /exercises", PLANK, 201)
        assert push_up["target"] == {"sets": 3, "min": 8, "max": 12}
        assert (push_up["unit"], push_up["per_side"], push_up["note"]) == ("reps", False, None)

        own = {"sets": 4, "min": 10, "max": None}
        push = await _send(
            client,
            headers,
            "POST /workouts",
            {
                "name": " Push ",
                "weekdays": [5, 1, 1],
                "remind_time": "17:00",
                "exercises": [
                    {"exercise_id": plank["id"]},
                    {"exercise_id": push_up["id"], "target": own},
                ],
            },
            201,
        )
        assert (push["name"], push["weekdays"], push["remind_time"]) == ("Push", [1, 5], "17:00")
        assert push["exercises"] == [
            {"exercise_id": plank["id"], "target": None},
            {"exercise_id": push_up["id"], "target": own},
        ]
        free = await _send(client, headers, "POST /workouts", {"name": "Travel"}, 201)
        assert (free["weekdays"], free["exercises"]) == ([], [])

        changed = await _send(
            client,
            headers,
            f"PATCH /workouts/{push['id']}",
            {"remind_time": None, "exercises": [{"exercise_id": push_up["id"]}]},
        )
        assert (changed["name"], changed["remind_time"]) == ("Push", None)
        assert changed["exercises"] == [{"exercise_id": push_up["id"], "target": None}]

        ordered = await _send(
            client, headers, "PUT /workouts/order", {"ids": [free["id"]]}
        )
        assert [item["name"] for item in ordered["items"]] == ["Travel", "Push"]

        renamed = await _send(
            client,
            headers,
            f"PATCH /exercises/{push_up['id']}",
            {"name": "Knee push-up", "target": {"sets": 2, "min": 5}, "note": "Slowly"},
        )
        assert renamed["target"] == {"sets": 2, "min": 5, "max": None}
        assert (renamed["muscles"], renamed["note"]) == (["chest"], "Slowly")

        await _send(client, headers, f"DELETE /exercises/{push_up['id']}", status=204)
        listed = await _send(client, headers, "GET /workouts")
        assert listed["items"][1]["exercises"] == []
        assert listed["timezone"] == "UTC"


async def test_a_session_replaces_the_one_of_the_same_day(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "workouts.db"):
        headers, _ = await _setup_owner(client)
        push_up = await _send(client, headers, "POST /exercises", PUSH_UP, 201)
        plank = await _send(client, headers, "POST /exercises", PLANK, 201)
        push = await _send(client, headers, "POST /workouts", {"name": "Push"}, 201)
        today = await _today(client, headers)
        yesterday = today - timedelta(days=1)

        def session(
            day: date, *entries: dict, workout_id: str = push["id"], **fields: object
        ) -> dict:
            return {"workout_id": workout_id, "day": str(day), "entries": [*entries], **fields}

        def done(exercise: dict, sets: int, amount: int, **fields: object) -> dict:
            return {"exercise_id": exercise["id"], "sets": sets, "amount": amount, **fields}

        put = "PUT /workout-sessions"
        first = await _send(client, headers, put, session(yesterday, done(push_up, 3, 8)))
        await _send(client, headers, put, session(today, done(push_up, 1, 1)))
        for _ in range(2):  # Sending it again changes nothing.
            second = await _send(
                client,
                headers,
                put,
                session(
                    today,
                    done(plank, 3, 45, note="hard"),
                    done(push_up, 3, 10),
                    note=" Good ",
                ),
            )
        assert second["note"] == "Good"
        assert [
            (entry["name"], entry["unit"], entry["sets"], entry["amount"], entry["note"])
            for entry in second["entries"]
        ] == [("Plank", "seconds", 3, 45, "hard"), ("Push-up", "reps", 3, 10, None)]

        listed = await _send(client, headers, "GET /workout-sessions")
        assert [item["id"] for item in listed["items"]] == [second["id"], first["id"]]
        limited = await _send(client, headers, "GET /workout-sessions?limit=1")
        assert (len(limited["items"]), limited["total"]) == (1, 2)
        period = await _send(
            client, headers, f"GET /workout-sessions?start={yesterday}&end={yesterday}"
        )
        assert [item["id"] for item in period["items"]] == [first["id"]]

        exercises = (await _send(client, headers, "GET /exercises"))["items"]
        last = next(item for item in exercises if item["name"] == "Push-up")["last_result"]
        assert (last["day"], last["sets"], last["amount"]) == (str(today), 3, 10)
        results = await _send(client, headers, f"GET /exercises/{push_up['id']}/results")
        assert [item["amount"] for item in results["items"]] == [10, 8]
        assert results["items"][0]["workout_name"] == "Push"

        # Moving a session to a day takes the place of what was there.
        moved = await _send(
            client,
            headers,
            put,
            session(yesterday, done(push_up, 4, 11), moved_from=str(today)),
        )
        assert moved["id"] == second["id"]
        listed = await _send(client, headers, "GET /workout-sessions")
        assert [(item["id"], item["day"]) for item in listed["items"]] == [
            (moved["id"], str(yesterday))
        ]

        future = await client.put(
            "/api/v1/workout-sessions",
            json=session(today + timedelta(days=1), done(push_up, 3, 8)),
            headers=headers,
        )
        assert future.json()["error"]["code"] == "WORKOUT_DAY_IN_FUTURE"
        await _send(client, headers, f"DELETE /workout-sessions/{moved['id']}", status=204)
        await _send(client, headers, f"DELETE /workout-sessions/{moved['id']}", status=404)


async def test_history_outlives_workouts_and_exercises(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "workouts.db"):
        headers, _ = await _setup_owner(client)
        plank = await _send(client, headers, "POST /exercises", PLANK, 201)
        core = await _send(client, headers, "POST /workouts", {"name": "Core"}, 201)
        today = await _today(client, headers)
        body = {
            "workout_id": core["id"],
            "day": str(today),
            "entries": [{"exercise_id": plank["id"], "sets": 3, "amount": 50}],
        }
        await _send(client, headers, "PUT /workout-sessions", body)
        # A corrected name is corrected in the history too.
        await _send(client, headers, f"PATCH /workouts/{core['id']}", {"name": "Abs"})
        await _send(client, headers, f"PATCH /exercises/{plank['id']}", {"name": "Low plank"})
        await _send(client, headers, f"DELETE /exercises/{plank['id']}", status=204)

        listed = await _send(client, headers, "GET /workout-sessions")
        entry = listed["items"][0]["entries"][0]
        assert entry == {
            "exercise_id": None,
            "name": "Low plank",
            "unit": "seconds",
            "per_side": False,
            "sets": 3,
            "amount": 50,
            "note": None,
            "set_results": _sets((50, None), (50, None), (50, None)),
            "record_set": None,
            "best_before": None,
            "previous": None,
        }
        # An entry without its exercise can be stored again.
        await _send(client, headers, "PUT /workout-sessions", {**body, "entries": [entry]})
        await _send(client, headers, f"DELETE /workouts/{core['id']}", status=204)

        kept = (await _send(client, headers, "GET /workout-sessions"))["items"][0]
        assert (kept["workout_id"], kept["workout_name"]) == (None, "Abs")
        assert kept["entries"] == [entry]


async def test_a_plan_adds_workouts_and_uses_known_exercises(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "workouts.db"):
        headers, _ = await _setup_owner(client)
        known = await _send(client, headers, "POST /exercises", PUSH_UP, 201)
        plan = {
            "exercises": [{**PUSH_UP, "name": "push-up"}, PLANK],
            "workouts": [
                {
                    "name": "Push",
                    "weekdays": [1],
                    "exercises": [{"exercise": 1}, {"exercise": 0}],
                },
                {
                    "name": "Upper",
                    "weekdays": [5],
                    "exercises": [{"exercise": 0, "target": {"sets": 3, "min": 10}}],
                },
            ],
        }
        added = await _send(client, headers, "POST /workouts/plan", plan, 201)
        assert [item["name"] for item in added["items"]] == ["Push", "Upper"]
        exercises = (await _send(client, headers, "GET /exercises"))["items"]
        assert [item["name"] for item in exercises] == ["Plank", "Push-up"]
        assert added["items"][0]["exercises"][1]["exercise_id"] == known["id"]
        assert added["items"][1]["exercises"][0]["target"]["min"] == 10

        plan["workouts"][0]["exercises"] = [{"exercise": 2}]
        await _send(client, headers, "POST /workouts/plan", plan, 422)


@pytest.mark.parametrize(
    ("call", "body"),
    [
        ("POST /exercises", {**PUSH_UP, "name": "  "}),
        ("POST /exercises", {**PUSH_UP, "name": "x" * 101}),
        ("POST /exercises", {**PUSH_UP, "muscles": ["wings"]}),
        ("POST /exercises", {**PUSH_UP, "unit": "km"}),
        ("POST /exercises", {**PUSH_UP, "note": "x" * 1001}),
        ("POST /exercises", {**PUSH_UP, "target": {"sets": 0, "min": 8}}),
        ("POST /exercises", {**PUSH_UP, "target": {"sets": 3, "min": 8, "max": 7}}),
        ("POST /workouts", {"name": "x" * 61}),
        ("POST /workouts", {"name": "Push", "weekdays": [8]}),
        ("POST /workouts", {"name": "Push", "remind_time": "7:00"}),
        ("POST /workouts", {"name": "Push", "exercises": [{"exercise_id": "a"}] * 2}),
        ("PUT /workout-sessions", {"workout_id": "a", "day": "2026-12-01", "entries": []}),
        (
            "PUT /workout-sessions",
            {"workout_id": "a", "day": "2026-12-01", "entries": [{"sets": 3, "amount": 8}]},
        ),
    ],
)
async def test_workout_input_is_checked(tmp_path: Path, call: str, body: dict) -> None:
    async for client, _ in _make_client(tmp_path / "workouts.db"):
        headers, _ = await _setup_owner(client)
        await _send(client, headers, call, body, 422)


async def test_workouts_of_another_user_stay_hidden(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "workouts.db", allow_signup=True):
        headers, _ = await _setup_owner(client)
        other, _ = await _register_user(client, "two@example.com", "two")
        exercise = await _send(client, headers, "POST /exercises", PUSH_UP, 201)
        workout = await _send(client, headers, "POST /workouts", {"name": "Push"}, 201)
        mine = await _send(client, other, "POST /workouts", {"name": "Mine"}, 201)
        today = str(await _today(client, headers))
        entries = [{"exercise_id": exercise["id"], "sets": 3, "amount": 8}]
        session = await _send(
            client,
            headers,
            "PUT /workout-sessions",
            {"workout_id": workout["id"], "day": today, "entries": entries},
        )

        assert (await _send(client, other, "GET /exercises"))["items"] == []
        assert (await _send(client, other, "GET /workout-sessions"))["total"] == 0
        for call, body in [
            (f"PATCH /exercises/{exercise['id']}", {"name": "x"}),
            (f"DELETE /exercises/{exercise['id']}", None),
            (f"GET /exercises/{exercise['id']}/results", None),
            (f"PATCH /workouts/{workout['id']}", {"name": "x"}),
            (f"DELETE /workouts/{workout['id']}", None),
            ("PUT /workouts/order", {"ids": [workout["id"]]}),
            (f"PATCH /workouts/{mine['id']}", {"exercises": [{"exercise_id": exercise["id"]}]}),
            (
                "PUT /workout-sessions",
                {"workout_id": workout["id"], "day": today, "entries": entries},
            ),
            ("PUT /workout-sessions", {"workout_id": mine["id"], "day": today, "entries": entries}),
            (f"DELETE /workout-sessions/{session['id']}", None),
        ]:
            await _send(client, other, call, body, 404)


async def test_the_rest_of_an_exercise_is_kept_for_a_client_that_does_not_know_it(
    tmp_path: Path,
) -> None:
    async for client, _ in _make_client(tmp_path / "workouts.db"):
        headers, _ = await _setup_owner(client)
        body = {"name": "Squat", "target": {"sets": 3, "min": 10}, "rest_seconds": 120}
        squat = await _send(client, headers, "POST /exercises", body, 201)
        assert squat["rest_seconds"] == 120
        path = f"/exercises/{squat['id']}"
        changed = await _send(client, headers, f"PATCH {path}", {"name": "Deep squat"})
        assert changed["rest_seconds"] == 120
        changed = await _send(client, headers, f"PATCH {path}", {"rest_seconds": 0})
        assert changed["rest_seconds"] == 0
        changed = await _send(client, headers, f"PATCH {path}", {"rest_seconds": None})
        assert changed["rest_seconds"] is None
        for seconds in (-1, 901):
            wrong = {"rest_seconds": seconds}
            await _send(client, headers, f"PATCH {path}", wrong, 422)
            await _send(client, headers, "POST /exercises", {**body, **wrong}, 422)


def test_migration_0030_adds_the_rest_and_takes_it_back(tmp_path: Path) -> None:
    path = tmp_path / "migration.db"

    def run(*args: str) -> None:
        result = _run_alembic(path, *args)
        assert result.returncode == 0, result.stderr

    def columns() -> set[str]:
        db = sqlite3.connect(path)
        try:
            return {row[1] for row in db.execute("PRAGMA table_info(exercises)")}
        finally:
            db.close()

    run("upgrade", "0030")
    assert "rest_seconds" in columns()
    run("downgrade", "0029")
    assert "rest_seconds" not in columns()
    run("upgrade", "head")
    assert "rest_seconds" in columns()


async def test_warm_up_and_cool_down_are_kept_and_told_apart_from_the_sets(
    tmp_path: Path,
) -> None:
    async for client, _ in _make_client(tmp_path / "workouts.db"):
        headers, _ = await _setup_owner(client)
        move = {"name": "Arm circles", "seconds": 30, "per_side": True, "note": None}
        body = {"name": "Push", "warm_up": [move], "cool_down": []}
        push = await _send(client, headers, "POST /workouts", body, 201)
        assert (push["warm_up"], push["cool_down"]) == ([move], None)
        path = f"PATCH /workouts/{push['id']}"
        changed = await _send(client, headers, path, {"name": "Upper"})
        assert changed["warm_up"] == [move]
        changed = await _send(client, headers, path, {"warm_up": [], "cool_down": [move]})
        assert (changed["warm_up"], changed["cool_down"]) == (None, [move])
        for wrong in ([{**move, "seconds": 4}], [{**move, "seconds": 601}], [move] * 13):
            await _send(client, headers, path, {"warm_up": wrong}, 422)

        squat = await _send(client, headers, "POST /exercises", PUSH_UP, 201)
        session = {
            "workout_id": push["id"],
            "day": str(await _today(client, headers)),
            "entries": [{"exercise_id": squat["id"], "sets": 1, "amount": 8}],
        }
        put = "PUT /workout-sessions"
        stored = await _send(client, headers, put, session)
        assert (stored["warm_up_done"], stored["cool_down_done"]) == (False, False)
        stored = await _send(client, headers, put, {**session, "warm_up_done": True})
        # A client that does not know them keeps them.
        stored = await _send(client, headers, put, session)
        assert (stored["warm_up_done"], len(stored["entries"])) == (True, 1)

        plan = {
            "exercises": [PLANK],
            "workouts": [{"name": "Core", "exercises": [{"exercise": 0}], "cool_down": [move]}],
        }
        added = await _send(client, headers, "POST /workouts/plan", plan, 201)
        assert added["items"][-1]["cool_down"] == [move]


def test_migration_0031_adds_the_warm_up_and_takes_it_back(tmp_path: Path) -> None:
    path = tmp_path / "migration.db"

    def run(*args: str) -> None:
        result = _run_alembic(path, *args)
        assert result.returncode == 0, result.stderr

    def columns(table: str) -> set[str]:
        db = sqlite3.connect(path)
        try:
            return {row[1] for row in db.execute(f"PRAGMA table_info({table})")}
        finally:
            db.close()

    run("upgrade", "0031")
    assert {"warm_up", "cool_down"} <= columns("workouts")
    assert {"warm_up_done", "cool_down_done"} <= columns("workout_sessions")
    run("downgrade", "0030")
    assert "warm_up" not in columns("workouts")
    assert "warm_up_done" not in columns("workout_sessions")
    run("upgrade", "head")
    assert "cool_down" in columns("workouts")


def _sets(*pairs: tuple[int, int | None]) -> list[dict[str, int | None]]:
    return [{"amount": amount, "load_g": load_g} for amount, load_g in pairs]


async def test_sets_records_and_the_last_time(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "workouts.db"):
        headers, _ = await _setup_owner(client)
        squat = await _send(
            client, headers, "POST /exercises", {**PUSH_UP, "name": "Squat", "load": "weight"}, 201  # noqa: B023
        )
        dip = await _send(
            client, headers, "POST /exercises", {**PUSH_UP, "name": "Dip", "load": "added"}, 201  # noqa: B023
        )
        push_up = await _send(client, headers, "POST /exercises", PUSH_UP, 201)
        assert (squat["load"], push_up["load"], squat["best"]) == ("weight", "body", None)
        day = await _send(client, headers, "POST /workouts", {"name": "Legs"}, 201)
        today = await _today(client, headers)
        put = "PUT /workout-sessions"

        async def train(ago: int, *entries: tuple[dict, dict], **fields: object) -> dict:
            body = {
                "workout_id": day["id"],  # noqa: B023
                "day": str(today - timedelta(days=ago)),  # noqa: B023
                "entries": [{"exercise_id": item["id"], **rest} for item, rest in entries],
                **fields,
            }
            return await _send(client, headers, put, body)  # noqa: B023

        first = await train(
            2,
            (squat, {"set_results": _sets((10, 40000), (8, 40000))}),
            (dip, {"set_results": _sets((6, None))}),
            (push_up, {"sets": 3, "amount": 10}),
        )
        entry = first["entries"][0]
        assert (entry["sets"], entry["amount"], entry["record_set"]) == (2, 8, None)
        assert entry["previous"] is None and first["duration_seconds"] is None
        assert first["entries"][2]["set_results"] == _sets((10, None), (10, None), (10, None))

        # The same load with more repetitions, added load, and a tie that is no record.
        second = await train(
            1,
            (squat, {"set_results": _sets((10, 40000), (11, 40000), (20, None))}),
            (dip, {"set_results": _sets((4, 2500))}),
            (push_up, {"set_results": _sets((10, None))}),
            duration_seconds=1800,
        )
        assert [item["record_set"] for item in second["entries"]] == [1, 0, None]
        assert second["entries"][0]["best_before"]["amount"] == 10
        assert second["entries"][0]["previous"]["set_results"] == _sets((10, 40000), (8, 40000))

        third = await train(0, (squat, {"set_results": _sets((1, 42500), (12, 40000))}))
        assert third["entries"][0]["record_set"] == 0
        library = (await _send(client, headers, "GET /exercises"))["items"]
        best = {item["name"]: item["best"] for item in library}
        assert (best["Squat"]["load_g"], best["Squat"]["amount"]) == (42500, 1)
        assert (best["Dip"]["load_g"], best["Push-up"]["amount"]) == (2500, 10)
        assert best["Push-up"]["day"] == str(today - timedelta(days=2))
        results = await _send(client, headers, f"GET /exercises/{squat['id']}/results")
        assert results["items"][0]["set_results"] == _sets((1, 42500), (12, 40000))


async def test_a_client_that_knows_no_sets_keeps_them(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "workouts.db"):
        headers, _ = await _setup_owner(client)
        body = {**PUSH_UP, "load": "weight"}
        bench = await _send(client, headers, "POST /exercises", body, 201)
        path = f"PATCH /exercises/{bench['id']}"
        assert (await _send(client, headers, path, {"name": "Bench"}))["load"] == "weight"
        day = await _send(client, headers, "POST /workouts", {"name": "Push"}, 201)
        base = {"workout_id": day["id"], "day": str(await _today(client, headers))}

        async def save(entry: dict, **fields: object) -> dict:
            entries = [{"exercise_id": bench["id"], **entry}]  # noqa: B023
            return await _send(
                client, headers, "PUT /workout-sessions", {**base, **fields, "entries": entries}  # noqa: B023
            )

        sets = _sets((10, 40000), (8, 42500))
        await save({"set_results": sets}, duration_seconds=600)
        kept = await save({"sets": 2, "amount": 8})
        assert kept["duration_seconds"] == 600
        assert kept["entries"][0]["set_results"] == sets
        changed = await save({"sets": 3, "amount": 9})
        assert changed["entries"][0]["set_results"] == _sets((9, 40000), (9, 42500), (9, 42500))
        cleared = await save({"sets": 1, "amount": 9, "set_results": None}, duration_seconds=None)
        assert cleared["duration_seconds"] is None
        assert cleared["entries"][0]["set_results"] == _sets((9, None))

        for entry, fields in [
            ({"set_results": []}, {}),
            ({"set_results": _sets((1, None)) * 51}, {}),
            ({"set_results": _sets((0, None))}, {}),
            ({"set_results": _sets((1, 750))}, {}),
            ({"set_results": _sets((1, 500500))}, {}),
            ({"sets": 3}, {}),
            ({"sets": 1, "amount": 1}, {"duration_seconds": 86401}),
        ]:
            wrong = {**base, **fields, "entries": [{"exercise_id": bench["id"], **entry}]}  # noqa: B023
            await _send(client, headers, "PUT /workout-sessions", wrong, 422)  # noqa: B023
        await _send(client, headers, path, {"load": "kg"}, 422)


def test_migration_0032_keeps_old_trainings(tmp_path: Path) -> None:
    path = tmp_path / "migration.db"

    def run(*args: str) -> None:
        result = _run_alembic(path, *args)
        assert result.returncode == 0, result.stderr

    def query(sql: str) -> list[tuple]:
        db = sqlite3.connect(path)
        try:
            rows = db.execute(sql).fetchall()
            db.commit()
            return rows
        finally:
            db.close()

    run("upgrade", "0030")
    query(
        "INSERT INTO workout_entries "
        "(id, session_id, name, unit, per_side, position, sets, amount) "
        "VALUES ('e', 's', 'Push-up', 'reps', 0, 0, 3, 10)"
    )
    run("upgrade", "0032")
    assert query("SELECT sets, amount, set_results FROM workout_entries") == [(3, 10, None)]
    run("downgrade", "0030")
    assert query("SELECT sets, amount FROM workout_entries") == [(3, 10)]
    run("upgrade", "head")
