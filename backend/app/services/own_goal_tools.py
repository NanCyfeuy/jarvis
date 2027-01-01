"""What the assistant can do with the goals of the user. Habits only as far as they are shared."""

from typing import Any

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.achievement import OwnGoal
from app.models.habit import Habit
from app.schemas.achievement import GoalKind, OwnGoalCreate, OwnGoalUpdate
from app.services import own_goal as goals
from app.services.achievement import is_habit_kind
from app.services.kept_rows import changed, deleted, made, undo_rows
from app.services.tool_targets import only_changes, pick

_FIELDS = {
    "name": {"type": "string", "description": "Up to 60 characters"},
    "kind": {"type": "string", "enum": [*GoalKind.__args__], "description": "What is counted"},
    "target": {"type": "integer", "description": "The number to reach, 1 to 9999"},
    "category": {"type": "string", "description": "Only for tasks and focus_hours"},
    "habit": {"type": "string", "description": "Name or ID; only for habit_days and habit_streak"},
    "start_date": {"type": "string", "description": "YYYY-MM-DD; today if left out"},
    "from_beginning": {"type": "boolean", "description": "Count everything that was ever done"},
    "deadline": {"type": "string", "description": "YYYY-MM-DD; empty for none"},
}

OWN_GOAL_TOOLS: list[dict[str, Any]] = [
    {
        "name": "create_own_goal",
        "description": (
            "Add a goal of the user's own to Achievements, such as 25 workouts. It gives no "
            "points. Money to save is a savings goal instead."
        ),
        "parameters": {
            "type": "object",
            "properties": _FIELDS,
            "required": ["name", "kind", "target"],
        },
    },
    {
        "name": "update_own_goal",
        "description": "Change a goal of Achievements, which get_achievements lists.",
        "parameters": {
            "type": "object",
            "properties": {
                "goal": {"type": "string", "description": "Name or ID"},
                **_FIELDS,
                "name": {"type": "string", "description": "New name"},
            },
            "required": ["goal"],
        },
    },
]


async def _habits(db: AsyncSession, user_id: str) -> list[Habit]:
    rows = await db.scalars(
        select(Habit)
        .where(Habit.user_id == user_id, Habit.share_with_ai.is_(True))
        .order_by(Habit.created_at, Habit.id)
    )
    return list(rows.all())


async def _find(db: AsyncSession, user_id: str, ref: Any) -> OwnGoal:
    """A goal of a habit that is not shared is not there for the assistant."""
    shared = {habit.id for habit in await _habits(db, user_id)}
    rows = await db.scalars(
        select(OwnGoal)
        .where(OwnGoal.user_id == user_id)
        .order_by(OwnGoal.created_at, OwnGoal.id)
    )
    seen = [row for row in rows if not is_habit_kind(row.kind) or row.habit_id in shared]
    return pick(ref, seen, "goal", name_of=lambda goal: goal.name)


async def _given(db: AsyncSession, user_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    """The fields of the payload, with the habit found by its name."""
    given = {
        key: value
        for key, value in payload.items()
        if key in OwnGoalUpdate.model_fields and value not in (None, "")
    }
    for key in ("deadline", "category"):
        if payload.get(key) == "":
            given[key] = None
    given.pop("habit_id", None)
    ref = payload.get("habit") or payload.get("habit_id")
    if ref:
        habit = pick(ref, await _habits(db, user_id), "habit", name_of=lambda item: item.name)
        given["habit_id"] = habit.id
    return given


def _shown(values: dict[str, Any]) -> dict[str, Any]:
    """What the card of a new goal shows."""
    return {
        key: value.isoformat() if hasattr(value, "isoformat") else value
        for key, value in values.items()
        if value is not None
    }


async def describe_own_goal(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> dict[str, Any]:
    if action_type == "create_own_goal":
        await goals.check_room(db, user_id)
        req = OwnGoalCreate.model_validate(await _given(db, user_id, payload))
        values = _shown(await goals.new_values(db, user_id, req))
        if "start_date" not in values:
            values["from_beginning"] = True
        return values
    ref = payload.get("goal") or payload.get("goal_id")
    goal = await _find(db, user_id, ref)
    shown = {"goal_id": goal.id, "goal_name": goal.name}
    if action_type == "delete_own_goal":
        return {**shown, "goal_kind": goal.kind, "goal_target": goal.target}
    req = OwnGoalUpdate.model_validate(await _given(db, user_id, payload))
    given = goals.changes_of(req)
    if "habit_id" in given:
        habit = await db.get(Habit, given["habit_id"])
        shown["habit_name"] = habit.name if habit else None
    current = {field: getattr(goal, field) for field in given}
    return {**shown, **only_changes(given, current)}


async def run_own_goal_action(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> tuple[dict[str, Any], dict[str, Any], str, str]:
    if action_type == "create_own_goal":
        req = OwnGoalCreate.model_validate(
            {key: value for key, value in payload.items() if value != ""}
        )
        out = await goals.create_goal(db, user_id, req, is_tool=True)
        goal = await goals.find_goal(db, user_id, out.id)
        rows = [made(goal)]
        goal_id, name = goal.id, goal.name
    else:
        goal = await _find(db, user_id, payload.get("goal_id"))
        goal_id, name = goal.id, goal.name
        if action_type == "delete_own_goal":
            rows = [deleted(goal)]
            await goals.delete_goal(db, user_id, goal_id, is_tool=True)
        else:
            # With what the user corrected on the card.
            fields = {key: payload.get(key) for key in payload.get("before") or {}}
            # A change of the kind also empties what the new kind does not use.
            rows = [changed(goal, "name", *goals.COUNTED, "habit_name", "reached_on")]
            req = OwnGoalUpdate.model_validate(fields)
            if fields.get("start_date", "") is None:
                req.from_beginning = True
            name = (await goals.update_goal(db, user_id, goal_id, req, is_tool=True)).name
    result = {"goal_id": goal_id, "name": name}
    return result, undo_rows(rows, "own_goal", goal_id), "own_goal", goal_id
