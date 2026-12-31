"""The actions of the assistant that a module of their own describes, carries out and undoes."""

from collections.abc import Awaitable, Callable
from typing import Any, NamedTuple

from sqlalchemy.ext.asyncio import AsyncSession

from app.models.workout import Workout
from app.services.class_tools import CLASS_TOOLS, describe_class, run_class_action
from app.services.focus_tools import (
    CONTROL_FOCUS,
    FOCUS_TOOLS,
    UNDO_FOCUS,
    describe_focus,
    run_focus_action,
    undo_focus_action,
)
from app.services.habit_tools import HABIT_TOOLS, describe_habit, run_habit_action
from app.services.kept_rows import RESTORE_ROWS, put_back
from app.services.tool_targets import tool_error
from app.services.transaction_tools import (
    TRANSACTION_TOOLS,
    describe_transaction,
    run_transaction_action,
)
from app.services.workout import name_sessions
from app.services.workout_tools import (
    WORKOUT_TOOLS,
    describe_workout,
    drop_empty_session,
    run_workout_action,
)

type _Result = tuple[dict[str, Any], dict[str, Any] | None, str, str | None]


class Feature(NamedTuple):
    # What the audit log calls it while there is nothing yet.
    target_type: str
    # The payload with what its card shows, after a check that it can be done.
    describe: Callable[[AsyncSession, str, str, dict[str, Any]], Awaitable[dict[str, Any]]]
    run: Callable[[AsyncSession, str, str, dict[str, Any]], Awaitable[_Result]]


_HABIT = Feature("habit", describe_habit, run_habit_action)
_CLASS = Feature("class", describe_class, run_class_action)
_WORKOUT = Feature("workout", describe_workout, run_workout_action)

FEATURE_ACTIONS: dict[str, Feature] = {
    "create_habit": _HABIT,
    "update_habit": _HABIT,
    "delete_habit": _HABIT,
    "add_classes": _CLASS,
    "update_class": _CLASS,
    "delete_class": _CLASS,
    "record_workout": _WORKOUT,
    "create_workout": _WORKOUT,
    "update_workout": _WORKOUT,
    "delete_workout": _WORKOUT,
    "update_transaction": Feature(
        "finance_transaction", describe_transaction, run_transaction_action
    ),
    CONTROL_FOCUS: Feature("focus_session", describe_focus, run_focus_action),
}

DELETE_ITEM = "delete_item"
_KINDS = ("habit", "class", "workout")

FEATURE_TOOLS: list[dict[str, Any]] = [
    *WORKOUT_TOOLS,
    *HABIT_TOOLS,
    *CLASS_TOOLS,
    *TRANSACTION_TOOLS,
    *FOCUS_TOOLS,
    {
        "name": DELETE_ITEM,
        "description": (
            "Delete one thing of a kind that has no delete tool of its own. The user always "
            "has to approve it."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "kind": {"type": "string", "enum": [*_KINDS]},
                "item": {"type": "string", "description": "Name or ID"},
            },
            "required": ["kind", "item"],
        },
    },
]
FEATURE_WRITE_TOOLS = frozenset(
    tool["name"] for tool in FEATURE_TOOLS if not tool["name"].startswith("list_")
)
FEATURE_UNDO_ACTIONS = frozenset({RESTORE_ROWS, UNDO_FOCUS})


def action_of(tool_name: str, payload: dict[str, Any]) -> tuple[str, dict[str, Any]]:
    """The action that a tool stands for. The one that deletes stands for one of each kind."""
    if tool_name != DELETE_ITEM:
        return tool_name, payload
    kind = payload.get("kind")
    if kind not in _KINDS:
        raise tool_error("INVALID_PAYLOAD", f"kind must be one of {', '.join(_KINDS)}")
    return f"delete_{kind}", {kind: payload.get("item")}


async def undo_feature_action(
    db: AsyncSession, user_id: str, undo: dict[str, Any]
) -> tuple[str, str | None]:
    if undo["undo_action"] == UNDO_FOCUS:
        return await undo_focus_action(db, user_id, undo)
    await put_back(db, user_id, undo)
    if undo["target_type"] == "workout":
        workout = await db.get(Workout, undo["target_id"])
        if workout is not None and workout.user_id == user_id:
            await name_sessions(db, workout)
    if undo["target_type"] == "workout_session":
        await drop_empty_session(db, user_id, undo["target_id"])
    return undo["target_type"], undo["target_id"]
