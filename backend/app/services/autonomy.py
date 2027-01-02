from datetime import UTC, date, datetime, tzinfo
from decimal import Decimal
from typing import Any

from fastapi import HTTPException, status
from fastapi.encoders import jsonable_encoder
from pydantic import TypeAdapter, ValidationError
from sqlalchemy import func, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings, get_settings
from app.models.autonomy import ActionProposal
from app.models.base import utcnow
from app.models.debt import Debt
from app.models.finance import (
    FinanceBudget,
    FinanceGoal,
    FinanceRecurringTransaction,
    FinanceTransaction,
    FinanceTransfer,
    FinanceWallet,
)
from app.models.memory import Memory
from app.models.note import Note
from app.models.productivity import Reminder, Task
from app.schemas.autonomy import (
    ActionProposalListResponse,
    ActionProposalOut,
)
from app.schemas.card import AddCardsPayload
from app.schemas.finance import (
    BudgetUpsert,
    RecurringCreate,
    SavingsGoalCreate,
    SavingsGoalUpdate,
    TransactionCreate,
    TransferCreate,
)
from app.schemas.focus import FocusStart
from app.schemas.grade import SetGradePayload
from app.schemas.habit import MarkHabitPayload
from app.schemas.memory import MemoryCreate
from app.schemas.note import NoteCreate, NoteUpdate, UpdateNotePayload
from app.schemas.preference import EXTERNAL_WRITE_ACTIONS
from app.schemas.reminder import ReminderCreate, ReminderOut
from app.schemas.task import TaskCreate, TaskOut, TaskUpdate
from app.services.audit import record_audit_log
from app.services.calendar import (
    execute_create_calendar_event,
    execute_delete_calendar_event,
    execute_update_calendar_event,
)
from app.services.card import add_cards, remove_cards
from app.services.change_tools import NAMED_DELETIONS, name_deletion
from app.services.common import ensure_utc, resolve_timezone
from app.services.debt_tools import (
    DEBT_UNDO_ACTIONS,
    DEBT_WRITE_TOOLS,
    describe_debt,
    run_debt_action,
    undo_debt_action,
)
from app.services.event_tools import refuse_own
from app.services.feature_tools import (
    FEATURE_ACTIONS,
    FEATURE_UNDO_ACTIONS,
    undo_feature_action,
)
from app.services.finance import (
    create_savings_goal,
    create_transaction,
    delete_budget,
    delete_savings_goal,
    delete_transaction,
    same_budget,
    to_budget_out,
    to_goal_out,
    to_transaction_out,
    update_savings_goal,
    upsert_budget,
)
from app.services.finance_categories import resolve_category_key
from app.services.finance_recurring import (
    create_recurring_transaction,
    delete_recurring_transaction,
)
from app.services.finance_wallets import (
    create_transfer,
    delete_transfer,
    get_owned_wallet,
    resolve_wallet_for_transaction,
)
from app.services.focus import describe_focus_start, remove_session, start_focus
from app.services.gmail import execute_create_email_draft, execute_send_email
from app.services.grade import check_letter, restore_grade, set_grade
from app.services.habit import find_habit, set_habit_day, today_for
from app.services.habit_tools import describe_mark
from app.services.health_tools import (
    HEALTH_WRITE_TOOLS,
    UNDO_HEALTH,
    run_health_action,
    undo_health_action,
)
from app.services.journal_tools import WRITE_JOURNAL, run_write_journal, undo_write_journal
from app.services.memory import _to_memory_out, create_memory, delete_memory
from app.services.memory_retrieval import compute_local_embedding, find_similar_memory
from app.services.note import add_text, create_note, delete_note, get_note, update_note
from app.services.preference import get_user_preferences
from app.services.reminder import create_reminder, delete_reminder
from app.services.stale_actions import REPLACED, same_wish, why_stale
from app.services.subscription_tools import (
    SUBSCRIPTION_UNDO_ACTIONS,
    SUBSCRIPTION_WRITE_TOOLS,
    describe_subscription,
    run_subscription_action,
    undo_subscription_action,
)
from app.services.task import create_task, delete_task, update_task
from app.services.task_tools import TASK_ACTIONS, describe_task, run_breakdown

ACTION_RISK_LEVEL: dict[str, str] = {
    "create_task": "low",
    "update_task": "low",
    "create_reminder": "low",
    "create_note": "low",
    "update_note": "low",
    "save_memory": "low",
    "save_memory_explicit": "low",
    "mark_habit": "low",
    "start_focus": "low",
    "set_grade": "medium",
    "add_cards": "medium",
    "propose_task_breakdown": "medium",
    "save_memory_implicit": "medium",
    "delete_task": "high",
    "delete_reminder": "high",
    "delete_note": "high",
    "delete_memory": "high",
    "create_calendar_event": "medium",
    "update_calendar_event": "medium",
    "delete_calendar_event": "high",
    "create_email_draft": "medium",
    "send_email": "high",
    "record_transaction": "low",
    "set_budget": "medium",
    "update_savings_goal": "medium",
    "delete_transaction": "high",
    "transfer_between_wallets": "medium",
    "create_recurring_transaction": "medium",
    "create_debt": "low",
    "record_debt_payment": "low",
    "split_bill": "low",
    "delete_debt": "high",
    "create_subscription": "low",
    "mark_subscription": "low",
    "write_journal": "low",
    "log_water": "low",
    "log_sleep": "low",
    "log_weight": "low",
    "record_workout": "low",
    "create_workout": "low",
    "update_workout": "low",
    "delete_workout": "high",
    "set_exercise_load": "low",
    "create_habit": "low",
    "update_habit": "low",
    "delete_habit": "high",
    "add_events": "low",
    "update_event": "low",
    "delete_event": "high",
    "add_classes": "medium",
    "update_class": "low",
    "delete_class": "high",
    "update_transaction": "medium",
    "control_focus": "low",
    "update_reminder": "low",
    "update_debt": "medium",
    "update_subscription": "medium",
    "delete_subscription": "high",
    "update_card": "low",
    "delete_card": "high",
    "update_card_deck": "low",
    "delete_card_deck": "high",
    "set_grade_target": "low",
    "delete_grade": "high",
    "delete_journal": "high",
    "delete_sleep": "high",
    "delete_weight": "high",
    "create_own_goal": "low",
    "update_own_goal": "low",
    "delete_own_goal": "high",
}


def always_asks(action_type: str) -> bool:
    """Whether the user approves each one, whatever the level."""
    return action_type in EXTERNAL_WRITE_ACTIONS or action_type.startswith("delete_")


def _resolve_rule_key(action_type: str, payload: dict[str, Any]) -> str:
    if action_type == "save_memory":
        is_explicit = payload.get("explicit") is True
        return "save_memory_explicit" if is_explicit else "save_memory_implicit"
    return action_type


def runs_without_approval(
    autonomy_rules: dict[str, int], action_type: str, payload: Any
) -> bool:
    if (
        action_type not in ACTION_RISK_LEVEL
        or always_asks(action_type)
        or not isinstance(payload, dict)
    ):
        return False
    return autonomy_rules.get(_resolve_rule_key(action_type, payload), 3) >= 4


_DATETIME_ADAPTER = TypeAdapter(datetime)


def _sanitize_payload(payload: dict[str, Any]) -> dict[str, Any]:
    clean = dict(payload)
    clean.pop("user_id", None)
    return clean


# Actions whose `category` is a finance category.
_CATEGORY_ACTIONS = frozenset(
    {
        "record_transaction",
        "update_transaction",
        "create_recurring_transaction",
        "set_budget",
        "create_subscription",
        "update_subscription",
    }
)


async def _follow_edits(
    db: AsyncSession,
    user_id: str,
    action_type: str,
    stored: dict[str, Any],
    override: dict[str, Any],
    payload: dict[str, Any],
) -> None:
    """Brings along in `payload` what hangs on the values that the user changed on the card."""
    for prefix in ("", "from_", "to_"):
        key = f"{prefix}wallet_id"
        if key not in override or override[key] == stored.get(key):
            continue
        if override[key] is None:
            payload.pop(f"{prefix}wallet_name", None)
            continue
        wallet = await get_owned_wallet(db, user_id, str(override[key]))
        payload[f"{prefix}wallet_name"] = wallet.name
        if not prefix and "currency" in payload:
            if override.get("currency") in (None, stored.get("currency")):
                payload["currency"] = wallet.currency
    category = override.get("category")
    if action_type in _CATEGORY_ACTIONS and category and category != stored.get("category"):
        payload["category"] = await resolve_category_key(db, user_id, str(category))
    if action_type == "propose_task_breakdown" and "project_title" in override:
        if override["project_title"] != stored.get("project_title"):
            payload["rename_main"] = True


def _localize_naive_timestamp(value: Any, user_tz: tzinfo) -> Any:
    if value is None or isinstance(value, bool):
        return value
    try:
        parsed = _DATETIME_ADAPTER.validate_python(value)
    except ValidationError:
        return value
    if parsed.tzinfo is not None:
        return value
    return parsed.replace(tzinfo=user_tz).isoformat()


def _normalize_action_payload_times(
    action_type: str,
    payload: dict[str, Any],
    user_tz: tzinfo,
) -> dict[str, Any]:
    normalized = dict(payload)
    if action_type in ("create_reminder", "update_reminder") and "remind_at" in normalized:
        normalized["remind_at"] = _localize_naive_timestamp(normalized["remind_at"], user_tz)
    elif action_type in (
        "record_transaction",
        "update_transaction",
        "transfer_between_wallets",
    ) and ("occurred_at" in normalized):
        normalized["occurred_at"] = _localize_naive_timestamp(normalized["occurred_at"], user_tz)
    elif action_type == "update_savings_goal" and "target_date" in normalized:
        normalized["target_date"] = _localize_naive_timestamp(normalized["target_date"], user_tz)
    elif action_type in ("create_task", "update_task") and "due_at" in normalized:
        normalized["due_at"] = _localize_naive_timestamp(normalized["due_at"], user_tz)
    elif action_type in ("create_calendar_event", "update_calendar_event"):
        if "start" in normalized:
            normalized["start"] = _localize_naive_timestamp(normalized["start"], user_tz)
        if "end" in normalized:
            normalized["end"] = _localize_naive_timestamp(normalized["end"], user_tz)
    elif action_type == "propose_task_breakdown" and isinstance(normalized.get("tasks"), list):
        new_tasks: list[Any] = []
        for item in normalized["tasks"]:
            if isinstance(item, dict) and "due_at" in item:
                item_copy = dict(item)
                item_copy["due_at"] = _localize_naive_timestamp(item_copy["due_at"], user_tz)
                new_tasks.append(item_copy)
            else:
                new_tasks.append(item)
        normalized["tasks"] = new_tasks
        if "due_at" in normalized:
            normalized["due_at"] = _localize_naive_timestamp(normalized["due_at"], user_tz)
    return normalized


def _validate_reminder_not_in_past(raw_remind_at: Any) -> None:
    if raw_remind_at is None or isinstance(raw_remind_at, bool):
        return
    try:
        parsed = _DATETIME_ADAPTER.validate_python(raw_remind_at)
    except ValidationError:
        return
    remind_utc = ensure_utc(parsed)
    now_utc = datetime.now(UTC)
    if remind_utc is not None and remind_utc <= now_utc:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "REMINDER_IN_PAST",
                "message": (
                    f"remind_at ({remind_utc.isoformat()}) is in the past "
                    f"(current UTC time is {now_utc.isoformat()}). "
                    "Provide a future ISO 8601 timestamp with UTC offset."
                ),
                "details": {
                    "remind_at": remind_utc.isoformat(),
                    "now_utc": now_utc.isoformat(),
                },
            },
        )


def _infer_target_type(action_type: str) -> str:
    if action_type in FEATURE_ACTIONS:
        return FEATURE_ACTIONS[action_type].target_type
    if "task" in action_type:
        return "task"
    if "habit" in action_type:
        return "habit"
    if "focus" in action_type:
        return "focus_session"
    if "grade" in action_type:
        return "grade"
    if "reminder" in action_type:
        return "reminder"
    if "note" in action_type:
        return "note"
    if "card" in action_type:
        return "card_deck"
    if "memory" in action_type:
        return "memory"
    if "calendar" in action_type:
        return "calendar_event"
    if "email" in action_type:
        return "email"
    if "debt" in action_type:
        return "debt"
    if action_type == "split_bill":
        return "bill"
    if "subscription" in action_type:
        return "subscription"
    if action_type == WRITE_JOURNAL:
        return "journal"
    if action_type in HEALTH_WRITE_TOOLS:
        return "health"
    if "recurring" in action_type:
        return "finance_recurring_transaction"
    if "transaction" in action_type:
        return "finance_transaction"
    if "transfer" in action_type:
        return "finance_transfer"
    if "budget" in action_type:
        return "finance_budget"
    if "savings_goal" in action_type or "goal" in action_type:
        return "finance_goal"
    return "unknown"


def to_action_proposal_out(p: ActionProposal) -> ActionProposalOut:
    can_undo = bool(p.status == "executed" and p.undo_payload_json)
    payload = p.payload_json if isinstance(p.payload_json, dict) else {}
    return ActionProposalOut(
        id=p.id,
        user_id=p.user_id,
        conversation_id=p.conversation_id,
        action_type=p.action_type,
        risk_level=p.risk_level,
        payload=payload,
        status=p.status,  # type: ignore[arg-type]
        result=p.result_json,
        can_undo=can_undo,
        created_at=p.created_at,
        updated_at=p.updated_at,
    )


async def _execute_action(
    db: AsyncSession,
    user_id: str,
    action_type: str,
    payload: dict[str, Any],
    *,
    settings: Settings | None = None,
) -> tuple[dict[str, Any], dict[str, Any] | None, str, str | None]:
    try:
        return await _execute_action_inner(
            db, user_id, action_type, payload, settings=settings
        )
    except ValidationError as err:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "INVALID_PAYLOAD",
                "message": "Invalid action payload",
                "details": {
                    "errors": jsonable_encoder(err.errors(), custom_encoder={Exception: str})
                },
            },
        ) from err


async def _execute_action_inner(
    db: AsyncSession,
    user_id: str,
    action_type: str,
    payload: dict[str, Any],
    *,
    settings: Settings | None = None,
) -> tuple[dict[str, Any], dict[str, Any] | None, str, str | None]:
    if action_type in FEATURE_ACTIONS:
        return await FEATURE_ACTIONS[action_type].run(db, user_id, action_type, payload)
    if action_type in DEBT_WRITE_TOOLS:
        return await run_debt_action(db, user_id, action_type, payload)
    if action_type in SUBSCRIPTION_WRITE_TOOLS:
        return await run_subscription_action(db, user_id, action_type, payload)
    if action_type == WRITE_JOURNAL:
        return await run_write_journal(db, user_id, payload)
    if action_type in HEALTH_WRITE_TOOLS:
        return await run_health_action(db, user_id, action_type, payload)

    if action_type == "create_task":
        req = TaskCreate.model_validate(payload)
        out = await create_task(db, user_id, req, record_audit=False, commit=False)
        result = {"task_id": out.id, "task": out.model_dump(mode="json")}
        undo = {"undo_action": "delete_task", "task_id": out.id}
        return result, undo, "task", out.id

    if action_type == "update_task":
        task_id = payload.get("task_id")
        if not task_id or not isinstance(task_id, str):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={"code": "INVALID_PAYLOAD", "message": "task_id is required", "details": {}},
            )
        res = await db.execute(select(Task).where(Task.id == task_id, Task.user_id == user_id))
        existing = res.scalar_one_or_none()
        if existing is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={"code": "TASK_NOT_FOUND", "message": "Task not found", "details": {}},
            )
        prev_snapshot = TaskOut.model_validate(existing).model_dump(mode="json")
        fields = {k: v for k, v in payload.items() if k != "task_id"}
        if fields.get("parent_task_id") == "":
            fields["parent_task_id"] = None
        req = TaskUpdate.model_validate(fields)
        out = await update_task(db, user_id, task_id, req, record_audit=False, commit=False)
        result = {"task_id": out.id, "task": out.model_dump(mode="json")}
        undo = {"undo_action": "restore_task", "task_id": out.id, "previous": prev_snapshot}
        return result, undo, "task", out.id

    if action_type == "delete_task":
        task_id = payload.get("task_id")
        if not task_id or not isinstance(task_id, str):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={"code": "INVALID_PAYLOAD", "message": "task_id is required", "details": {}},
            )
        res = await db.execute(select(Task).where(Task.id == task_id, Task.user_id == user_id))
        existing = res.scalar_one_or_none()
        if existing is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={"code": "TASK_NOT_FOUND", "message": "Task not found", "details": {}},
            )
        snapshot = TaskOut.model_validate(existing).model_dump(mode="json")
        steps = list(
            await db.scalars(
                select(Task).where(Task.parent_task_id == task_id, Task.user_id == user_id)
            )
        )
        with_steps = payload.get("with_steps") is True
        # What becomes of the steps is undone too.
        deleted_steps = []
        for step in steps if with_steps else []:
            linked = await db.scalars(
                select(Reminder.id).where(Reminder.task_id == step.id, Reminder.user_id == user_id)
            )
            below = await db.scalars(
                select(Task.id).where(Task.parent_task_id == step.id, Task.user_id == user_id)
            )
            deleted_steps.append(
                {
                    "task": TaskOut.model_validate(step).model_dump(mode="json"),
                    "subtask_ids": list(below),
                    "reminder_ids": list(linked),
                }
            )
        subtask_ids = [] if with_steps else [step.id for step in steps]
        reminder_ids = list(
            (
                await db.execute(
                    select(Reminder.id).where(
                        Reminder.task_id == task_id, Reminder.user_id == user_id
                    )
                )
            )
            .scalars()
            .all()
        )
        await delete_task(
            db, user_id, task_id, with_steps=with_steps, record_audit=False, commit=False
        )
        result = {"deleted_task_id": task_id, "deleted_steps": len(deleted_steps)}
        undo = {
            "undo_action": "recreate_task",
            "task": snapshot,
            "subtask_ids": subtask_ids,
            "reminder_ids": reminder_ids,
            "steps": deleted_steps,
        }
        return result, undo, "task", task_id

    if action_type == "propose_task_breakdown":
        return await run_breakdown(db, user_id, payload)

    if action_type == "mark_habit":
        mark = MarkHabitPayload.model_validate(payload)
        day = mark.day or await today_for(db, user_id)
        was_done = await set_habit_day(
            db, user_id, mark.habit_id, day, mark.done, shared_only=True, commit=False
        )
        habit = await find_habit(db, user_id, mark.habit_id)
        result = {
            "habit_id": habit.id,
            "name": habit.name,
            "day": day.isoformat(),
            "done": mark.done,
        }
        undo = {
            "undo_action": "restore_habit_day",
            "habit_id": habit.id,
            "day": day.isoformat(),
            "done": was_done,
        }
        return result, undo, "habit", habit.id

    if action_type == "start_focus":
        session = await start_focus(db, user_id, FocusStart.model_validate(payload), commit=False)
        result = {
            "session_id": session.id,
            "title": session.title,
            "course": session.course,
            "minutes": session.planned_minutes,
            "ends_at": session.ends_at.isoformat(),
        }
        undo = {"undo_action": "remove_focus_session", "session_id": session.id}
        return result, undo, "focus_session", session.id

    if action_type == "set_grade":
        grade, before = await set_grade(db, user_id, SetGradePayload.model_validate(payload))
        result = {
            "grade_id": grade.id,
            "course": grade.course,
            "letter": grade.letter,
            "credits": grade.credits,
        }
        undo = {"undo_action": "restore_grade", "grade_id": grade.id, "before": before}
        return result, undo, "grade", grade.id

    if action_type == "create_reminder":
        req = ReminderCreate.model_validate(payload)
        _validate_reminder_not_in_past(req.remind_at)
        out = await create_reminder(db, user_id, req, record_audit=False, commit=False)
        result = {"reminder_id": out.id, "reminder": out.model_dump(mode="json")}
        undo = {"undo_action": "delete_reminder", "reminder_id": out.id}
        return result, undo, "reminder", out.id

    if action_type == "delete_reminder":
        reminder_id = payload.get("reminder_id")
        if not reminder_id or not isinstance(reminder_id, str):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "INVALID_PAYLOAD",
                    "message": "reminder_id is required",
                    "details": {},
                },
            )
        res = await db.execute(
            select(Reminder).where(Reminder.id == reminder_id, Reminder.user_id == user_id)
        )
        existing = res.scalar_one_or_none()
        if existing is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={
                    "code": "REMINDER_NOT_FOUND",
                    "message": "Reminder not found",
                    "details": {},
                },
            )
        snapshot = ReminderOut.model_validate(existing).model_dump(mode="json")
        await delete_reminder(db, user_id, reminder_id, record_audit=False, commit=False)
        result = {"deleted_reminder_id": reminder_id}
        undo = {"undo_action": "recreate_reminder", "reminder": snapshot}
        return result, undo, "reminder", reminder_id

    if action_type == "create_note":
        req = NoteCreate.model_validate(payload)
        if not req.title and not req.body.strip():
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "INVALID_PAYLOAD",
                    "message": "A note needs a title or a text",
                    "details": {},
                },
            )
        out = await create_note(db, user_id, req, record_audit=False, commit=False)
        result = {"note_id": out.id, "title": out.name}
        undo = {"undo_action": "delete_note", "note_id": out.id}
        return result, undo, "note", out.id

    if action_type == "add_cards":
        deck, card_ids, is_new = await add_cards(
            db, user_id, AddCardsPayload.model_validate(payload)
        )
        result = {"deck_id": deck.id, "deck": deck.name, "cards": len(card_ids)}
        undo = {
            "undo_action": "remove_cards",
            "deck_id": deck.id,
            "card_ids": card_ids,
            "with_deck": is_new,
        }
        return result, undo, "card_deck", deck.id

    if action_type == "update_note":
        change = UpdateNotePayload.model_validate(payload)
        before = await get_note(db, user_id, change.note_id)
        fields = change.model_dump(include={"title", "course", "is_pinned"}, exclude_unset=True)
        undo = {
            "undo_action": "restore_note",
            "note_id": change.note_id,
            "previous": {field: getattr(before, field) for field in fields},
        }
        if change.add_text and change.add_text.strip():
            undo["added"] = await add_text(db, user_id, change.note_id, change.add_text)
        out = await update_note(
            db,
            user_id,
            change.note_id,
            NoteUpdate.model_validate(fields),
            record_audit=False,
            commit=False,
        )
        return {"note_id": out.id, "title": out.name}, undo, "note", out.id

    if action_type == "delete_note":
        note_id = str(payload.get("note_id") or "")
        note = await get_note(db, user_id, note_id)
        reminders = (
            await db.execute(
                select(Reminder).where(Reminder.note_id == note_id, Reminder.user_id == user_id)
            )
        ).scalars()
        undo = {
            "undo_action": "recreate_note",
            "note": note.model_dump(
                mode="json",
                include={
                    "id",
                    "title",
                    "body",
                    "course",
                    "is_pinned",
                    "color",
                    "is_archived",
                    "created_at",
                },
            ),
            "reminders": [
                ReminderOut.model_validate(reminder).model_dump(mode="json")
                for reminder in reminders
            ],
        }
        await delete_note(db, user_id, note_id, record_audit=False, commit=False)
        # The photos are gone for good, so a note that had some cannot come back whole.
        return (
            {"deleted_note_id": note_id, "title": note.name},
            None if note.photo_ids else undo,
            "note",
            note_id,
        )

    if action_type in ("save_memory", "save_memory_explicit", "save_memory_implicit"):
        clean = {k: v for k, v in payload.items() if k != "explicit"}
        req = MemoryCreate.model_validate(clean)
        existing_dup = (
            await find_similar_memory(db, user_id, req.content, category=req.category)
            if req.is_active
            else None
        )
        out = await create_memory(db, user_id, req, record_audit=False, commit=False)
        if existing_dup is not None and out.id == existing_dup[0].id:
            result = {
                "memory_id": out.id,
                "memory": out.model_dump(mode="json"),
                "deduplicated": True,
            }
            return result, None, "memory", out.id
        result = {"memory_id": out.id, "memory": out.model_dump(mode="json")}
        undo = {"undo_action": "delete_memory", "memory_id": out.id}
        return result, undo, "memory", out.id

    if action_type == "delete_memory":
        memory_id = payload.get("memory_id")
        if not memory_id or not isinstance(memory_id, str):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "INVALID_PAYLOAD",
                    "message": "memory_id is required",
                    "details": {},
                },
            )
        res = await db.execute(
            select(Memory).where(Memory.id == memory_id, Memory.user_id == user_id)
        )
        existing = res.scalar_one_or_none()
        if existing is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={"code": "MEMORY_NOT_FOUND", "message": "Memory not found", "details": {}},
            )
        snapshot = _to_memory_out(existing).model_dump(mode="json")
        await delete_memory(db, user_id, memory_id, record_audit=False, commit=False)
        result = {"deleted_memory_id": memory_id}
        undo = {"undo_action": "recreate_memory", "memory": snapshot}
        return result, undo, "memory", memory_id

    if action_type == "create_calendar_event":
        cfg = settings or get_settings()
        result = await execute_create_calendar_event(db, user_id, payload, cfg)
        return result, None, "calendar_event", result.get("event_id")

    if action_type == "update_calendar_event":
        cfg = settings or get_settings()
        result = await execute_update_calendar_event(db, user_id, payload, cfg)
        return result, None, "calendar_event", result.get("event_id")

    if action_type == "delete_calendar_event":
        cfg = settings or get_settings()
        result = await execute_delete_calendar_event(db, user_id, payload, cfg)
        return result, None, "calendar_event", result.get("event_id")

    if action_type == "create_email_draft":
        cfg = settings or get_settings()
        result = await execute_create_email_draft(db, user_id, payload, cfg)
        return result, None, "email", result.get("draft_id") or result.get("message_id")

    if action_type == "send_email":
        cfg = settings or get_settings()
        result = await execute_send_email(db, user_id, payload, cfg)
        return result, None, "email", result.get("message_id")

    if action_type == "record_transaction":
        req = TransactionCreate.model_validate(payload)
        out = await create_transaction(db, user_id, req, record_audit=False, commit=False)
        result = {"transaction_id": out.id, "transaction": out.model_dump(mode="json")}
        undo = {"undo_action": "delete_transaction", "transaction_id": out.id}
        return result, undo, "finance_transaction", out.id

    if action_type == "set_budget":
        req = BudgetUpsert.model_validate(payload)
        existing_budget = (
            await db.execute(
                select(FinanceBudget).where(
                    *same_budget(user_id, req.category, req.wallet_id)
                )
            )
        ).scalar_one_or_none()
        prev_snapshot = (
            to_budget_out(existing_budget).model_dump(mode="json")
            if existing_budget is not None
            else None
        )
        out = await upsert_budget(db, user_id, req, record_audit=False, commit=False)
        result = {"budget_id": out.id, "budget": out.model_dump(mode="json")}
        undo = {"undo_action": "restore_budget", "budget_id": out.id, "previous": prev_snapshot}
        return result, undo, "finance_budget", out.id

    if action_type == "update_savings_goal":
        goal_id = payload.get("goal_id")
        if goal_id and isinstance(goal_id, str):
            existing_goal = (
                await db.execute(
                    select(FinanceGoal).where(
                        FinanceGoal.id == goal_id,
                        FinanceGoal.user_id == user_id,
                    )
                )
            ).scalar_one_or_none()
            if existing_goal is None:
                raise HTTPException(
                    status_code=status.HTTP_404_NOT_FOUND,
                    detail={
                        "code": "GOAL_NOT_FOUND",
                        "message": "Savings goal not found",
                        "details": {},
                    },
                )
            prev_snapshot = to_goal_out(existing_goal).model_dump(mode="json")
            fields = {k: v for k, v in payload.items() if k != "goal_id"}
            req = SavingsGoalUpdate.model_validate(fields)
            out = await update_savings_goal(
                db, user_id, goal_id, req, record_audit=False, commit=False
            )
            result = {"goal_id": out.id, "goal": out.model_dump(mode="json")}
            undo = {
                "undo_action": "restore_savings_goal",
                "goal_id": out.id,
                "previous": prev_snapshot,
            }
            return result, undo, "finance_goal", out.id
        req_create = SavingsGoalCreate.model_validate(payload)
        out = await create_savings_goal(db, user_id, req_create, record_audit=False, commit=False)
        result = {"goal_id": out.id, "goal": out.model_dump(mode="json")}
        undo = {"undo_action": "restore_savings_goal", "goal_id": out.id, "previous": None}
        return result, undo, "finance_goal", out.id

    if action_type == "transfer_between_wallets":
        req = TransferCreate.model_validate(payload)
        out = await create_transfer(db, user_id, req, record_audit=False, commit=False)
        result = {"transfer_id": out.id, "transfer": out.model_dump(mode="json")}
        undo = {"undo_action": "delete_transfer", "transfer_id": out.id}
        return result, undo, "finance_transfer", out.id

    if action_type == "create_recurring_transaction":
        req = RecurringCreate.model_validate(payload)
        out = await create_recurring_transaction(
            db, user_id, req, record_audit=False, commit=False
        )
        result = {"recurring_id": out.id, "recurring": out.model_dump(mode="json")}
        undo = {"undo_action": "delete_recurring_transaction", "recurring_id": out.id}
        return result, undo, "finance_recurring_transaction", out.id

    if action_type == "delete_transaction":
        tx_id = payload.get("transaction_id")
        if not tx_id or not isinstance(tx_id, str):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "INVALID_PAYLOAD",
                    "message": "transaction_id is required",
                    "details": {},
                },
            )
        existing_tx = (
            await db.execute(
                select(FinanceTransaction).where(
                    FinanceTransaction.id == tx_id,
                    FinanceTransaction.user_id == user_id,
                )
            )
        ).scalar_one_or_none()
        if existing_tx is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={
                    "code": "TRANSACTION_NOT_FOUND",
                    "message": "Transaction not found",
                    "details": {},
                },
            )
        snapshot = to_transaction_out(existing_tx).model_dump(mode="json")
        if existing_tx.recurring_occurrence_date is not None:
            snapshot["recurring_occurrence_date"] = (
                existing_tx.recurring_occurrence_date.isoformat()
            )
        await delete_transaction(db, user_id, tx_id, record_audit=False, commit=False)
        result = {"deleted_transaction_id": tx_id}
        undo = {"undo_action": "recreate_transaction", "transaction": snapshot}
        return result, undo, "finance_transaction", tx_id

    raise HTTPException(
        status_code=status.HTTP_400_BAD_REQUEST,
        detail={
            "code": "UNSUPPORTED_ACTION_TYPE",
            "message": f"Action type '{action_type}' is not supported",
            "details": {},
        },
    )


def _parse_day(value: str | None) -> date | None:
    return date.fromisoformat(value) if value else None


async def _find_note(db: AsyncSession, user_id: str, note_id: str | None) -> Note | None:
    query = select(Note).where(Note.id == note_id, Note.user_id == user_id)
    return (await db.execute(query)).scalar_one_or_none()


async def _recreate_reminder(db: AsyncSession, user_id: str, snap: dict[str, Any]) -> None:
    r_id = snap.get("id")
    res = await db.execute(select(Reminder).where(Reminder.id == r_id, Reminder.user_id == user_id))
    if res.scalar_one_or_none() is not None:
        return
    note_id = snap.get("note_id")
    if note_id and await _find_note(db, user_id, note_id) is None:
        note_id = None
    debt_id = snap.get("debt_id")
    if debt_id and await db.get(Debt, debt_id) is None:
        debt_id = None
    recurring_id = snap.get("recurring_id")
    if recurring_id and await db.get(FinanceRecurringTransaction, recurring_id) is None:
        recurring_id = None
    remind_val = snap.get("remind_at")
    remind_dt = ensure_utc(datetime.fromisoformat(remind_val)) if remind_val else datetime.now(UTC)
    db.add(
        Reminder(
            id=r_id,
            user_id=user_id,
            task_id=snap.get("task_id"),
            note_id=note_id,
            debt_id=debt_id,
            recurring_id=recurring_id,
            title=snap.get("title", "Reminder"),
            remind_at=remind_dt,
            recurrence_rule=snap.get("recurrence_rule"),
            status=snap.get("status", "scheduled"),
        )
    )


async def _restore_task(
    db: AsyncSession, user_id: str, task_id: str, prev: dict[str, Any]
) -> None:
    res = await db.execute(select(Task).where(Task.id == task_id, Task.user_id == user_id))
    existing = res.scalar_one_or_none()
    if existing is None:
        return
    fields = ("title", "description", "status", "priority", "project_tag", "kind", "step_order")
    for field in fields:
        if field in prev:
            setattr(existing, field, prev[field])
    if "due_at" in prev:
        due_val = prev["due_at"]
        existing.due_at = ensure_utc(datetime.fromisoformat(due_val)) if due_val else None
    if "parent_task_id" in prev:
        parent = prev["parent_task_id"]
        # The main task may be gone by now.
        is_there = parent is not None and await db.get(Task, parent) is not None
        existing.parent_task_id = parent if is_there else None
    if "given_on" in prev:
        existing.given_on = _parse_day(prev["given_on"])
    if prev.get("completed_at"):
        existing.completed_at = datetime.fromisoformat(prev["completed_at"])


async def _recreate_task(db: AsyncSession, user_id: str, kept: dict[str, Any]) -> None:
    """Makes a deleted task again, with what was linked to it."""
    snap = kept.get("task", {})
    t_id = snap.get("id")
    res = await db.execute(select(Task).where(Task.id == t_id, Task.user_id == user_id))
    if res.scalar_one_or_none() is None:
        due_val = snap.get("due_at")
        due_dt = ensure_utc(datetime.fromisoformat(due_val)) if due_val else None
        new_task = Task(
            id=t_id,
            user_id=user_id,
            title=snap.get("title", "Untitled"),
            description=snap.get("description"),
            status=snap.get("status", "todo"),
            priority=snap.get("priority", "medium"),
            due_at=due_dt,
            project_tag=snap.get("project_tag"),
            parent_task_id=snap.get("parent_task_id"),
            kind=snap.get("kind", "task"),
            given_on=_parse_day(snap.get("given_on")),
            step_order=snap.get("step_order"),
        )
        if snap.get("completed_at"):
            new_task.completed_at = datetime.fromisoformat(snap["completed_at"])
        db.add(new_task)
        await db.flush()
    subtask_ids = kept.get("subtask_ids") or []
    if subtask_ids and t_id:
        await db.execute(
            update(Task)
            .where(
                Task.id.in_(subtask_ids),
                Task.user_id == user_id,
                Task.parent_task_id.is_(None),
            )
            .values(parent_task_id=t_id)
        )
    reminder_ids = kept.get("reminder_ids") or []
    if reminder_ids and t_id:
        await db.execute(
            update(Reminder)
            .where(
                Reminder.id.in_(reminder_ids),
                Reminder.user_id == user_id,
                Reminder.task_id.is_(None),
            )
            .values(task_id=t_id)
        )


async def _perform_undo(
    db: AsyncSession,
    user_id: str,
    undo_payload: dict[str, Any],
) -> tuple[str, str | None]:
    undo_action = undo_payload.get("undo_action")

    if undo_action in FEATURE_UNDO_ACTIONS:
        return await undo_feature_action(db, user_id, undo_payload)
    if undo_action in DEBT_UNDO_ACTIONS:
        return await undo_debt_action(db, user_id, undo_payload)
    if undo_action in SUBSCRIPTION_UNDO_ACTIONS:
        return await undo_subscription_action(db, user_id, undo_payload)
    if undo_action == "restore_journal":
        return await undo_write_journal(db, user_id, undo_payload)
    if undo_action == UNDO_HEALTH:
        return await undo_health_action(db, user_id, undo_payload)

    if undo_action == "delete_task":
        task_id = undo_payload.get("task_id")
        if task_id:
            res = await db.execute(select(Task).where(Task.id == task_id, Task.user_id == user_id))
            if res.scalar_one_or_none() is not None:
                await delete_task(db, user_id, task_id, record_audit=False, commit=False)
        return "task", task_id

    if undo_action == "restore_task":
        task_id = undo_payload.get("task_id")
        if task_id:
            await _restore_task(db, user_id, task_id, undo_payload.get("previous", {}))
        return "task", task_id

    if undo_action == "undo_breakdown":
        for previous in undo_payload["before"]:
            await _restore_task(db, user_id, previous["id"], previous)
        for task_id in undo_payload["task_ids"]:
            if await db.get(Task, task_id) is not None:
                await delete_task(db, user_id, task_id, record_audit=False, commit=False)
        return "task", None

    if undo_action == "recreate_task":
        await _recreate_task(db, user_id, undo_payload)
        for step in undo_payload.get("steps") or []:
            await _recreate_task(db, user_id, step)
        t_id = undo_payload.get("task", {}).get("id")
        return "task", t_id

    if undo_action == "restore_habit_day":
        habit_id = undo_payload["habit_id"]
        try:
            await set_habit_day(
                db,
                user_id,
                habit_id,
                date.fromisoformat(undo_payload["day"]),
                undo_payload["done"],
                commit=False,
            )
        except HTTPException as error:
            if error.status_code != status.HTTP_404_NOT_FOUND:
                raise
        return "habit", habit_id

    if undo_action == "remove_focus_session":
        await remove_session(db, user_id, undo_payload["session_id"])
        return "focus_session", undo_payload["session_id"]

    if undo_action == "restore_grade":
        try:
            await restore_grade(db, user_id, undo_payload["grade_id"], undo_payload["before"])
        except HTTPException as error:
            if error.status_code != status.HTTP_404_NOT_FOUND:
                raise
        return "grade", undo_payload["grade_id"]

    if undo_action == "delete_tasks":
        task_ids = undo_payload.get("task_ids", [])
        for tid in task_ids:
            res = await db.execute(select(Task).where(Task.id == tid, Task.user_id == user_id))
            if res.scalar_one_or_none() is not None:
                await delete_task(db, user_id, tid, record_audit=False, commit=False)
        return "task", None

    if undo_action == "delete_reminder":
        r_id = undo_payload.get("reminder_id")
        if r_id:
            res = await db.execute(
                select(Reminder).where(Reminder.id == r_id, Reminder.user_id == user_id)
            )
            if res.scalar_one_or_none() is not None:
                await delete_reminder(db, user_id, r_id, record_audit=False, commit=False)
        return "reminder", r_id

    if undo_action == "recreate_reminder":
        snap = undo_payload.get("reminder", {})
        await _recreate_reminder(db, user_id, snap)
        return "reminder", snap.get("id")

    if undo_action == "remove_cards":
        deck_id = undo_payload["deck_id"]
        await remove_cards(
            db,
            user_id,
            deck_id,
            undo_payload["card_ids"],
            with_deck=undo_payload["with_deck"],
        )
        return "card_deck", deck_id

    if undo_action == "delete_note":
        n_id = undo_payload["note_id"]
        if await _find_note(db, user_id, n_id) is not None:
            await delete_note(db, user_id, n_id, record_audit=False, commit=False)
        return "note", n_id

    if undo_action == "restore_note":
        n_id = undo_payload["note_id"]
        note = await _find_note(db, user_id, n_id)
        if note is not None:
            for field, value in undo_payload["previous"].items():
                setattr(note, field, value)
            # Only what was added goes. Text that the user changed since then stays.
            added = undo_payload.get("added")
            if added and added in note.body:
                before, _, after = note.body.rpartition(added)
                note.body = before + after
        return "note", n_id

    if undo_action == "recreate_note":
        snap = undo_payload["note"]
        if await _find_note(db, user_id, snap["id"]) is None:
            created_at = datetime.fromisoformat(snap["created_at"])
            db.add(Note(**{**snap, "created_at": created_at}, user_id=user_id))
            await db.flush()
            for reminder in undo_payload["reminders"]:
                await _recreate_reminder(db, user_id, reminder)
        return "note", snap["id"]

    if undo_action == "delete_memory":
        m_id = undo_payload.get("memory_id")
        if m_id:
            res = await db.execute(
                select(Memory).where(Memory.id == m_id, Memory.user_id == user_id)
            )
            if res.scalar_one_or_none() is not None:
                await delete_memory(db, user_id, m_id, record_audit=False, commit=False)
        return "memory", m_id

    if undo_action == "recreate_memory":
        snap = undo_payload.get("memory", {})
        m_id = snap.get("id")
        res = await db.execute(select(Memory).where(Memory.id == m_id, Memory.user_id == user_id))
        if res.scalar_one_or_none() is None:
            content = snap.get("content", "")
            tags = snap.get("tags", [])
            new_mem = Memory(
                id=m_id,
                user_id=user_id,
                category=snap.get("category", "persistent"),
                content=content,
                tags_json=tags,
                is_active=snap.get("is_active", True),
                source_message_id=snap.get("source_message_id"),
                embedding_json=compute_local_embedding(content, tags),
            )
            db.add(new_mem)
        return "memory", m_id

    if undo_action == "delete_transaction":
        tx_id = undo_payload.get("transaction_id")
        if tx_id:
            res = await db.execute(
                select(FinanceTransaction).where(
                    FinanceTransaction.id == tx_id,
                    FinanceTransaction.user_id == user_id,
                )
            )
            if res.scalar_one_or_none() is not None:
                await delete_transaction(db, user_id, tx_id, record_audit=False, commit=False)
        return "finance_transaction", tx_id

    if undo_action == "delete_transfer":
        tr_id = undo_payload.get("transfer_id")
        if tr_id:
            res = await db.execute(
                select(FinanceTransfer).where(
                    FinanceTransfer.id == tr_id,
                    FinanceTransfer.user_id == user_id,
                )
            )
            if res.scalar_one_or_none() is not None:
                await delete_transfer(db, user_id, tr_id, record_audit=False, commit=False)
        return "finance_transfer", tr_id

    if undo_action == "delete_recurring_transaction":
        rec_id = undo_payload.get("recurring_id")
        if rec_id:
            res = await db.execute(
                select(FinanceRecurringTransaction).where(
                    FinanceRecurringTransaction.id == rec_id,
                    FinanceRecurringTransaction.user_id == user_id,
                )
            )
            if res.scalar_one_or_none() is not None:
                await delete_recurring_transaction(
                    db, user_id, rec_id, record_audit=False, commit=False
                )
        return "finance_recurring_transaction", rec_id

    if undo_action == "recreate_transaction":
        snap = undo_payload.get("transaction", {})
        tx_id = snap.get("id")
        res = await db.execute(
            select(FinanceTransaction).where(
                FinanceTransaction.id == tx_id,
                FinanceTransaction.user_id == user_id,
            )
        )
        if res.scalar_one_or_none() is None:
            occ_val = snap.get("occurred_at")
            occ_dt = ensure_utc(datetime.fromisoformat(occ_val)) if occ_val else utcnow()
            snap_wallet_id = snap.get("wallet_id")
            snap_currency = snap.get("currency", "IDR")
            resolved_wallet: FinanceWallet | None = None
            if snap_wallet_id and isinstance(snap_wallet_id, str):
                resolved_wallet = (
                    await db.execute(
                        select(FinanceWallet).where(
                            FinanceWallet.id == snap_wallet_id,
                            FinanceWallet.user_id == user_id,
                        )
                    )
                ).scalar_one_or_none()
            if resolved_wallet is not None:
                wallet_id = resolved_wallet.id
                currency = resolved_wallet.currency
            else:
                fallback_wallet, currency = await resolve_wallet_for_transaction(
                    db,
                    user_id,
                    wallet_id=None,
                    currency=snap_currency,
                    currency_explicit=True,
                )
                wallet_id = fallback_wallet.id
            recurring_id: str | None = None
            occurrence_date: date | None = None
            if snap.get("recurring_id") and snap.get("recurring_occurrence_date"):
                recurring_id = (
                    await db.execute(
                        select(FinanceRecurringTransaction.id).where(
                            FinanceRecurringTransaction.id == snap["recurring_id"],
                            FinanceRecurringTransaction.user_id == user_id,
                        )
                    )
                ).scalar_one_or_none()
                if recurring_id is not None:
                    occurrence_date = date.fromisoformat(snap["recurring_occurrence_date"])
            new_tx = FinanceTransaction(
                id=tx_id,
                user_id=user_id,
                wallet_id=wallet_id,
                recurring_id=recurring_id,
                recurring_occurrence_date=occurrence_date,
                tx_type=snap.get("tx_type", "expense"),
                amount=Decimal(str(round(float(snap.get("amount", 0)), 2))).quantize(
                    Decimal("0.01")
                ),
                currency=currency,
                category=snap.get("category", "other"),
                description=snap.get("description", ""),
                occurred_at=occ_dt,
                notes=snap.get("notes"),
                is_loan=snap.get("is_loan", False),
            )
            db.add(new_tx)
        return "finance_transaction", tx_id

    if undo_action == "restore_budget":
        b_id = undo_payload.get("budget_id")
        prev = undo_payload.get("previous")
        if prev is None:
            if b_id:
                res = await db.execute(
                    select(FinanceBudget).where(
                        FinanceBudget.id == b_id,
                        FinanceBudget.user_id == user_id,
                    )
                )
                if res.scalar_one_or_none() is not None:
                    await delete_budget(db, user_id, b_id, record_audit=False, commit=False)
        elif b_id:
            res = await db.execute(
                select(FinanceBudget).where(
                    FinanceBudget.id == b_id,
                    FinanceBudget.user_id == user_id,
                )
            )
            existing = res.scalar_one_or_none()
            if existing is not None:
                existing.monthly_limit = Decimal(
                    str(round(float(prev.get("monthly_limit", 0)), 2))
                ).quantize(Decimal("0.01"))
                existing.currency = prev.get("currency", existing.currency)
        return "finance_budget", b_id

    if undo_action == "restore_savings_goal":
        g_id = undo_payload.get("goal_id")
        prev = undo_payload.get("previous")
        if prev is None:
            if g_id:
                res = await db.execute(
                    select(FinanceGoal).where(
                        FinanceGoal.id == g_id,
                        FinanceGoal.user_id == user_id,
                    )
                )
                if res.scalar_one_or_none() is not None:
                    await delete_savings_goal(db, user_id, g_id, record_audit=False, commit=False)
        elif g_id:
            res = await db.execute(
                select(FinanceGoal).where(
                    FinanceGoal.id == g_id,
                    FinanceGoal.user_id == user_id,
                )
            )
            existing = res.scalar_one_or_none()
            if existing is not None:
                existing.name = prev.get("name", existing.name)
                existing.target_amount = Decimal(
                    str(round(float(prev.get("target_amount", 0)), 2))
                ).quantize(Decimal("0.01"))
                existing.current_amount = Decimal(
                    str(round(float(prev.get("current_amount", 0)), 2))
                ).quantize(Decimal("0.01"))
                existing.currency = prev.get("currency", existing.currency)
                td_val = prev.get("target_date")
                existing.target_date = (
                    ensure_utc(datetime.fromisoformat(td_val)) if td_val else None
                )
                existing.status = prev.get("status", existing.status)
        return "finance_goal", g_id

    return "unknown", None


async def propose_or_execute_action(
    db: AsyncSession,
    user_id: str,
    *,
    action_type: str,
    payload: dict[str, Any],
    conversation_id: str | None = None,
    actor: str = "assistant",
    require_approval: bool = False,
) -> ActionProposalOut:
    if action_type not in ACTION_RISK_LEVEL:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "UNSUPPORTED_ACTION_TYPE",
                "message": f"Action type '{action_type}' is not supported",
                "details": {},
            },
        )

    clean_payload = _sanitize_payload(payload)
    rule_key = _resolve_rule_key(action_type, clean_payload)
    risk_level = ACTION_RISK_LEVEL.get(rule_key, ACTION_RISK_LEVEL[action_type])

    pref = await get_user_preferences(db, user_id)
    level = pref.autonomy_rules.get(rule_key, 3)

    if level <= 1:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail={
                "code": "ACTION_NOT_PERMITTED",
                "message": f"Autonomy level {level} does not permit '{action_type}'",
                "details": {"action_type": action_type, "level": level},
            },
        )

    user_tz, _ = resolve_timezone(pref.timezone)
    clean_payload = _normalize_action_payload_times(action_type, clean_payload, user_tz)
    if action_type in ("create_reminder", "update_reminder"):
        _validate_reminder_not_in_past(clean_payload.get("remind_at"))
    if action_type in ("update_note", "delete_note"):
        # The card names the note, so that the user knows which one it is about.
        note = await get_note(db, user_id, str(clean_payload.get("note_id") or ""))
        clean_payload["note_title"] = note.name
        if action_type == "delete_note" and note.photo_ids:
            clean_payload["photo_count"] = len(note.photo_ids)
    if action_type in TASK_ACTIONS:
        clean_payload = await describe_task(db, user_id, action_type, clean_payload)
    if action_type in NAMED_DELETIONS:
        clean_payload = await name_deletion(db, user_id, action_type, clean_payload)
    if action_type in ("update_calendar_event", "delete_calendar_event"):
        await refuse_own(db, user_id, clean_payload.get("event_id"))
    if action_type in FEATURE_ACTIONS:
        feature = FEATURE_ACTIONS[action_type]
        clean_payload = await feature.describe(db, user_id, action_type, clean_payload)
    if action_type == "mark_habit":
        clean_payload = await describe_mark(db, user_id, clean_payload)
    if action_type in DEBT_WRITE_TOOLS:
        clean_payload = await describe_debt(db, user_id, action_type, clean_payload)
    if action_type in SUBSCRIPTION_WRITE_TOOLS:
        clean_payload = await describe_subscription(db, user_id, action_type, clean_payload)
    if action_type == "add_cards":
        # The user sees the cards before they are stored, so they must be whole.
        wanted = AddCardsPayload.model_validate(clean_payload)
        if wanted.note_id:
            await get_note(db, user_id, wanted.note_id)
        clean_payload = wanted.model_dump(exclude_none=True)
    if action_type == "start_focus":
        # The card says how long and for what.
        clean_payload = await describe_focus_start(db, user_id, clean_payload)
    if action_type == "set_grade":
        await check_letter(db, user_id, SetGradePayload.model_validate(clean_payload).letter)

    if (require_approval or always_asks(action_type)) and level >= 4:
        level = 3

    if level >= 4:
        async with db.begin_nested():
            result_json, undo_payload_json, target_type, target_id = await _execute_action(
                db, user_id, action_type, clean_payload
            )
            proposal = ActionProposal(
                user_id=user_id,
                conversation_id=conversation_id,
                action_type=action_type,
                risk_level=risk_level,
                payload_json=clean_payload,
                status="executed",
                result_json=result_json,
                undo_payload_json=undo_payload_json,
            )
            db.add(proposal)
            await db.flush()
            await record_audit_log(
                db,
                user_id,
                actor=actor,
                action_type=action_type,
                target_type=target_type,
                target_id=target_id,
                status="executed",
                details={"proposal_id": proposal.id, "auto_executed": True},
                commit=False,
            )
        try:
            await db.commit()
        except BaseException:
            await db.rollback()
            raise
        await db.refresh(proposal)
        return to_action_proposal_out(proposal)

    # level in (2, 3): propose only
    async with db.begin_nested():
        proposal = ActionProposal(
            user_id=user_id,
            conversation_id=conversation_id,
            action_type=action_type,
            risk_level=risk_level,
            payload_json=clean_payload,
            status="pending",
            result_json=None,
            undo_payload_json=None,
        )
        db.add(proposal)
        await db.flush()
        target_type = _infer_target_type(action_type)
        await record_audit_log(
            db,
            user_id,
            actor=actor,
            action_type=action_type,
            target_type=target_type,
            target_id=None,
            status="proposed",
            details={"proposal_id": proposal.id},
            commit=False,
        )
    try:
        await db.commit()
    except BaseException:
        await db.rollback()
        raise
    await db.refresh(proposal)
    return to_action_proposal_out(proposal)


# What an executed create action stores: the object under a key, its id under `<key>_id`.
_CREATED_OBJECTS: dict[str, tuple[str, type[Task] | type[Reminder]]] = {
    "create_task": ("task", Task),
    "create_reminder": ("reminder", Reminder),
}


async def _use_current_titles(
    db: AsyncSession, user_id: str, items: list[ActionProposalOut]
) -> None:
    """Replace the title stored at execution with the title the object has now.

    An object that no longer exists keeps the stored title.
    """
    for action_type, (key, model) in _CREATED_OBJECTS.items():
        by_id: dict[str, list[ActionProposalOut]] = {}
        for item in items:
            result = item.result or {}
            object_id = result.get(f"{key}_id")
            if (
                item.action_type == action_type
                and item.status == "executed"
                and isinstance(object_id, str)
                and isinstance(result.get(key), dict)
            ):
                by_id.setdefault(object_id, []).append(item)
        if not by_id:
            continue
        rows = await db.execute(
            select(model.id, model.title).where(model.user_id == user_id, model.id.in_(by_id))
        )
        for object_id, title in rows:
            for item in by_id[object_id]:
                result = item.result or {}
                item.result = {**result, key: {**result[key], "title": title}}


async def close_stale_proposals(db: AsyncSession, user_id: str) -> None:
    """Closes the waiting proposals of a user that no longer matter. Nothing is carried out.

    Commits when it closes one, so call it before other changes are made.
    """
    mine = ActionProposal.user_id == user_id
    waiting = (
        await db.scalars(
            select(ActionProposal)
            .where(mine, ActionProposal.status == "pending")
            .execution_options(populate_existing=True)
        )
    ).all()
    if not waiting:
        return
    # The newest proposal of each wish, whatever became of it.
    newest: dict[tuple[str, str], str] = {}
    since = await db.execute(
        select(ActionProposal.id, ActionProposal.action_type, ActionProposal.payload_json)
        .where(mine, ActionProposal.created_at >= min(row.created_at for row in waiting))
        .order_by(ActionProposal.created_at, ActionProposal.id)
    )
    for proposal_id, action_type, payload in since:
        newest[same_wish(action_type, payload or {})] = proposal_id
    pref = await get_user_preferences(db, user_id)
    zone, _ = resolve_timezone(pref.timezone)
    now = utcnow()
    closed: list[tuple[ActionProposal, str]] = []
    for row in waiting:
        # The same amount can be spent twice.
        is_money = row.action_type == "record_transaction"
        wish = same_wish(row.action_type, row.payload_json or {})
        if not is_money and newest.get(wish, row.id) != row.id:
            closed.append((row, REPLACED))
        elif reason := await why_stale(db, row, zone=zone, now=now):
            closed.append((row, reason))
    if not closed:
        return
    for row, reason in closed:
        claim = await db.execute(
            update(ActionProposal)
            .where(mine, ActionProposal.id == row.id, ActionProposal.status == "pending")
            .values(status="rejected", result_json={"reason": reason}, updated_at=now)
        )
        if claim.rowcount:
            await record_audit_log(
                db,
                user_id,
                actor="system",
                action_type=row.action_type,
                target_type=_infer_target_type(row.action_type),
                target_id=None,
                status="rejected",
                details={"proposal_id": row.id, "reason": reason},
                commit=False,
            )
    await db.commit()


async def list_action_proposals(
    db: AsyncSession,
    user_id: str,
    *,
    status_filter: str | None = None,
    action_type: str | None = None,
    limit: int = 100,
) -> ActionProposalListResponse:
    await close_stale_proposals(db, user_id)
    query = select(ActionProposal).where(ActionProposal.user_id == user_id)
    count_query = (
        select(func.count()).select_from(ActionProposal).where(ActionProposal.user_id == user_id)
    )

    if status_filter is not None:
        query = query.where(ActionProposal.status == status_filter)
        count_query = count_query.where(ActionProposal.status == status_filter)

    if action_type is not None:
        query = query.where(ActionProposal.action_type == action_type)
        count_query = count_query.where(ActionProposal.action_type == action_type)

    total = (await db.execute(count_query)).scalar() or 0
    query = query.order_by(ActionProposal.created_at.desc(), ActionProposal.id.desc()).limit(limit)
    rows = (await db.execute(query)).scalars().all()
    items = [to_action_proposal_out(r) for r in rows]
    await _use_current_titles(db, user_id, items)
    return ActionProposalListResponse(items=items, total=total)


async def list_conversation_actions(
    db: AsyncSession,
    user_id: str,
    conversation_id: str,
    *,
    since: datetime,
    until: datetime | None = None,
) -> list[ActionProposalOut]:
    """Actions of a conversation made from [since] up to, not including, [until], oldest first."""
    await close_stale_proposals(db, user_id)
    query = select(ActionProposal).where(
        ActionProposal.user_id == user_id,
        ActionProposal.conversation_id == conversation_id,
        ActionProposal.created_at >= since,
    )
    if until is not None:
        query = query.where(ActionProposal.created_at < until)
    rows = await db.execute(query.order_by(ActionProposal.created_at, ActionProposal.id))
    items = [to_action_proposal_out(r) for r in rows.scalars().all()]
    await _use_current_titles(db, user_id, items)
    return items


_CLOSED_MESSAGES = {
    "expired": "This request has expired, so nothing was done. Ask for it again if needed",
    "replaced": "A newer request took the place of this one, so nothing was done",
    "gone": "What this request is about is no longer there, so nothing was done",
    "done": "What this request asks for is already done",
}


async def approve_action_proposal(
    db: AsyncSession,
    user_id: str,
    proposal_id: str,
    payload_override: dict[str, Any] | None = None,
    *,
    settings: Settings | None = None,
) -> ActionProposalOut:
    await close_stale_proposals(db, user_id)
    pref = await get_user_preferences(db, user_id)
    user_tz, _ = resolve_timezone(pref.timezone)

    if db.in_transaction() and not (db.new or db.dirty or db.deleted):
        await db.rollback()

    claim = await db.execute(
        update(ActionProposal)
        .where(
            ActionProposal.id == proposal_id,
            ActionProposal.user_id == user_id,
            ActionProposal.status == "pending",
        )
        .values(status="executed", updated_at=utcnow())
    )
    if (claim.rowcount or 0) == 0:
        res = await db.execute(
            select(ActionProposal).where(
                ActionProposal.id == proposal_id,
                ActionProposal.user_id == user_id,
            )
        )
        proposal = res.scalar_one_or_none()
        if proposal is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={
                    "code": "PROPOSAL_NOT_FOUND",
                    "message": "Action proposal not found",
                    "details": {},
                },
            )
        closed = (proposal.result_json or {}).get("reason")
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "INVALID_PROPOSAL_STATE",
                "message": _CLOSED_MESSAGES.get(
                    closed, f"Proposal is in '{proposal.status}' state"
                ),
                "details": {},
            },
        )

    try:
        res = await db.execute(
            select(ActionProposal)
            .where(
                ActionProposal.id == proposal_id,
                ActionProposal.user_id == user_id,
            )
            .execution_options(populate_existing=True)
        )
        proposal = res.scalar_one()

        current_payload = (
            dict(proposal.payload_json) if isinstance(proposal.payload_json, dict) else {}
        )
        if payload_override:
            clean_override = _sanitize_payload(payload_override)
            stored = dict(current_payload)
            current_payload.update(clean_override)
            await _follow_edits(
                db, user_id, proposal.action_type, stored, clean_override, current_payload
            )

        current_payload = _normalize_action_payload_times(
            proposal.action_type, current_payload, user_tz
        )

        result_json, undo_payload_json, target_type, target_id = await _execute_action(
            db, user_id, proposal.action_type, current_payload, settings=settings
        )

        if payload_override or current_payload != proposal.payload_json:
            proposal.payload_json = current_payload
        proposal.status = "executed"
        proposal.result_json = result_json
        proposal.undo_payload_json = undo_payload_json

        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type=proposal.action_type,
            target_type=target_type,
            target_id=target_id,
            status="approved_and_executed",
            details={"proposal_id": proposal.id},
            commit=False,
        )
        await db.commit()
    except BaseException:
        await db.rollback()
        raise

    await db.refresh(proposal)
    return to_action_proposal_out(proposal)


async def reject_action_proposal(
    db: AsyncSession,
    user_id: str,
    proposal_id: str,
    reason: str | None = None,
) -> ActionProposalOut:
    if db.in_transaction() and not (db.new or db.dirty or db.deleted):
        await db.rollback()

    claim = await db.execute(
        update(ActionProposal)
        .where(
            ActionProposal.id == proposal_id,
            ActionProposal.user_id == user_id,
            ActionProposal.status == "pending",
        )
        .values(status="rejected", updated_at=utcnow())
    )
    if (claim.rowcount or 0) == 0:
        res = await db.execute(
            select(ActionProposal).where(
                ActionProposal.id == proposal_id,
                ActionProposal.user_id == user_id,
            )
        )
        proposal = res.scalar_one_or_none()
        if proposal is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={
                    "code": "PROPOSAL_NOT_FOUND",
                    "message": "Action proposal not found",
                    "details": {},
                },
            )
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "INVALID_PROPOSAL_STATE",
                "message": f"Proposal is in '{proposal.status}' state",
                "details": {},
            },
        )

    try:
        res = await db.execute(
            select(ActionProposal)
            .where(
                ActionProposal.id == proposal_id,
                ActionProposal.user_id == user_id,
            )
            .execution_options(populate_existing=True)
        )
        proposal = res.scalar_one()

        details: dict[str, Any] = {"proposal_id": proposal.id}
        if reason:
            details["reason"] = reason

        target_type = _infer_target_type(proposal.action_type)
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type=proposal.action_type,
            target_type=target_type,
            target_id=None,
            status="rejected",
            details=details,
            commit=False,
        )
        await db.commit()
    except BaseException:
        await db.rollback()
        raise

    await db.refresh(proposal)
    return to_action_proposal_out(proposal)


async def undo_action_proposal(
    db: AsyncSession,
    user_id: str,
    proposal_id: str,
) -> ActionProposalOut:
    if db.in_transaction() and not (db.new or db.dirty or db.deleted):
        await db.rollback()

    claim = await db.execute(
        update(ActionProposal)
        .where(
            ActionProposal.id == proposal_id,
            ActionProposal.user_id == user_id,
            ActionProposal.status == "executed",
        )
        .values(status="undone", updated_at=utcnow())
    )
    if (claim.rowcount or 0) == 0:
        res = await db.execute(
            select(ActionProposal).where(
                ActionProposal.id == proposal_id,
                ActionProposal.user_id == user_id,
            )
        )
        proposal = res.scalar_one_or_none()
        if proposal is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={
                    "code": "PROPOSAL_NOT_FOUND",
                    "message": "Action proposal not found",
                    "details": {},
                },
            )
        if proposal.status == "undone":
            return to_action_proposal_out(proposal)
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "INVALID_PROPOSAL_STATE",
                "message": f"Proposal is in '{proposal.status}' state",
                "details": {},
            },
        )

    try:
        res = await db.execute(
            select(ActionProposal)
            .where(
                ActionProposal.id == proposal_id,
                ActionProposal.user_id == user_id,
            )
            .execution_options(populate_existing=True)
        )
        proposal = res.scalar_one()

        if not proposal.undo_payload_json:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "ACTION_NOT_UNDOABLE",
                    "message": "Proposal has no undo information",
                    "details": {},
                },
            )

        target_type, target_id = await _perform_undo(db, user_id, proposal.undo_payload_json)

        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type=f"undo:{proposal.action_type}",
            target_type=target_type,
            target_id=target_id,
            status="undone",
            details={"proposal_id": proposal.id},
            commit=False,
        )
        await db.commit()
    except BaseException:
        await db.rollback()
        raise

    await db.refresh(proposal)
    return to_action_proposal_out(proposal)
