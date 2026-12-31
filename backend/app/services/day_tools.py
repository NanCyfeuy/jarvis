"""How the assistant deletes what a day holds: a journal entry, a night or a weight."""

from datetime import date
from typing import Any

from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.health import SleepEntry, WeightEntry
from app.models.journal import JournalEntry
from app.services import health, journal
from app.services.health_tools import UNDO_HEALTH
from app.services.tool_targets import tool_error

_NAMES = {
    "delete_journal": "journal entry",
    "delete_sleep": "recorded night",
    "delete_weight": "recorded weight",
}


class _Day(BaseModel):
    day: date


async def _find(
    db: AsyncSession, user_id: str, action_type: str, ref: Any
) -> JournalEntry | SleepEntry | WeightEntry:
    if not ref:
        raise tool_error("INVALID_PAYLOAD", "Say which day it is (YYYY-MM-DD)")
    day = _Day(day=ref).day
    found: JournalEntry | SleepEntry | WeightEntry | None
    if action_type == "delete_journal":
        found = await db.scalar(
            select(JournalEntry).where(JournalEntry.user_id == user_id, JournalEntry.day == day)
        )
    elif action_type == "delete_sleep":
        found = await health.find_entry(db, SleepEntry, user_id, day)
    else:
        found = await health.find_entry(db, WeightEntry, user_id, day)
    if found is None:
        raise tool_error("NOTHING_ON_DAY", f"No {_NAMES[action_type]} for {day}", 404)
    return found


async def describe_day(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> dict[str, Any]:
    found = await _find(
        db, user_id, action_type, payload.get(action_type.removeprefix("delete_"))
    )
    shown: dict[str, Any] = {"day": found.day.isoformat()}
    if isinstance(found, SleepEntry):
        return {**shown, "start": found.start_time, "end": found.end_time}
    if isinstance(found, WeightEntry):
        return {**shown, "kg": float(found.kg)}
    # The text is private, so no copy of it stays behind for an undo.
    return {**shown, "is_final": True}


async def run_day_action(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> tuple[dict[str, Any], dict[str, Any] | None, str, str]:
    found = await _find(db, user_id, action_type, payload.get("day"))
    day = found.day.isoformat()
    result = {"day": day}
    if isinstance(found, JournalEntry):
        await journal.delete_day(db, user_id, found.day, is_tool=True)
        return result, None, "journal", day
    if isinstance(found, SleepEntry):
        previous: dict[str, Any] = {"start": found.start_time, "end": found.end_time}
        kind = "log_sleep"
    else:
        previous = {"kg": float(found.kg)}
        kind = "log_weight"
    await health.delete_entry(db, type(found), user_id, found.day, is_tool=True)
    undo = {"undo_action": UNDO_HEALTH, "kind": kind, "day": day, "previous": previous}
    return result, undo, "health", day
