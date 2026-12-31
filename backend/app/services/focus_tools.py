"""How the assistant pauses, resumes and stops the time to focus."""

from datetime import datetime
from typing import Any

from sqlalchemy.ext.asyncio import AsyncSession

from app.models.base import utcnow
from app.models.focus import FocusSession
from app.services import focus
from app.services.kept_rows import KeptRow, changed, deleted, put_back
from app.services.tool_targets import nothing_to_change, tool_error

CONTROL_FOCUS = "control_focus"
UNDO_FOCUS = "restore_focus"
_STEPS = {
    "pause": focus.pause_focus,
    "resume": focus.resume_focus,
    "stop": focus.stop_focus,
}

FOCUS_TOOLS: list[dict[str, Any]] = [
    {
        "name": CONTROL_FOCUS,
        "description": "Pause, resume or stop the focus session or break that is open now.",
        "parameters": {
            "type": "object",
            "properties": {"action": {"type": "string", "enum": [*_STEPS]}},
            "required": ["action"],
        },
    },
]


def _step(payload: dict[str, Any]) -> str:
    action = payload.get("action")
    if action not in _STEPS:
        raise tool_error("INVALID_PAYLOAD", "action must be pause, resume or stop")
    return action


async def describe_focus(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> dict[str, Any]:
    action = _step(payload)
    session = await focus.open_session(db, user_id, utcnow())
    if action != "stop" and (session.paused_at is not None) == (action == "pause"):
        raise nothing_to_change()
    return {"action": action, "kind": session.kind, "focus_title": session.title}


def _state(session: FocusSession) -> KeptRow:
    return changed(session, "minutes", "ends_at", "paused_at")


async def run_focus_action(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> tuple[dict[str, Any], dict[str, Any], str, str]:
    action = _step(payload)
    session = await focus.open_session(db, user_id, utcnow())
    before, whole = _state(session), deleted(session)
    await _STEPS[action](db, user_id, is_tool=True)
    is_kept = await db.get(FocusSession, session.id) is not None
    undo = {
        "undo_action": UNDO_FOCUS,
        "rows": [before if is_kept else whole],
        "after": _state(session)["values"] if is_kept else None,
    }
    result = {"action": action, "minutes_counted": session.minutes if action == "stop" else None}
    return result, undo, "focus_session", session.id


async def undo_focus_action(
    db: AsyncSession, user_id: str, undo: dict[str, Any]
) -> tuple[str, str]:
    """Only while nothing else has happened to the session, and its time has not run out."""
    kept = undo["rows"][0]
    session_id, before = kept["key"][0], kept["values"]
    last = await focus.last_session(db, user_id)
    if undo["after"] is None:
        started = datetime.fromisoformat(before["started_at"])
        is_same = last is None or last.started_at < started
    else:
        is_same = last is not None and last.id == session_id
        is_same = is_same and _state(last)["values"] == undo["after"]  # type: ignore[arg-type]
    is_over = (
        before["paused_at"] is None and datetime.fromisoformat(before["ends_at"]) <= utcnow()
    )
    if not is_same or is_over:
        raise tool_error("FOCUS_UNDO_TOO_LATE", "The session has moved on since", 409)
    await put_back(db, user_id, undo)
    return "focus_session", session_id
