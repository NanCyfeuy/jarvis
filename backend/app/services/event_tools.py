"""What the assistant can do with the activities of the user."""

from typing import Any

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.event import Event
from app.schemas.calendar import CalendarEventListResponse
from app.schemas.event import EventFields, EventUpdate
from app.services import events
from app.services.kept_rows import changed, deleted, made, undo_rows
from app.services.tool_targets import given_fields, new_values, only_changes, pick, tool_error

_MAX_AT_ONCE = 30
_EVENT_FIELDS: dict[str, Any] = {
    "day": {"type": "string", "description": "Local date YYYY-MM-DD, the first one if it repeats"},
    "end_day": {"type": "string", "description": "Only if it ends on another day"},
    "start_time": {"type": "string", "description": "Local HH:MM; leave out if it lasts all day"},
    "end_time": {"type": "string", "description": "Local HH:MM; an hour later if left out"},
    "place": {"type": "string"},
    "note": {"type": "string"},
    "remind_minutes": {
        "type": "integer",
        "description": "Minutes before the start, 1440 for a day, -1 for no reminder",
    },
    "repeat": {
        "type": "string",
        "enum": ["daily", "weekly", "monthly"],
        "description": "Only if it repeats. For each year: monthly with repeat_every 12",
    },
    "repeat_every": {"type": "integer", "description": "2 for every second week, and so on"},
    "repeat_until": {"type": "string", "description": "Last date YYYY-MM-DD of the repetition"},
}

EVENT_TOOLS: list[dict[str, Any]] = [
    {
        "name": "add_events",
        "description": (
            "Add one or several activities, appointments or events to the calendar of the user. "
            "They are stored in JARVIS and go to a connected Google Calendar by themselves. "
            "Something on two weekdays is two events. Weekly university classes go to "
            "add_classes, and work to be done goes to create_task."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "events": {
                    "type": "array",
                    "items": {
                        "type": "object",
                        "properties": {"title": {"type": "string"}, **_EVENT_FIELDS},
                        "required": ["title", "day"],
                    },
                },
            },
            "required": ["events"],
        },
    },
    {
        "name": "update_event",
        "description": (
            "Change an event of JARVIS, all of its times if it repeats. Give only what changes; "
            "a new start keeps the length. An empty text takes away the place, the note, the "
            "repetition, or the start time so that it lasts all day. delete_item deletes one."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "event": {
                    "type": "string",
                    "description": "event_id from list_calendar_events, or the title",
                },
                "title": {"type": "string", "description": "New title"},
                **_EVENT_FIELDS,
            },
            "required": ["event"],
        },
    },
]
# Kept by the server or worked out from the others.
_OF_ITSELF = {"end_day", "end_time", "repeat_every", "repeat_until"}


def list_for_assistant(found: CalendarEventListResponse) -> dict[str, Any]:
    """The schedule, in which an event of JARVIS has the ID that the tools take."""
    items = []
    for item in found.items:
        entry = item.model_dump(mode="json", exclude={"event", "id"}, exclude_none=True)
        if item.event is None:
            items.append({"id": item.id, **entry})
        else:
            own = item.event.model_dump(
                mode="json",
                include={"remind_minutes", "repeat", "repeat_every", "repeat_until"},
                exclude_none=True,
            )
            items.append({"event_id": item.event.id, **entry, **own})
    return {**found.model_dump(mode="json", exclude={"items"}), "items": items}


def _label(event: Event) -> str:
    at = f" at {event.start_time}" if event.start_time else ""
    return f"{event.title} on {event.day}{at}"


async def _find(db: AsyncSession, user_id: str, ref: Any) -> Event:
    rows = await db.scalars(
        select(Event)
        .where(Event.user_id == user_id)
        .order_by(Event.day.desc(), Event.start_time, Event.id)
    )
    return pick(ref, rows.all(), "event", name_of=lambda item: item.title, label_of=_label)


async def refuse_own(db: AsyncSession, user_id: str, event_id: Any) -> None:
    """The tools for Google Calendar must not change an event of JARVIS behind its back."""
    ref = events.id_in(str(event_id or ""))
    if ref and await db.scalar(
        select(Event.id).where(Event.id == ref, Event.user_id == user_id)
    ):
        raise tool_error(
            "EVENT_OF_JARVIS",
            f"This event belongs to JARVIS. Use update_event or delete_item with the ID {ref}.",
        )


async def describe_event(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> dict[str, Any]:
    if action_type == "add_events":
        items = payload.get("events")
        if not isinstance(items, list) or not 1 <= len(items) <= _MAX_AT_ONCE:
            raise tool_error("INVALID_PAYLOAD", f"Give 1 to {_MAX_AT_ONCE} events")
        new = [
            EventFields.model_validate(
                {
                    key: value
                    for key, value in dict(item).items()
                    if value not in (None, "") and (key, value) != ("remind_minutes", -1)
                }
            )
            for item in items
        ]
        return {"events": [item.model_dump(mode="json", exclude_none=True) for item in new]}
    found = await _find(db, user_id, payload.get("event") or payload.get("event_id"))
    shown = {
        "event_id": found.id,
        "event_title": found.title,
        "event_day": found.day.isoformat(),
        "event_start": found.start_time,
        "event_end": found.end_time,
        "event_repeat": found.repeat,
        "event_repeat_every": found.repeat_every,
    }
    if action_type == "delete_event":
        return shown
    given = given_fields(payload, EventUpdate, can_be_emptied=events.CAN_BE_EMPTIED)
    after = events.with_changes(found, given).model_dump()
    # With what follows from the change, such as the end of an event that moves.
    changes = only_changes(
        {key: after[key] for key in after if key in given or key in _OF_ITSELF},
        events.values_of(found),
    )
    return {**shown, **changes}


async def run_event_action(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> tuple[dict[str, Any], dict[str, Any], str, str]:
    if action_type == "add_events":
        rows = [
            await events.create_event(
                db, user_id, EventFields.model_validate(item), is_tool=True
            )
            for item in payload.get("events") or []
        ]
        ids = [row.id for row in rows]
        undo = undo_rows([made(row) for row in rows], "event", ids[0])
        return {"event_ids": ids}, undo, "event", ids[0]
    found = await _find(db, user_id, payload.get("event_id"))
    if action_type == "delete_event":
        kept = deleted(found)
        await events.delete_event(db, user_id, found.id, is_tool=True)
    else:
        kept = changed(found, *events.FIELDS)
        await events.update_event(
            db, user_id, found.id, new_values(payload, EventUpdate), is_tool=True
        )
    result = {"event_id": found.id, "title": found.title}
    return result, undo_rows([kept], "event", found.id), "event", found.id
