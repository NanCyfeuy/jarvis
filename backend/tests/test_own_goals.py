"""Goals that the user makes: counting, the day they were reached, the API and the assistant."""

from datetime import UTC, date, datetime, timedelta
from pathlib import Path
from typing import Any

from sqlalchemy import delete

from app.models.habit import HabitCheck
from app.models.journal import JournalEntry
from app.models.productivity import Task
from app.models.workout import WorkoutSession
from tests.assistant import Assistant, assistant
from tests.test_achievements import _focus, _habit, _task

GOALS = "/achievements/goals"


def _today() -> date:
    return datetime.now(UTC).date()


def _noon(days: int = 0) -> datetime:
    return datetime.combine(_today() + timedelta(days=days), datetime.min.time(), UTC)


async def _make(ai: Assistant, name: str, kind: str, target: int, **more: Any) -> Any:
    return await ai.send("POST", GOALS, {"name": name, "kind": kind, "target": target, **more})


async def _goals(ai: Assistant) -> dict[str, Any]:
    return {goal["name"]: goal for goal in (await ai.get("/achievements"))["goals"]}


async def test_each_kind_counts_from_its_start_until_its_deadline(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        user = ai.user_id
        habit = await _habit(
            ai.db, user, *(_today() - timedelta(days=days) for days in (5, 3, 2, 1))
        )
        ai.db.add_all(
            [
                _task(user, None, _noon(), project_tag="Math"),
                _task(user, None, _noon(), project_tag="math"),
                _task(user, None, _noon(-3)),
                _focus(user, 90, _noon(-2), course="Math"),
                _focus(user, 60, _noon(-2)),
                WorkoutSession(user_id=user, workout_name="W", day=_today() - timedelta(days=40)),
                WorkoutSession(user_id=user, workout_name="W", day=_today()),
                JournalEntry(user_id=user, day=_today(), mood=3),
            ]
        )
        await ai.db.commit()
        await _make(ai, "math", "tasks", 2, category="Math")
        await _make(ai, "all tasks", "tasks", 9, from_beginning=True)
        await _make(ai, "new tasks", "tasks", 9)
        await _make(ai, "workouts", "workouts", 5)
        await _make(ai, "ever", "workouts", 2, from_beginning=True)
        await _make(
            ai,
            "hours",
            "focus_hours",
            5,
            category="Math",
            from_beginning=True,
        )
        await _make(
            ai,
            "old hours",
            "focus_hours",
            5,
            from_beginning=True,
            deadline=str(_today() - timedelta(days=1)),
        )
        await _make(ai, "pages", "journal_days", 1)
        await _make(ai, "days", "habit_days", 9, habit_id=habit.id, from_beginning=True)
        await _make(ai, "streak", "habit_streak", 3, habit_id=habit.id, from_beginning=True)

        goals = await _goals(ai)
        assert {name: goal["progress"] for name, goal in goals.items()} == {
            "math": 2,
            "all tasks": 3,
            "new tasks": 2,
            "workouts": 1,
            "ever": 2,
            "hours": 1,
            "old hours": 2,
            "pages": 1,
            "days": 4,
            "streak": 3,
        }
        assert goals["math"]["reached_on"] == str(_today())
        assert goals["streak"]["reached_on"] == str(_today() - timedelta(days=1))
        assert goals["days"]["reached_on"] is None
        # Own goals are worth no points.
        before = (await ai.get("/achievements"))["points"]
        await _make(ai, "more", "journal_days", 1)
        assert (await ai.get("/achievements"))["points"] == before

        # What was reached stays, and the habit leaves its last name behind.
        await ai.db.execute(delete(Task))
        await ai.db.execute(delete(HabitCheck))
        await ai.db.commit()
        await ai.send("PATCH", f"/habits/{habit.id}", {"name": "Read more"})
        await ai.send("DELETE", f"/habits/{habit.id}")
        goals = await _goals(ai)
        assert goals["math"]["progress"] == 0 and goals["math"]["reached_on"] == str(_today())
        assert goals["days"]["habit_deleted"] and goals["days"]["habit_name"] == "Read more"
        # It can still be renamed, and a higher number counts anew.
        path = f"{GOALS}/{goals['math']['id']}"
        assert (await ai.send("PATCH", path, {"name": "Maths"}))["reached_on"] == str(_today())
        assert (await ai.send("PATCH", path, {"target": 3}))["reached_on"] is None
        days = await ai.send("PATCH", f"{GOALS}/{goals['days']['id']}", {"name": "Reading"})
        assert days["habit_name"] == "Read more"


async def test_only_the_owner_and_at_most_thirty(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        goal = await _make(ai, "  Read  ", "journal_days", 3)
        assert goal["name"] == "Read" and goal["start_date"] == str(_today())
        path = f"/api/v1{GOALS}/{goal['id']}"
        for method in ("PATCH", "DELETE"):
            sent = await ai.client.request(method, path, headers=ai.other_headers, json={})
            assert sent.status_code == 404
        for body in (
            {"name": "x" * 61, "kind": "tasks", "target": 1},
            {"name": "x", "kind": "tasks", "target": 0},
            {"name": "x", "kind": "habit_days", "target": 1},
            {"name": "x", "kind": "tasks", "target": 1, "deadline": "2000-01-01"},
        ):
            sent = await ai.client.post(f"/api/v1{GOALS}", headers=ai.headers, json=body)
            assert sent.status_code in (400, 422), body
        for number in range(29):
            await _make(ai, f"g{number}", "tasks", 1)
        body = {"name": "one more", "kind": "tasks", "target": 1}
        sent = await ai.client.post(f"/api/v1{GOALS}", headers=ai.headers, json=body)
        assert sent.status_code == 409
        await ai.send("DELETE", f"{GOALS}/{goal['id']}")
        assert len(await _goals(ai)) == 29


async def test_the_assistant_adds_changes_and_deletes_with_undo(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        shared = (await _habit(ai.db, ai.user_id, share_with_ai=True)).id
        private = await _habit(ai.db, ai.user_id, share_with_ai=False)
        private.name = "Secret"
        await ai.db.commit()
        await _make(ai, "hidden", "habit_days", 5, habit_id=private.id)

        added = await ai.runs(
            "create_own_goal", name="Read", kind="habit_days", target=30, habit="read"
        )
        assert added.payload["habit_id"] == shared
        assert added.payload["habit_name"] == "Read"
        assert "habit" in await ai.fails(
            "create_own_goal", name="x", kind="habit_days", target=3, habit="Secret"
        )
        assert "No goal fits" in await ai.fails("update_own_goal", goal="hidden", target=1)
        listed = (await ai.call("get_achievements")).output["goals"]
        assert [goal["name"] for goal in listed] == ["Read"]

        changed = await ai.runs(
            "update_own_goal", goal="Read", kind="workouts", target=25, from_beginning=True
        )
        goal = (await _goals(ai))["Read"]
        assert (goal["kind"], goal["habit_id"], goal["start_date"]) == ("workouts", None, None)
        await ai.undo(changed)
        goal = (await _goals(ai))["Read"]
        assert (goal["kind"], goal["habit_id"], goal["target"]) == ("habit_days", shared, 30)
        assert goal["start_date"] == str(_today())

        gone = await ai.asks("delete_item", kind="goal", item="Read")
        gone = await ai.approve(gone)
        assert "Read" not in await _goals(ai)
        await ai.undo(gone)
        assert "Read" in await _goals(ai)
        await ai.undo(added)
        assert "Read" not in await _goals(ai)
