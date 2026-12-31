"""What the assistant can do with the weekly classes."""

from typing import Any

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.class_schedule import Semester, WeeklyClass
from app.schemas.class_schedule import ClassCreate, ClassUpdate
from app.services import class_schedule as classes
from app.services.habit import today_for
from app.services.habit_tools import WEEKDAYS
from app.services.kept_rows import changed, deleted, made, undo_rows
from app.services.tool_targets import given_fields, new_values, only_changes, pick, tool_error

_MAX_AT_ONCE = 30
_DAYS = ("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
_CLASS_FIELDS: dict[str, Any] = {
    "start_time": {"type": "string", "description": "Local HH:MM"},
    "end_time": {"type": "string", "description": "Local HH:MM"},
    "place": {"type": "string"},
    "note": {"type": "string", "description": "Such as the lecturer"},
    "remind_minutes": {
        "type": "integer",
        "description": "Minutes before the start, -1 for no reminder",
    },
}
_SEMESTER = "Name of the semester"

CLASS_TOOLS: list[dict[str, Any]] = [
    {
        "name": "add_classes",
        "description": (
            "Add one or several weekly classes. Give a whole timetable in one call. Ask for the "
            "end time if the user did not say it."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "classes": {
                    "type": "array",
                    "items": {
                        "type": "object",
                        "properties": {
                            "course": {"type": "string"},
                            "weekdays": WEEKDAYS,
                            **_CLASS_FIELDS,
                        },
                        "required": ["course", "weekdays", "start_time", "end_time"],
                    },
                },
                "semester": {
                    "type": "string",
                    "description": f"{_SEMESTER}; the present or next one if left out",
                },
            },
            "required": ["classes"],
        },
    },
    {
        "name": "update_class",
        "description": "Change one weekly class. A course on two days is two classes.",
        "parameters": {
            "type": "object",
            "properties": {
                "class": {"type": "string", "description": "ID from list_classes, or the course"},
                "course": {"type": "string", "description": "New name"},
                "weekday": {"type": "integer", "description": "1 (Monday) to 7"},
                **_CLASS_FIELDS,
                "semester": {"type": "string", "description": _SEMESTER},
            },
            "required": ["class"],
        },
    },
]


def _label(item: WeeklyClass) -> str:
    return f"{item.course} on {_DAYS[item.weekday - 1]} at {item.start_time}"


async def _find(db: AsyncSession, user_id: str, ref: Any) -> WeeklyClass:
    rows = await db.scalars(
        select(WeeklyClass)
        .where(WeeklyClass.user_id == user_id)
        .order_by(WeeklyClass.weekday, WeeklyClass.start_time, WeeklyClass.id)
    )
    return pick(ref, rows.all(), "class", name_of=lambda item: item.course, label_of=_label)


async def _semesters(db: AsyncSession, user_id: str) -> list[Semester]:
    rows = await db.scalars(
        select(Semester).where(Semester.user_id == user_id).order_by(Semester.start_day)
    )
    return list(rows)


async def _semester(db: AsyncSession, user_id: str, name: Any) -> Semester | None:
    """The semester with this name, or else the one that runs, or else the next one."""
    semesters = await _semesters(db, user_id)
    if name:
        return pick(name, semesters, "semester", name_of=lambda item: item.name)
    today = await today_for(db, user_id)
    open_ones = [item for item in semesters if item.end_day >= today]
    running = [item for item in open_ones if item.start_day <= today]
    return next(iter([*reversed(running), *open_ones]), None)


async def describe_class(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> dict[str, Any]:
    if action_type == "add_classes":
        return await _describe_new(db, user_id, payload)
    found = await _find(db, user_id, payload.get("class"))
    names = {item.id: item.name for item in await _semesters(db, user_id)}
    shown: dict[str, Any] = {
        "class_id": found.id,
        "class_course": found.course,
        "class_weekday": found.weekday,
        "class_start": found.start_time,
    }
    if action_type == "delete_class":
        return {**shown, "class_end": found.end_time}
    given = given_fields(
        {key: value for key, value in payload.items() if key != "semester_id"},
        ClassUpdate,
        can_be_emptied={"place", "note", "remind_minutes"},
    )
    given.pop("until", None)
    if payload.get("remind_minutes") is not None:
        given["follows_semester"] = False
    if payload.get("semester"):
        semester = await _semester(db, user_id, payload["semester"])
        assert semester is not None
        given["semester_id"] = semester.id
    changes = only_changes(given, {field: getattr(found, field) for field in given})
    if "semester_id" in changes["before"]:
        changes["semester"] = names[changes["semester_id"]]
        changes["before"]["semester"] = names.get(found.semester_id or "")
    classes.check_order(
        changes.get("start_time", found.start_time), changes.get("end_time", found.end_time)
    )
    return {**shown, **changes}


async def _describe_new(
    db: AsyncSession, user_id: str, payload: dict[str, Any]
) -> dict[str, Any]:
    items = payload.get("classes")
    if not isinstance(items, list) or not 1 <= len(items) <= _MAX_AT_ONCE:
        raise tool_error("INVALID_PAYLOAD", f"Give 1 to {_MAX_AT_ONCE} classes")
    semester = await _semester(db, user_id, payload.get("semester"))
    new: list[ClassCreate] = []
    for item in items:
        given = {key: value for key, value in dict(item).items() if value is not None}
        minutes = given.pop("remind_minutes", None)
        new.append(
            ClassCreate.model_validate(
                {
                    **given,
                    "until": None,
                    "remind_minutes": None if minutes == -1 else minutes,
                    "semester_id": semester.id if semester else None,
                    "follows_semester": semester is not None and minutes is None,
                }
            )
        )
        classes.check_order(new[-1].start_time, new[-1].end_time)
    return {
        "classes": [item.model_dump(mode="json", exclude_none=True) for item in new],
        "semester": semester.name if semester else None,
    }


async def run_class_action(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> tuple[dict[str, Any], dict[str, Any], str, str]:
    if action_type == "add_classes":
        ids: list[str] = []
        for item in payload.get("classes") or []:
            stored = await classes.create_classes(
                db, user_id, ClassCreate.model_validate(item), is_tool=True
            )
            ids += [out.id for out in stored.items]
        rows = await db.scalars(select(WeeklyClass).where(WeeklyClass.id.in_(ids)))
        undo = undo_rows([made(row) for row in rows], "class", None)
        return {"class_ids": ids, "semester": payload.get("semester")}, undo, "class", ids[0]
    found = await _find(db, user_id, payload.get("class_id"))
    if action_type == "delete_class":
        kept = deleted(found)
        await classes.delete_class(db, user_id, found.id, is_tool=True)
    else:
        change = new_values(payload, ClassUpdate)
        kept = changed(found, *change.model_fields_set)
        await classes.update_class(db, user_id, found.id, change, is_tool=True)
    result = {"class_id": found.id, "course": found.course}
    return result, undo_rows([kept], "class", found.id), "class", found.id
