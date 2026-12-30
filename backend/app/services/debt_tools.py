"""What the assistant can do with debts: its tools, and how they are carried out and undone."""

from typing import Any

from fastapi import HTTPException, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.schemas.debt import (
    BillCreate,
    DebtCreate,
    DeleteDebtPayload,
    PaymentCreate,
    RecordPaymentPayload,
)
from app.services import debt as debts
from app.services.finance_wallets import resolve_wallet_for_transaction

_WALLET = {
    "type": "string",
    "description": (
        "Name or ID of the wallet, only when the user says that the money also moves in it. "
        "Leave out otherwise"
    ),
}
_DAY = {"type": "string", "description": "Date (YYYY-MM-DD), today if left out"}

DEBT_TOOLS: list[dict[str, Any]] = [
    {
        "name": "list_debts",
        "description": (
            "List who owes the user money (direction 'lent') and whom the user owes "
            "('borrowed'), with what is left, the payments, the promised day and shared bills."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "include_settled": {
                    "type": "boolean",
                    "description": "Also those that are fully paid",
                }
            },
        },
    },
    {
        "name": "create_debt",
        "description": (
            "Write down that the user lent money to a person or borrowed some. "
            "Nobody gets a message about it."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "person": {"type": "string", "description": "Name of the other person"},
                "direction": {
                    "type": "string",
                    "enum": ["lent", "borrowed"],
                    "description": "lent: the person owes the user. borrowed: the user owes",
                },
                "amount": {"type": "number", "description": "Positive amount"},
                "note": {"type": "string", "description": "What it was for"},
                "occurred_on": _DAY,
                "promised_on": {
                    "type": "string",
                    "description": "Date (YYYY-MM-DD) on which it is to be paid back",
                },
                "wallet": _WALLET,
            },
            "required": ["person", "direction", "amount"],
        },
    },
    {
        "name": "record_debt_payment",
        "description": (
            "Record that a debt was paid back, wholly or in part. Find its ID with list_debts."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "debt_id": {"type": "string", "description": "ID of the debt"},
                "amount": {"type": "number", "description": "All that is left if left out"},
                "paid_on": _DAY,
                "wallet": _WALLET,
            },
            "required": ["debt_id"],
        },
    },
    {
        "name": "split_bill",
        "description": (
            "Split a bill that the user paid. The part of each other person becomes a debt. "
            "Without amounts the parts are equal and the user carries what is left over. "
            "With amounts, give own_amount and the amount of everybody; they must add up."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "title": {"type": "string", "description": "What the bill was for"},
                "total": {"type": "number", "description": "The whole bill"},
                "shares": {
                    "type": "array",
                    "description": "The other people, without the user",
                    "items": {
                        "type": "object",
                        "properties": {
                            "person": {"type": "string"},
                            "amount": {"type": "number"},
                        },
                        "required": ["person"],
                    },
                },
                "own_amount": {"type": "number", "description": "The part of the user"},
                "occurred_on": _DAY,
                "wallet": _WALLET,
            },
            "required": ["title", "total", "shares"],
        },
    },
    {
        "name": "delete_debt",
        "description": (
            "Delete a debt with its payments, for one that was written down by mistake. "
            "A debt that was paid back needs record_debt_payment instead."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "debt_id": {"type": "string", "description": "ID of the debt"},
                "delete_transactions": {
                    "type": "boolean",
                    "description": (
                        "Whether its transactions in the wallets go too. Ask the user when "
                        "there are any"
                    ),
                },
                "reason": {"type": "string", "description": "Reason for deletion"},
            },
            "required": ["debt_id"],
        },
    },
]
DEBT_WRITE_TOOLS = frozenset({"create_debt", "record_debt_payment", "split_bill", "delete_debt"})


async def read_debts(db: AsyncSession, user_id: str, args: dict[str, Any]) -> dict[str, Any]:
    found = await debts.list_debts(db, user_id)
    if args.get("include_settled") is not True:
        found.items = [debt for debt in found.items if debt.remaining > 0]
    # Enough for a question, also for somebody with years of old debts.
    found.items = found.items[:100]
    found.bills = found.bills[:20]
    return found.model_dump(mode="json")


async def describe_debt(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> dict[str, Any]:
    """The payload with what its card needs to show, after a check that it can be done."""
    if action_type in ("create_debt", "split_bill"):
        _, currency = await resolve_wallet_for_transaction(
            db,
            user_id,
            wallet_id=payload.get("wallet_id"),
            currency=None,
            currency_explicit=False,
        )
        return {**payload, "currency": currency}
    debt = await debts.get_debt(db, user_id, str(payload.get("debt_id") or ""))
    shown = {
        **payload,
        "debt_person": debt.person,
        "debt_direction": debt.direction,
        "currency": debt.currency,
    }
    if action_type == "record_debt_payment":
        shown["amount"] = payload.get("amount") or debt.remaining
    else:
        shown["debt_remaining"] = debt.remaining
        moved = [debt.transaction_id, *(payment.transaction_id for payment in debt.payments)]
        count = sum(link is not None for link in moved)
        if count and payload.get("delete_transactions") is None:
            raise debts.choice_needed(count)
        shown["transaction_count"] = count
    return shown


async def run_debt_action(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> tuple[dict[str, Any], dict[str, Any] | None, str, str | None]:
    if action_type == "create_debt":
        debt = await debts.create_debt(
            db, user_id, DebtCreate.model_validate(payload), record_audit=False, commit=False
        )
        undo = {"undo_action": "delete_debt", "debt_id": debt.id}
        return {"debt_id": debt.id, "debt": debt.model_dump(mode="json")}, undo, "debt", debt.id
    if action_type == "record_debt_payment":
        paid = RecordPaymentPayload.model_validate(payload)
        debt, payment_id = await debts.add_payment(
            db,
            user_id,
            paid.debt_id,
            PaymentCreate(amount=paid.amount, paid_on=paid.paid_on, wallet_id=paid.wallet_id),
            record_audit=False,
            commit=False,
        )
        undo = {
            "undo_action": "delete_debt_payment",
            "debt_id": debt.id,
            "payment_id": payment_id,
        }
        return {"debt_id": debt.id, "debt": debt.model_dump(mode="json")}, undo, "debt", debt.id
    if action_type == "split_bill":
        bill = await debts.create_bill(
            db, user_id, BillCreate.model_validate(payload), record_audit=False, commit=False
        )
        undo = {"undo_action": "delete_bill", "bill_id": bill.id}
        return {"bill_id": bill.id, "bill": bill.model_dump(mode="json")}, undo, "bill", bill.id
    gone = DeleteDebtPayload.model_validate(payload)
    await debts.delete_debt(
        db,
        user_id,
        gone.debt_id,
        delete_transactions=gone.delete_transactions,
        record_audit=False,
        commit=False,
    )
    # Its payments and transactions are gone for good.
    return {"deleted_debt_id": gone.debt_id}, None, "debt", gone.debt_id


async def undo_debt_action(
    db: AsyncSession, user_id: str, undo: dict[str, Any]
) -> tuple[str, str | None]:
    try:
        return await _undo(db, user_id, undo)
    except HTTPException as error:
        # The user deleted it in the meantime.
        if error.status_code != status.HTTP_404_NOT_FOUND:
            raise
    return "debt", undo.get("debt_id") or undo.get("bill_id")


async def _undo(
    db: AsyncSession, user_id: str, undo: dict[str, Any]
) -> tuple[str, str | None]:
    if undo["undo_action"] == "delete_bill":
        bill = await debts.get_bill(db, user_id, undo["bill_id"])
        debts.reject_undo_after_payment(bill.shares)
        await debts.delete_bill(
            db,
            user_id,
            undo["bill_id"],
            delete_transactions=True,
            record_audit=False,
            commit=False,
        )
        return "bill", undo["bill_id"]
    if undo["undo_action"] == "delete_debt_payment":
        await debts.delete_payment(
            db,
            user_id,
            undo["debt_id"],
            undo["payment_id"],
            record_audit=False,
            commit=False,
        )
    else:
        debts.reject_undo_after_payment([await debts.get_debt(db, user_id, undo["debt_id"])])
        await debts.delete_debt(
            db,
            user_id,
            undo["debt_id"],
            delete_transactions=True,
            record_audit=False,
            commit=False,
        )
    return "debt", undo["debt_id"]


DEBT_UNDO_ACTIONS = frozenset({"delete_bill", "delete_debt", "delete_debt_payment"})
