"""What the assistant can do with habits. It knows only those that the user shares with it."""

import re
from typing import Any

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.symbols import HABIT_COLOR_PATTERN, HABIT_COLORS, SYMBOL_NAMES
from app.models.habit import Habit, HabitCheck
from app.schemas.habit import HabitCreate, HabitUpdate
from app.services import habit as habits
from app.services.kept_rows import changed, deleted, made, undo_rows
from app.services.tool_targets import given_fields, new_values, only_changes, pick

_NAME = {"type": "string"}
WEEKDAYS = {
    "type": "array",
    "items": {"type": "integer"},
    "description": "1 (Monday) to 7 (Sunday)",
}
REMIND_TIME = {"type": "string", "description": "Reminder, local HH:MM; empty for none"}
SYMBOL = {"type": "string", "description": f"One of: {', '.join(SYMBOL_NAMES)}"}
COLOR = {
    "type": "string",
    "description": (
        f"One of: {', '.join(HABIT_COLORS)}, or custom:<hue 0-360>:<strength 0-100>; "
        "empty for the colour of the symbol"
    ),
}

HABIT_TOOLS: list[dict[str, Any]] = [
    {
        "name": "create_habit",
        "description": (
            "Add a habit to repeat, such as reading. Trainings with exercises are workouts."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "name": _NAME,
                "icon": SYMBOL,
                "color": COLOR,
                "weekdays": {**WEEKDAYS, "description": "1 (Monday) to 7; every day if left out"},
                "remind_time": REMIND_TIME,
            },
            "required": ["name"],
        },
    },
    {
        "name": "update_habit",
        "description": "Change the name, symbol, colour, days or reminder of a habit.",
        "parameters": {
            "type": "object",
            "properties": {
                "habit": {"type": "string", "description": "Name or ID"},
                "name": {"type": "string", "description": "New name"},
                "icon": SYMBOL,
                "color": COLOR,
                "weekdays": WEEKDAYS,
                "remind_time": REMIND_TIME,
            },
            "required": ["habit"],
        },
    },
]


async def _find(db: AsyncSession, user_id: str, ref: Any) -> Habit:
    rows = await db.scalars(
        select(Habit)
        .where(Habit.user_id == user_id, Habit.share_with_ai.is_(True))
        .order_by(Habit.created_at, Habit.id)
    )
    return pick(ref, rows.all(), "habit", name_of=lambda habit: habit.name)


def _known(payload: dict[str, Any]) -> dict[str, Any]:
    """A symbol or colour the app does not have is as good as none."""
    def is_known(key: str, value: Any) -> bool:
        if key == "icon":
            return value in SYMBOL_NAMES
        if key == "color":
            return value == "" or re.fullmatch(HABIT_COLOR_PATTERN, str(value)) is not None
        return True

    return {key: value for key, value in payload.items() if is_known(key, value)}


async def describe_habit(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> dict[str, Any]:
    payload = _known(payload)
    if action_type == "create_habit":
        given = {key: value for key, value in payload.items() if value not in (None, "")}
        # What the user told the assistant is no secret from it.
        habit = HabitCreate.model_validate({**given, "share_with_ai": True})
        return habit.model_dump()
    found = await _find(db, user_id, payload.get("habit"))
    shown = {"habit_id": found.id, "habit_name": found.name}
    if action_type == "delete_habit":
        days = select(func.count()).where(HabitCheck.habit_id == found.id)
        return {**shown, "done_days": await db.scalar(days)}
    fields = ("name", "icon", "color", "weekdays", "remind_time")
    allowed = {key: payload.get(key) for key in fields}
    given = given_fields(allowed, HabitUpdate, can_be_emptied={"color", "remind_time"})
    return {**shown, **only_changes(given, {field: getattr(found, field) for field in given})}


async def run_habit_action(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> tuple[dict[str, Any], dict[str, Any], str, str]:
    if action_type == "create_habit":
        out = await habits.create_habit(
            db, user_id, HabitCreate.model_validate(payload), is_tool=True
        )
        habit = await habits.find_habit(db, user_id, out.id)
        rows = [made(habit)]
    else:
        habit = await _find(db, user_id, payload.get("habit_id"))
        if action_type == "delete_habit":
            days = await db.scalars(select(HabitCheck).where(HabitCheck.habit_id == habit.id))
            rows = [deleted(habit), *(deleted(day) for day in days)]
            await habits.delete_habit(db, user_id, habit.id, is_tool=True)
        else:
            change = new_values(payload, HabitUpdate)
            rows = [changed(habit, *change.model_fields_set)]
            await habits.update_habit(db, user_id, habit.id, change, is_tool=True)
    result = {"habit_id": habit.id, "name": habit.name}
    return result, undo_rows(rows, "habit", habit.id), "habit", habit.id
