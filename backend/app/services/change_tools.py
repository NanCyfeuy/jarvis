"""How the assistant changes reminders, debts, subscriptions, flash cards and grades."""

from datetime import UTC, datetime, timedelta
from typing import Any

from pydantic import TypeAdapter, ValidationError
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.card import Card, CardDeck
from app.models.class_schedule import Semester
from app.models.debt import Debt, DebtPayment
from app.models.finance import (
    FinanceRecurringTransaction,
    FinanceTransaction,
    FinanceWallet,
)
from app.models.grade import CourseGrade, GradeSettings
from app.models.memory import Memory
from app.models.productivity import Reminder
from app.schemas.card import CardUpdate, DeckUpdate
from app.schemas.debt import DebtUpdate
from app.schemas.grade import TargetIn
from app.schemas.reminder import ReminderUpdate
from app.schemas.subscription import SubscriptionUpdate
from app.services import card as cards
from app.services import debt as debts
from app.services import grade as grades
from app.services import subscription as subscriptions
from app.services.common import ensure_utc
from app.services.kept_rows import KeptRow, changed, deleted, made, undo_rows
from app.services.reminder import get_user_zone, update_reminder
from app.services.tool_targets import (
    given_fields,
    new_values,
    only_changes,
    pick,
    tool_error,
)

_DAY = {"type": "string", "description": "YYYY-MM-DD"}
# A bigger deck would make the undo too large to keep.
_MOST_KEPT_CARDS = 500

IN_MINUTES = {
    "type": "number",
    "description": (
        "Instead of remind_at, for a time counted from now: 3 for in three minutes, 120 for in "
        "two hours. Never add it up yourself"
    ),
}
_MOST_MINUTES = 366 * 24 * 60


def with_reminder_time(payload: dict[str, Any]) -> dict[str, Any]:
    """The payload with `remind_at` in place of `in_minutes`, which the model may add up wrong."""
    clean = {key: value for key, value in payload.items() if key != "in_minutes"}
    minutes = payload.get("in_minutes")
    if minutes is None:
        return clean
    if isinstance(minutes, bool) or not isinstance(minutes, int | float | str):
        raise tool_error("INVALID_PAYLOAD", "in_minutes must be a number")
    try:
        count = float(minutes)
    except ValueError as error:
        raise tool_error("INVALID_PAYLOAD", "in_minutes must be a number") from error
    if not 0 < count <= _MOST_MINUTES:
        raise tool_error("INVALID_PAYLOAD", "in_minutes must be more than 0 and within a year")
    return {**clean, "remind_at": (datetime.now(UTC) + timedelta(minutes=count)).isoformat()}


CHANGE_TOOLS: list[dict[str, Any]] = [
    {
        "name": "update_reminder",
        "description": "Change the text, time or repetition of a reminder, such as to put it off.",
        "parameters": {
            "type": "object",
            "properties": {
                "reminder": {"type": "string", "description": "ID, or its text"},
                "title": {"type": "string", "description": "New text"},
                "remind_at": {
                    "type": "string",
                    "description": "Future ISO 8601 timestamp with UTC offset",
                },
                "in_minutes": IN_MINUTES,
                "recurrence_rule": {
                    "type": "string",
                    "description": "As for create_reminder; empty for no repetition",
                },
            },
            "required": ["reminder"],
        },
    },
    {
        "name": "update_debt",
        "description": (
            "Correct a debt, such as a wrong amount or a new promised day. Money that was paid "
            "back needs record_debt_payment."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "debt": {"type": "string", "description": "ID, or the person"},
                "person": {"type": "string", "description": "New name"},
                "amount": {"type": "number", "description": "The whole debt"},
                "note": {"type": "string"},
                "occurred_on": _DAY,
                "promised_on": {**_DAY, "description": "YYYY-MM-DD, empty for none"},
            },
            "required": ["debt"],
        },
    },
    {
        "name": "update_subscription",
        "description": "Change a subscription. To pause it or go on use mark_subscription.",
        "parameters": {
            "type": "object",
            "properties": {
                "subscription": {"type": "string", "description": "Name or ID"},
                "name": {"type": "string", "description": "New name"},
                "amount": {"type": "number", "description": "Per period"},
                "frequency": {
                    "type": "string",
                    "enum": ["daily", "weekly", "monthly", "yearly"],
                },
                "interval": {"type": "integer"},
                "next_due_on": _DAY,
                "wallet": {"type": "string", "description": "Name or ID"},
                "category": {"type": "string"},
                "remind_days": {
                    "type": "integer",
                    "description": "Days before, -1 for no reminder",
                },
            },
            "required": ["subscription"],
        },
    },
    {
        "name": "update_flash_cards",
        "description": "Change one flash card, or the name or category of a deck.",
        "parameters": {
            "type": "object",
            "properties": {
                "card_id": {"type": "string", "description": "ID from read_card_deck"},
                "question": {"type": "string"},
                "answer": {"type": "string"},
                "deck": {"type": "string", "description": "Name or ID, to change the deck"},
                "name": {"type": "string", "description": "New name of the deck"},
                "course": {"type": "string", "description": "Empty for none"},
            },
        },
    },
    {
        "name": "set_grade_target",
        "description": "Set the grade average that the user wants to reach.",
        "parameters": {
            "type": "object",
            "properties": {
                "average": {"type": "number", "description": "Up to 4, 0 for no target"},
                "credits": {
                    "type": "integer",
                    "description": "In how many coming credits, if the user says so",
                },
            },
            "required": ["average"],
        },
    },
]

type _Result = tuple[dict[str, Any], dict[str, Any] | None, str, str]

NAMED_DELETIONS = frozenset({"delete_reminder", "delete_memory", "delete_transaction"})


async def name_deletion(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> dict[str, Any]:
    """The payload with the words of what goes, so that no card asks about what is not there."""
    row: Reminder | Memory | FinanceTransaction | None
    if action_type == "delete_reminder":
        row = await db.get(Reminder, str(payload.get("reminder_id") or ""))
        named = {"reminder_title": row.title} if row else {}
    elif action_type == "delete_memory":
        row = await db.get(Memory, str(payload.get("memory_id") or ""))
        named = {"memory_text": row.content} if row else {}
    else:
        row = await db.get(FinanceTransaction, str(payload.get("transaction_id") or ""))
        named = {"transaction_name": row.description} if row else {}
    if row is None or row.user_id != user_id:
        kind = action_type.removeprefix("delete_")
        raise tool_error(
            f"{kind.upper()}_NOT_FOUND", f"No {kind} has this ID; look it up in the list", 404
        )
    return {**payload, **named}


# Reminders


async def describe_reminder(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> dict[str, Any]:
    ref = payload.get("reminder")
    zone = await get_user_zone(db, user_id)
    rows = await db.scalars(
        select(Reminder)
        .where(
            Reminder.user_id == user_id,
            (Reminder.status == "scheduled") | (Reminder.id == str(ref)),
        )
        .order_by(Reminder.remind_at, Reminder.id)
    )

    def label(reminder: Reminder) -> str:
        moment = ensure_utc(reminder.remind_at)
        assert moment is not None
        return f"{reminder.title} at {moment.astimezone(zone):%Y-%m-%d %H:%M}"

    found = pick(ref, rows.all(), "reminder", name_of=lambda item: item.title, label_of=label)
    if found.recurring_id is not None:
        raise tool_error(
            "REMINDER_OF_SUBSCRIPTION",
            "This reminder follows its subscription. Use update_subscription with remind_days",
            409,
        )
    allowed = {key: payload.get(key) for key in ("title", "remind_at", "recurrence_rule")}
    given = given_fields(allowed, ReminderUpdate, can_be_emptied={"recurrence_rule"})
    if "remind_at" in given:
        given["remind_at"] = ensure_utc(given["remind_at"])
        # One that has rung rings again.
        given["status"] = "scheduled"
    current = {
        "title": found.title,
        "remind_at": ensure_utc(found.remind_at),
        "recurrence_rule": found.recurrence_rule,
        "status": found.status,
    }
    shown = {"reminder_id": found.id, "reminder_title": found.title}
    return {**shown, **only_changes(given, {field: current[field] for field in given})}


async def run_reminder_action(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> _Result:
    found = await db.scalar(
        select(Reminder).where(
            Reminder.id == str(payload.get("reminder_id")), Reminder.user_id == user_id
        )
    )
    if found is None:
        raise tool_error("REMINDER_NOT_FOUND", "Reminder not found", 404)
    # A monthly rule follows the day of the reminder.
    kept = changed(found, "title", "remind_at", "recurrence_rule", "status")
    out = await update_reminder(
        db,
        user_id,
        found.id,
        new_values(payload, ReminderUpdate),
        record_audit=False,
        commit=False,
    )
    result = {"reminder_id": out.id, "reminder": out.model_dump(mode="json")}
    return result, undo_rows([kept], "reminder", out.id), "reminder", out.id


# Debts


async def describe_debt_change(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> dict[str, Any]:
    ref = payload.get("debt")
    rows = (await debts.list_debts(db, user_id)).items
    found = pick(
        ref,
        [debt for debt in rows if debt.remaining > 0 or debt.id == ref],
        "debt",
        name_of=lambda debt: debt.person,
        label_of=lambda debt: (
            f"{debt.person} {debt.direction} {debt.remaining:g} of {debt.amount:g} "
            f"{debt.currency} on {debt.occurred_on}"
        ),
    )
    given = given_fields(payload, DebtUpdate, can_be_emptied={"note", "promised_on"})
    if found.bill_id is not None and given.get("amount", found.amount) != found.amount:
        raise tool_error("PART_OF_BILL", "The parts of a bill must add up to it", 409)
    if given.get("amount", found.paid) < found.paid:
        raise tool_error(
            "DEBT_BELOW_PAID", "The amount is smaller than what was already paid"
        )
    return {
        "debt_id": found.id,
        "debt_person": found.person,
        "debt_direction": found.direction,
        "currency": found.currency,
        **only_changes(given, {field: getattr(found, field) for field in given}),
    }


async def run_debt_change(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> _Result:
    debt = await debts.find_debt(db, user_id, str(payload.get("debt_id")))
    change = new_values(payload, DebtUpdate)
    rows = [changed(debt, *change.model_fields_set)]
    if debt.transaction_id is not None:
        moved = await db.get(FinanceTransaction, debt.transaction_id)
        if moved is not None:
            rows.append(changed(moved, "amount", "description", "occurred_at"))
    # A debt that is settled by the change closes them.
    reminders = await db.scalars(select(Reminder).where(Reminder.debt_id == debt.id))
    rows += [changed(reminder, "status") for reminder in reminders]
    out = await debts.update_debt(db, user_id, debt.id, change, is_tool=True)
    result = {"debt_id": out.id, "debt": out.model_dump(mode="json")}
    return result, undo_rows(rows, "debt", out.id), "debt", out.id


async def check_debt_after_undo(db: AsyncSession, user_id: str, debt_id: str) -> None:
    """What was paid since then must still fit the amount from before."""
    debt = await db.get(Debt, debt_id)
    if debt is None or debt.user_id != user_id:
        return
    paid = select(func.sum(DebtPayment.amount)).where(DebtPayment.debt_id == debt_id)
    if (await db.scalar(paid) or 0) > debt.amount:
        raise tool_error(
            "DEBT_BELOW_PAID", "The amount is smaller than what was already paid"
        )


# Subscriptions


async def _subscription(
    db: AsyncSession, user_id: str, ref: Any
) -> FinanceRecurringTransaction:
    rows = await db.scalars(
        select(FinanceRecurringTransaction)
        .where(
            FinanceRecurringTransaction.user_id == user_id,
            FinanceRecurringTransaction.is_subscription.is_(True),
        )
        .order_by(FinanceRecurringTransaction.created_at, FinanceRecurringTransaction.id)
    )
    return pick(ref, rows.all(), "subscription", name_of=lambda row: row.description)


def _delete_choice(payload: dict[str, Any]) -> bool | None:
    try:
        return TypeAdapter(bool | None).validate_python(payload.get("delete_transactions"))
    except ValidationError as error:
        raise tool_error("INVALID_PAYLOAD", "delete_transactions must be true or false") from error


async def describe_subscription_change(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> dict[str, Any]:
    row = await _subscription(db, user_id, payload.get("subscription"))
    found = await subscriptions.get_subscription(db, user_id, row.id)
    shown = {
        "subscription_id": found.id,
        "subscription_name": found.name,
        "currency": found.currency,
    }
    if action_type == "delete_subscription":
        choice = _delete_choice(payload)
        if found.payment_count and choice is None:
            raise tool_error(
                "SUBSCRIPTION_HAS_TRANSACTIONS",
                "Say whether the payments in the wallets are deleted as well (delete_transactions)",
                409,
            )
        shown = {**shown, "amount": found.amount, "payment_count": found.payment_count}
        return shown if choice is None else {**shown, "delete_transactions": choice}
    allowed = {key: value for key, value in payload.items() if key != "is_active"}
    given = given_fields(allowed, SubscriptionUpdate, can_be_emptied={"remind_days"})
    changes = only_changes(given, {field: getattr(found, field) for field in given})
    if "wallet_id" in changes["before"]:
        names = await db.execute(
            select(FinanceWallet.id, FinanceWallet.name).where(FinanceWallet.user_id == user_id)
        )
        wallets = {wallet_id: name for wallet_id, name in names}
        if changes["wallet_id"] not in wallets:
            raise tool_error("WALLET_NOT_FOUND", "Wallet not found", 404)
        changes["wallet_name"] = wallets[changes["wallet_id"]]
        changes["before"]["wallet_name"] = wallets.get(found.wallet_id)
    return {**shown, **changes}


async def run_subscription_change(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> _Result:
    row = await _subscription(db, user_id, payload.get("subscription_id"))
    result: dict[str, Any] = {"subscription_id": row.id, "name": row.description}
    if action_type == "delete_subscription":
        # Its reminder is made anew when it comes back.
        payments = await db.scalars(
            select(FinanceTransaction).where(FinanceTransaction.recurring_id == row.id)
        )
        with_payments = _delete_choice(payload) is True
        kept = [
            deleted(item) if with_payments else changed(item, "recurring_id") for item in payments
        ]
        rows = [deleted(row), *kept]
        await subscriptions.delete_subscription(
            db,
            user_id,
            row.id,
            delete_transactions=with_payments,
            record_audit=False,
            commit=False,
        )
    else:
        fields = [
            column.key
            for column in FinanceRecurringTransaction.__table__.columns
            if column.key not in ("id", "user_id", "created_at", "updated_at", "last_used_on")
        ]
        rows = [changed(row, *fields)]
        await subscriptions.update_subscription(
            db,
            user_id,
            row.id,
            new_values(payload, SubscriptionUpdate),
            record_audit=False,
            commit=False,
        )
        # Only these, as the next date may move on before it is undone.
        after = changed(row, *fields)["values"]
        old = rows[0]["values"]
        rows[0]["values"] = {field: old[field] for field in fields if old[field] != after[field]}
    return result, undo_rows(rows, "subscription", row.id), "subscription", row.id


# Flash cards


async def describe_cards_change(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> dict[str, Any]:
    if action_type in ("update_card", "delete_card"):
        card_id = str(payload.get("card_id") or payload.get("flash_card") or "")
        card = await cards.find_card(db, user_id, card_id)
        shown = {"card_id": card.id, "card_question": card.question}
        if action_type == "delete_card":
            return {**shown, "card_answer": card.answer}
        texts = given_fields(payload, CardUpdate)
        return {**shown, **only_changes(texts, {field: getattr(card, field) for field in texts})}
    deck = await _deck(db, user_id, payload.get("deck"))
    shown = {"deck_id": deck.id, "deck_name": deck.name}
    if action_type == "delete_card_deck":
        count = await db.scalar(select(func.count()).where(Card.deck_id == deck.id)) or 0
        return {**shown, "card_count": count, "is_final": count > _MOST_KEPT_CARDS}
    given = given_fields(payload, DeckUpdate, can_be_emptied={"course"})
    return {**shown, **only_changes(given, {field: getattr(deck, field) for field in given})}


async def _deck(db: AsyncSession, user_id: str, ref: Any) -> CardDeck:
    rows = await db.scalars(
        select(CardDeck)
        .where(CardDeck.user_id == user_id)
        .order_by(CardDeck.created_at, CardDeck.id)
    )
    return pick(ref, rows.all(), "deck", name_of=lambda deck: deck.name)


async def run_cards_change(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> _Result:
    if action_type in ("update_card", "delete_card"):
        card = await cards.find_card(db, user_id, str(payload.get("card_id")))
        if action_type == "delete_card":
            kept = deleted(card)
            await cards.delete_card(db, user_id, card.id, is_tool=True)
        else:
            text = new_values(payload, CardUpdate)
            kept = changed(card, *text.model_fields_set)
            await cards.update_card(db, user_id, card.id, text, is_tool=True)
        return {"card_id": card.id}, undo_rows([kept], "card", card.id), "card", card.id
    deck = await _deck(db, user_id, payload.get("deck_id"))
    result = {"deck_id": deck.id, "name": deck.name}
    if action_type == "update_card_deck":
        change = new_values(payload, DeckUpdate)
        kept = changed(deck, *change.model_fields_set)
        await cards.update_deck(db, user_id, deck.id, change, is_tool=True)
        undo: dict[str, Any] | None = undo_rows([kept], "card_deck", deck.id)
    else:
        items = (await db.scalars(select(Card).where(Card.deck_id == deck.id))).all()
        is_final = len(items) > _MOST_KEPT_CARDS
        if is_final and not payload.get("is_final"):
            # The card promised an undo.
            raise tool_error("DECK_HAS_GROWN", "The deck has grown since; ask for it again", 409)
        rows = [deleted(deck), *(deleted(item) for item in items)]
        undo = None if is_final else undo_rows(rows, "card_deck", deck.id)
        await cards.delete_deck(db, user_id, deck.id, is_tool=True)
    return result, undo, "card_deck", deck.id


# Grades


async def _grade(db: AsyncSession, user_id: str, ref: Any) -> tuple[CourseGrade, str | None]:
    rows = await db.scalars(
        select(CourseGrade)
        .where(CourseGrade.user_id == user_id)
        .order_by(CourseGrade.created_at, CourseGrade.id)
    )
    found = await db.execute(
        select(Semester.id, Semester.name).where(Semester.user_id == user_id)
    )
    names = {semester_id: name for semester_id, name in found}

    def label(grade: CourseGrade) -> str:
        semester = names.get(grade.semester_id or "", "no semester")
        return f"{grade.course} {grade.letter or 'without a letter'}, {semester}"

    grade = pick(ref, rows.all(), "grade", name_of=lambda item: item.course, label_of=label)
    return grade, names.get(grade.semester_id or "")


async def describe_grade(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> dict[str, Any]:
    if action_type == "delete_grade":
        grade, semester = await _grade(db, user_id, payload.get("grade"))
        return {
            "grade_id": grade.id,
            "grade_course": grade.course,
            "grade_letter": grade.letter,
            "component_count": len(grade.components),
            "semester": semester,
        }
    settings = await db.get(GradeSettings, user_id)
    average = payload.get("average")
    target = None
    if average not in (0, None, ""):
        present = settings.target_credits if settings else None
        target = TargetIn(average=average, credits=payload.get("credits") or present)
    before = settings.target_average if settings else None
    return only_changes(
        {
            "average": float(target.average) if target else None,
            "credits": target.credits if target else None,
        },
        {
            "average": None if before is None else float(before),
            "credits": settings.target_credits if settings else None,
        },
    )


async def run_grade_action(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> _Result:
    if action_type == "delete_grade":
        grade, _ = await _grade(db, user_id, payload.get("grade_id"))
        kept: KeptRow = deleted(grade)
        await grades.delete_grade(db, user_id, grade.id, is_tool=True)
        result: dict[str, Any] = {"grade_id": grade.id, "course": grade.course}
        return result, undo_rows([kept], "grade", grade.id), "grade", grade.id
    settings = await db.get(GradeSettings, user_id)
    present = {
        "average": settings.target_average if settings else None,
        "credits": settings.target_credits if settings else None,
    }
    wanted = {field: payload.get(field, value) or None for field, value in present.items()}
    # Without an average there is no target.
    target = TargetIn.model_validate(wanted) if wanted["average"] else None
    rows = [] if settings is None else [changed(settings, "target_average", "target_credits")]
    await grades.set_target(db, user_id, target, is_tool=True)
    if settings is None:
        stored = await db.get(GradeSettings, user_id)
        assert stored is not None
        rows = [made(stored)]
    result = {"average": float(target.average) if target else None}
    return result, undo_rows(rows, "grade_target", user_id), "grade_target", user_id
