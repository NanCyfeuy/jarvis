"""The actions of the assistant that a module of their own describes, carries out and undoes."""

from collections.abc import Awaitable, Callable
from typing import Any, NamedTuple

from sqlalchemy.ext.asyncio import AsyncSession

from app.models.finance import FinanceRecurringTransaction
from app.models.workout import Workout
from app.services.change_tools import (
    CHANGE_TOOLS,
    check_debt_after_undo,
    describe_cards_change,
    describe_debt_change,
    describe_grade,
    describe_reminder,
    describe_subscription_change,
    run_cards_change,
    run_debt_change,
    run_grade_action,
    run_reminder_action,
    run_subscription_change,
)
from app.services.class_tools import CLASS_TOOLS, describe_class, run_class_action
from app.services.day_tools import describe_day, run_day_action
from app.services.event_tools import EVENT_TOOLS, describe_event, run_event_action
from app.services.events import after_undo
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
from app.services.own_goal_tools import OWN_GOAL_TOOLS, describe_own_goal, run_own_goal_action
from app.services.subscription import set_reminder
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
_EVENT = Feature("event", describe_event, run_event_action)
_CLASS = Feature("class", describe_class, run_class_action)
_WORKOUT = Feature("workout", describe_workout, run_workout_action)
_SUBSCRIPTION = Feature("subscription", describe_subscription_change, run_subscription_change)
_CARD = Feature("card", describe_cards_change, run_cards_change)
_DECK = Feature("card_deck", describe_cards_change, run_cards_change)
_HEALTH = Feature("health", describe_day, run_day_action)
_OWN_GOAL = Feature("own_goal", describe_own_goal, run_own_goal_action)

FEATURE_ACTIONS: dict[str, Feature] = {
    "create_habit": _HABIT,
    "update_habit": _HABIT,
    "delete_habit": _HABIT,
    "add_events": _EVENT,
    "update_event": _EVENT,
    "delete_event": _EVENT,
    "add_classes": _CLASS,
    "update_class": _CLASS,
    "delete_class": _CLASS,
    "record_workout": _WORKOUT,
    "create_workout": _WORKOUT,
    "update_workout": _WORKOUT,
    "delete_workout": _WORKOUT,
    "set_exercise_load": Feature("exercise", describe_workout, run_workout_action),
    "update_transaction": Feature(
        "finance_transaction", describe_transaction, run_transaction_action
    ),
    CONTROL_FOCUS: Feature("focus_session", describe_focus, run_focus_action),
    "update_reminder": Feature("reminder", describe_reminder, run_reminder_action),
    "update_debt": Feature("debt", describe_debt_change, run_debt_change),
    "update_subscription": _SUBSCRIPTION,
    "delete_subscription": _SUBSCRIPTION,
    "update_card": _CARD,
    "delete_card": _CARD,
    "update_card_deck": _DECK,
    "delete_card_deck": _DECK,
    "set_grade_target": Feature("grade_target", describe_grade, run_grade_action),
    "delete_grade": Feature("grade", describe_grade, run_grade_action),
    "delete_journal": Feature("journal", describe_day, run_day_action),
    "delete_sleep": _HEALTH,
    "delete_weight": _HEALTH,
    "create_own_goal": _OWN_GOAL,
    "update_own_goal": _OWN_GOAL,
    "delete_own_goal": _OWN_GOAL,
}

DELETE_ITEM = "delete_item"
# The kinds that the assistant names, with what the action calls them.
_KINDS = {
    "habit": "habit",
    "event": "event",
    "class": "class",
    "workout": "workout",
    "subscription": "subscription",
    "flash_card": "card",
    "deck": "card_deck",
    "grade": "grade",
    "journal": "journal",
    "sleep": "sleep",
    "weight": "weight",
    "goal": "own_goal",
}
UPDATE_FLASH_CARDS = "update_flash_cards"

FEATURE_TOOLS: list[dict[str, Any]] = [
    *WORKOUT_TOOLS,
    *HABIT_TOOLS,
    *EVENT_TOOLS,
    *CLASS_TOOLS,
    *TRANSACTION_TOOLS,
    *FOCUS_TOOLS,
    *CHANGE_TOOLS,
    *OWN_GOAL_TOOLS,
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
                "item": {
                    "type": "string",
                    "description": "Name or ID; the day (YYYY-MM-DD) for journal, sleep, weight",
                },
                "delete_transactions": {
                    "type": "boolean",
                    "description": (
                        "Only for a subscription: whether its payments in the wallets go too. "
                        "Ask the user when there are any"
                    ),
                },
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
    if tool_name == UPDATE_FLASH_CARDS:
        return "update_card" if payload.get("card_id") else "update_card_deck", payload
    if tool_name != DELETE_ITEM:
        return tool_name, payload
    kind = payload.get("kind")
    if kind not in _KINDS:
        raise tool_error("INVALID_PAYLOAD", f"kind must be one of {', '.join(_KINDS)}")
    named = {kind: payload.get("item")}
    if kind == "subscription" and payload.get("delete_transactions") is not None:
        named["delete_transactions"] = payload["delete_transactions"]
    return f"delete_{_KINDS[kind]}", named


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
    if undo["target_type"] == "subscription":
        row = await db.get(FinanceRecurringTransaction, undo["target_id"])
        if row is not None and row.user_id == user_id:
            await set_reminder(db, row)
            await db.flush()
    if undo["target_type"] == "event":
        for kept in undo["rows"]:
            await after_undo(db, user_id, kept["key"][0])
    if undo["target_type"] == "debt":
        await check_debt_after_undo(db, user_id, undo["target_id"])
    if undo["target_type"] == "workout_session":
        await drop_empty_session(db, user_id, undo["target_id"])
    return undo["target_type"], undo["target_id"]
