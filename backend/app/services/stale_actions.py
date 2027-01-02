"""Why a proposal that still waits no longer matters. When in doubt, it does."""

import json
from collections.abc import Sequence
from datetime import date, datetime, time, timedelta, tzinfo
from typing import Any

from fastapi import HTTPException
from fastapi.encoders import jsonable_encoder
from pydantic import TypeAdapter
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.achievement import OwnGoal
from app.models.autonomy import ActionProposal
from app.models.card import Card, CardDeck
from app.models.class_schedule import WeeklyClass
from app.models.debt import Debt
from app.models.event import Event
from app.models.finance import (
    FinanceBudget,
    FinanceGoal,
    FinanceRecurringTransaction,
    FinanceTransaction,
)
from app.models.grade import CourseGrade, GradeSettings
from app.models.habit import Habit, HabitCheck
from app.models.health import SleepEntry, WeightEntry
from app.models.journal import JournalEntry
from app.models.memory import Memory
from app.models.note import Note
from app.models.productivity import Reminder, Task
from app.models.workout import Exercise, Workout
from app.services import debt as debts
from app.services import subscription as subscriptions
from app.services.common import ensure_utc
from app.services.finance import same_budget

EXPIRED = "expired"
REPLACED = "replaced"
GONE = "gone"
DONE = "done"

_LASTS = timedelta(days=3)
_GRACE = timedelta(hours=1)
_MOMENT = TypeAdapter(datetime)
_DAY = TypeAdapter(date)

# The actions that change or delete something: the field with its ID and where it is kept.
_TARGETS: dict[str, tuple[str, Any]] = {
    "update_task": ("task_id", Task),
    "delete_task": ("task_id", Task),
    "update_reminder": ("reminder_id", Reminder),
    "delete_reminder": ("reminder_id", Reminder),
    "update_note": ("note_id", Note),
    "delete_note": ("note_id", Note),
    "delete_memory": ("memory_id", Memory),
    "update_transaction": ("transaction_id", FinanceTransaction),
    "delete_transaction": ("transaction_id", FinanceTransaction),
    "update_savings_goal": ("goal_id", FinanceGoal),
    "record_debt_payment": ("debt_id", Debt),
    "update_debt": ("debt_id", Debt),
    "delete_debt": ("debt_id", Debt),
    "mark_subscription": ("subscription_id", FinanceRecurringTransaction),
    "update_subscription": ("subscription_id", FinanceRecurringTransaction),
    "delete_subscription": ("subscription_id", FinanceRecurringTransaction),
    "mark_habit": ("habit_id", Habit),
    "update_habit": ("habit_id", Habit),
    "delete_habit": ("habit_id", Habit),
    "update_event": ("event_id", Event),
    "delete_event": ("event_id", Event),
    "update_class": ("class_id", WeeklyClass),
    "delete_class": ("class_id", WeeklyClass),
    "update_workout": ("workout_id", Workout),
    "delete_workout": ("workout_id", Workout),
    "set_exercise_load": ("exercise_id", Exercise),
    "update_card": ("card_id", Card),
    "delete_card": ("card_id", Card),
    "update_card_deck": ("deck_id", CardDeck),
    "delete_card_deck": ("deck_id", CardDeck),
    "delete_grade": ("grade_id", CourseGrade),
    "update_own_goal": ("goal_id", OwnGoal),
    "delete_own_goal": ("goal_id", OwnGoal),
}
# Their events are kept by Google, so only the ID tells them apart.
_OUTSIDE = {"update_calendar_event": "event_id", "delete_calendar_event": "event_id"}
_DAYS: dict[str, Any] = {
    "delete_journal": JournalEntry,
    "delete_sleep": SleepEntry,
    "delete_weight": WeightEntry,
}


def _adds(action_type: str, payload: dict[str, Any]) -> bool:
    """Whether the action adds to what its target holds, so that two of them are both wanted."""
    if action_type in ("record_debt_payment", "mark_subscription"):
        return True
    return bool(payload.get("add_text")) or payload.get("add_amount") is not None


def same_wish(action_type: str, payload: dict[str, Any]) -> tuple[str, str]:
    """What two proposals share when the newer one takes the place of the older."""
    field = _TARGETS[action_type][0] if action_type in _TARGETS else _OUTSIDE.get(action_type)
    target = payload.get(field) if field else None
    key: Any = payload
    if action_type in _DAYS:
        key = payload.get("day")
    elif action_type == "set_budget":
        key = [payload.get("category"), payload.get("wallet_id")]
    elif action_type == "set_grade":
        key = [str(payload.get("course")).casefold(), payload.get("semester")]
    elif action_type == "set_grade_target":
        key = None
    elif target and not _adds(action_type, payload):
        if action_type == "mark_habit":
            key = [target, payload.get("day")]
        elif action_type.startswith("delete_"):
            key = target
        else:
            # A new title and a new deadline of one task are two wishes.
            changed = payload.get("before") or {
                name for name, value in payload.items() if value is not None and name != field
            }
            key = [target, sorted(changed)]
    return action_type, json.dumps(key, sort_keys=True, default=str)


async def why_stale(
    db: AsyncSession, row: ActionProposal, *, zone: tzinfo, now: datetime
) -> str | None:
    """The reason to close a pending proposal, apart from a newer one, or None."""
    created = ensure_utc(row.created_at)
    if created is not None and now - created > _LASTS:
        return EXPIRED
    payload = row.payload_json if isinstance(row.payload_json, dict) else {}
    try:
        target = None
        if row.action_type in _DAYS:
            if not await _on_day(db, row.user_id, _DAYS[row.action_type], payload):
                return GONE
        elif row.action_type in _TARGETS:
            field, model = _TARGETS[row.action_type]
            if payload.get(field):
                target = await _find(db, row.user_id, model, str(payload[field]))
                if target is None:
                    return GONE
        end = _last_moment(row.action_type, payload, target, zone)
        # One that was past already when it was asked for is meant so, or waits for a correction.
        if end and now - end > _GRACE and created and end > created:
            return EXPIRED
        if await _is_done(db, row.user_id, row.action_type, payload, target, zone):
            return DONE
    except (HTTPException, KeyError, TypeError, ValueError):
        # A payload that cannot be read stays for the user to look at.
        return None
    return None


async def _find(db: AsyncSession, user_id: str, model: Any, target_id: str) -> Any:
    query = select(model).where(model.id == target_id)
    if model is Card:
        query = query.join(CardDeck).where(CardDeck.user_id == user_id)
    else:
        query = query.where(model.user_id == user_id)
    return await db.scalar(query.execution_options(populate_existing=True))


async def _on_day(db: AsyncSession, user_id: str, model: Any, payload: dict[str, Any]) -> bool:
    day = _DAY.validate_python(payload.get("day"))
    return await db.scalar(
        select(model.id).where(model.user_id == user_id, model.day == day)
    ) is not None


def _moment(value: Any, zone: tzinfo) -> datetime:
    moment = _MOMENT.validate_python(value)
    return moment if moment.tzinfo else moment.replace(tzinfo=zone)


def _event_end(day: Any, end_time: Any, zone: tzinfo) -> datetime:
    """When an event of a day ends; one without a time lasts the whole day."""
    on = _DAY.validate_python(day)
    if end_time:
        return datetime.combine(on, time.fromisoformat(end_time), zone)
    return datetime.combine(on + timedelta(days=1), time(), zone)


def _last_moment(
    action_type: str, payload: dict[str, Any], target: Any, zone: tzinfo
) -> datetime | None:
    """When what is proposed is over, if it happens only once at a set time."""
    ends: list[datetime] = []
    if action_type in ("create_reminder", "update_reminder"):
        rule = payload.get("recurrence_rule", getattr(target, "recurrence_rule", None))
        if payload.get("remind_at") and not rule:
            ends = [_moment(payload["remind_at"], zone)]
    elif action_type in ("create_calendar_event", "update_calendar_event"):
        value = payload.get("end") or payload.get("start")
        if value and not payload.get("recurrence"):
            ends = [_moment(value, zone)]
    elif action_type == "add_events":
        items: Sequence[dict[str, Any]] = payload.get("events") or []
        if not any(item.get("repeat") for item in items):
            ends = [
                _event_end(
                    item.get("end_day") or item["day"],
                    item.get("end_time") or item.get("start_time"),
                    zone,
                )
                for item in items
            ]
    elif action_type == "update_event" and target is not None:
        moved = {"day", "end_day", "start_time", "end_time"} & payload.keys()
        after = {
            field: payload[field] if field in payload else getattr(target, field)
            for field in ("day", "end_day", "start_time", "end_time", "repeat")
        }
        if moved and not after["repeat"]:
            ends = [
                _event_end(
                    after["end_day"] or after["day"],
                    after["end_time"] or after["start_time"],
                    zone,
                )
            ]
    return max(ends, default=None)


def _holds(present: Any, wanted: Any, zone: tzinfo) -> bool:
    if wanted == "":
        wanted = None
    if isinstance(present, datetime) and wanted is not None:
        return ensure_utc(present) == ensure_utc(_moment(wanted, zone))
    return jsonable_encoder(present) == wanted


async def _is_done(
    db: AsyncSession,
    user_id: str,
    action_type: str,
    payload: dict[str, Any],
    target: Any,
    zone: tzinfo,
) -> bool:
    if action_type == "set_budget":
        budget = await db.scalar(
            select(FinanceBudget).where(
                *same_budget(user_id, payload["category"], payload.get("wallet_id"))
            )
        )
        return budget is not None and float(budget.monthly_limit) == float(payload["monthly_limit"])
    if action_type == "set_grade":
        if payload.get("semester"):
            return False
        grades = (
            await db.scalars(select(CourseGrade).where(CourseGrade.user_id == user_id))
        ).all()
        course = str(payload["course"]).strip().casefold()
        named = [grade for grade in grades if grade.course.casefold() == course]
        return (
            len(named) == 1
            and named[0].letter == payload["letter"]
            and payload.get("credits") in (None, named[0].credits)
        )
    if action_type == "set_grade_target":
        settings = await db.get(GradeSettings, user_id, populate_existing=True)
        before = payload.get("before") or {}
        columns = {"average": "target_average", "credits": "target_credits"}
        return bool(before) and all(
            _number(getattr(settings, columns[key], None)) == _number(payload.get(key))
            for key in before
        )
    if target is None or action_type.startswith("delete_"):
        return False
    if action_type == "mark_habit":
        if not payload.get("day"):
            return False
        day = _DAY.validate_python(payload["day"])
        checked = await db.scalar(
            select(HabitCheck.day).where(HabitCheck.habit_id == target.id, HabitCheck.day == day)
        )
        return (checked is not None) == payload.get("done", True)
    if action_type in ("update_task", "update_note", "update_savings_goal"):
        if _adds(action_type, payload):
            return False
        shown = {"task_id", "task_title", "parent_title", "note_id", "note_title", "goal_id"}
        wanted = {key: value for key, value in payload.items() if key not in shown}
    else:
        if payload.get("exercises") or payload.get("removed_exercises"):
            return False
        if action_type == "update_subscription":
            target = await subscriptions.get_subscription(db, user_id, target.id)
        elif action_type == "update_debt":
            target = await debts.get_debt(db, user_id, target.id)
        # Names beside an ID are only for the card.
        wanted = {
            key: payload.get(key)
            for key in payload.get("before") or {}
            if key not in ("wallet_name", "semester")
        }
    return bool(wanted) and all(
        hasattr(target, key) and _holds(getattr(target, key), value, zone)
        for key, value in wanted.items()
    )


def _number(value: Any) -> float | None:
    return None if value in (None, "") else float(value)
