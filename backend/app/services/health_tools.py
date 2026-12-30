"""What the assistant can do with sleep, water and weight, and how that is undone."""

from datetime import date
from typing import Any

from sqlalchemy.ext.asyncio import AsyncSession

from app.models.health import SleepEntry, WaterDay, WeightEntry
from app.schemas.health import LogSleepPayload, LogWaterPayload, LogWeightPayload
from app.services import health

HEALTH_TOOLS: list[dict[str, Any]] = [
    {
        "name": "get_health",
        "description": (
            "Read the user's sleep of the last days, the glasses of water of today with the "
            "daily goal, and the weights with the user's own target. State the numbers in "
            "neutral words: neither praise nor blame, no advice about weight, and never "
            "propose a weight target."
        ),
        "parameters": {"type": "object", "properties": {}},
    },
    {
        "name": "log_water",
        "description": "Add glasses of water that the user drank today.",
        "parameters": {
            "type": "object",
            "properties": {
                "glasses": {"type": "integer", "description": "How many. 1 if left out"}
            },
        },
    },
    {
        "name": "log_sleep",
        "description": (
            "Record from when until when the user slept. It replaces what is there for the day."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "start": {"type": "string", "description": "Local time asleep (HH:MM)"},
                "end": {"type": "string", "description": "Local time awake (HH:MM)"},
                "day": {
                    "type": "string",
                    "description": "Day of waking up (YYYY-MM-DD). Today if left out",
                },
            },
            "required": ["start", "end"],
        },
    },
    {
        "name": "log_weight",
        "description": (
            "Record the user's weight. It replaces what is there for the day. Do not judge it."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "kg": {"type": "number", "description": "Weight in kilograms"},
                "day": {"type": "string", "description": "Day (YYYY-MM-DD). Today if left out"},
            },
            "required": ["kg"],
        },
    },
]
HEALTH_WRITE_TOOLS = frozenset({"log_water", "log_sleep", "log_weight"})
UNDO_HEALTH = "restore_health"


async def read_health(db: AsyncSession, user_id: str) -> dict[str, Any]:
    found = await health.get_health(db, user_id)
    # Two weeks and ten weights say what a question needs.
    found.sleep = found.sleep[:14]
    found.weights = found.weights[:10]
    return found.model_dump(mode="json")


async def run_health_action(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> tuple[dict[str, Any], dict[str, Any], str, str]:
    undo: dict[str, Any] = {"undo_action": UNDO_HEALTH, "kind": action_type}
    if action_type == "log_water":
        glasses = LogWaterPayload.model_validate(payload).glasses
        water = await health.add_water(db, user_id, None, glasses, is_tool=True)
        undo |= {"day": water.day.isoformat(), "glasses": glasses}
        result = water.model_dump(mode="json")
    elif action_type == "log_sleep":
        sleep = LogSleepPayload.model_validate(payload)
        night = await _before(db, SleepEntry, user_id, sleep.day)
        written = await health.write_sleep(
            db, user_id, sleep.day, sleep.start, sleep.end, is_tool=True
        )
        undo |= {"day": written.day.isoformat(), "previous": night}
        result = written.model_dump(mode="json")
    else:
        weight = LogWeightPayload.model_validate(payload)
        before = await _before(db, WeightEntry, user_id, weight.day)
        weighed = await health.write_weight(db, user_id, weight.day, weight.kg, is_tool=True)
        undo |= {"day": weighed.day.isoformat(), "previous": before}
        result = weighed.model_dump(mode="json")
    return result, undo, "health", undo["day"]


async def _before(
    db: AsyncSession,
    model: type[SleepEntry] | type[WeightEntry],
    user_id: str,
    day: date | None,
) -> dict[str, Any] | None:
    """What the day holds before the change."""
    row = await health.find_entry(db, model, user_id, day)
    if row is None:
        return None
    if isinstance(row, SleepEntry):
        return {"start": row.start_time, "end": row.end_time}
    return {"kg": float(row.kg)}


async def undo_health_action(
    db: AsyncSession, user_id: str, undo: dict[str, Any]
) -> tuple[str, str]:
    day = date.fromisoformat(undo["day"])
    if undo["kind"] == "log_water":
        # The user may have taken some off since then.
        row = await health.find_entry(db, WaterDay, user_id, day)
        glasses = min(undo["glasses"], row.glasses if row else 0)
        if glasses:
            await health.add_water(db, user_id, day, -glasses, is_tool=True)
        return "health", undo["day"]
    previous = undo["previous"]
    if undo["kind"] == "log_sleep":
        if previous is None:
            await health.delete_entry(db, SleepEntry, user_id, day, is_tool=True)
        else:
            await health.write_sleep(db, user_id, day, **previous, is_tool=True)
    elif previous is None:
        await health.delete_entry(db, WeightEntry, user_id, day, is_tool=True)
    else:
        await health.write_weight(db, user_id, day, **previous, is_tool=True)
    return "health", undo["day"]
