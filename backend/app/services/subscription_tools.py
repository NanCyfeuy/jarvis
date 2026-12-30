"""What the assistant can do with subscriptions, and how that is carried out and undone."""

from datetime import date
from typing import Any

from fastapi import HTTPException, status
from sqlalchemy import update
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.finance import FinanceRecurringTransaction
from app.schemas.subscription import (
    MarkSubscriptionPayload,
    SubscriptionCreate,
    SubscriptionUpdate,
)
from app.services import subscription as subscriptions
from app.services.finance_wallets import resolve_wallet_for_transaction

SUBSCRIPTION_TOOLS: list[dict[str, Any]] = [
    {
        "name": "list_subscriptions",
        "description": (
            "List the user's subscriptions (name, amount, period, next date, when they were last "
            "marked as used) and what they cost per month and per year."
        ),
        "parameters": {"type": "object", "properties": {}},
    },
    {
        "name": "create_subscription",
        "description": (
            "Add a subscription that the user pays regularly, such as streaming or internet. "
            "It is not recorded by itself: the user marks each date as paid."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "name": {"type": "string", "description": "Name of the subscription"},
                "amount": {"type": "number", "description": "Amount per period"},
                "frequency": {
                    "type": "string",
                    "enum": ["daily", "weekly", "monthly", "yearly"],
                },
                "interval": {
                    "type": "integer",
                    "description": "Every so many days, weeks, months or years. 1 if left out",
                },
                "next_due_on": {
                    "type": "string",
                    "description": "Next date (YYYY-MM-DD) on which it is charged",
                },
                "wallet": {"type": "string", "description": "Name or ID of the wallet"},
                "remind_days": {
                    "type": "integer",
                    "description": "Remind this many days before. No reminder if left out",
                },
            },
            "required": ["name", "amount", "frequency", "next_due_on"],
        },
    },
    {
        "name": "mark_subscription",
        "description": (
            "Mark a subscription: 'paid' records the payment of its next date in the wallet, "
            "'skipped' goes on to the date after it without one, 'used' notes that the user "
            "still uses it, 'paused' and 'resumed' stop and continue it. Find its ID with "
            "list_subscriptions."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "subscription_id": {"type": "string", "description": "ID of the subscription"},
                "action": {
                    "type": "string",
                    "enum": ["paid", "skipped", "used", "paused", "resumed"],
                },
            },
            "required": ["subscription_id", "action"],
        },
    },
]
SUBSCRIPTION_WRITE_TOOLS = frozenset({"create_subscription", "mark_subscription"})
SUBSCRIPTION_UNDO_ACTIONS = frozenset(
    {"delete_subscription", "reopen_subscription", "restore_subscription"}
)
_QUIET = {"record_audit": False, "commit": False}


async def read_subscriptions(db: AsyncSession, user_id: str) -> dict[str, Any]:
    found = await subscriptions.list_subscriptions(db, user_id)
    return found.model_dump(mode="json", exclude={"candidates"})


async def describe_subscription(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> dict[str, Any]:
    """The payload with what its card needs to show, after a check that it can be done."""
    if action_type == "create_subscription":
        _, currency = await resolve_wallet_for_transaction(
            db,
            user_id,
            wallet_id=payload.get("wallet_id"),
            currency=None,
            currency_explicit=False,
        )
        return {**payload, "currency": currency}
    found = await subscriptions.get_subscription(
        db, user_id, str(payload.get("subscription_id") or "")
    )
    return {
        **payload,
        "subscription_name": found.name,
        "amount": found.amount,
        "currency": found.currency,
        # An approval that comes later is for this date and not for the one after it.
        "due_on": found.next_due_on.isoformat() if found.next_due_on else None,
    }


async def run_subscription_action(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> tuple[dict[str, Any], dict[str, Any] | None, str, str | None]:
    undo: dict[str, Any]
    if action_type == "create_subscription":
        found = await subscriptions.create_subscription(
            db, user_id, SubscriptionCreate.model_validate(payload), **_QUIET
        )
        undo = {"undo_action": "delete_subscription", "subscription_id": found.id}
    else:
        mark = MarkSubscriptionPayload.model_validate(payload)
        before = await subscriptions.get_subscription(db, user_id, mark.subscription_id)
        due_on = mark.due_on or before.next_due_on
        undo = {"subscription_id": before.id}
        if mark.action in ("paid", "skipped"):
            if due_on is None:
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail={
                        "code": "SUBSCRIPTION_PAUSED",
                        "message": "This subscription has no next date",
                        "details": {},
                    },
                )
            found = await subscriptions.settle_period(
                db, user_id, before.id, due_on, is_paid=mark.action == "paid", **_QUIET
            )
            undo |= {"undo_action": "reopen_subscription", "due_on": due_on.isoformat()}
        else:
            if mark.action == "used":
                found = await subscriptions.mark_used(db, user_id, before.id, **_QUIET)
            else:
                change = SubscriptionUpdate(is_active=mark.action == "resumed")
                found = await subscriptions.update_subscription(
                    db, user_id, before.id, change, **_QUIET
                )
            undo |= {
                "undo_action": "restore_subscription",
                "is_active": before.is_active,
                "last_used_on": before.last_used_on and before.last_used_on.isoformat(),
            }
    result = {"subscription_id": found.id, "subscription": found.model_dump(mode="json")}
    return result, undo, "subscription", found.id


async def undo_subscription_action(
    db: AsyncSession, user_id: str, undo: dict[str, Any]
) -> tuple[str, str | None]:
    subscription_id = undo["subscription_id"]
    try:
        if undo["undo_action"] == "delete_subscription":
            await subscriptions.delete_subscription(db, user_id, subscription_id, **_QUIET)
        elif undo["undo_action"] == "reopen_subscription":
            await subscriptions.reopen_period(
                db, user_id, subscription_id, date.fromisoformat(undo["due_on"]), **_QUIET
            )
        else:
            found = await subscriptions.get_subscription(db, user_id, subscription_id)
            if found.is_active != undo["is_active"]:
                await subscriptions.update_subscription(
                    db,
                    user_id,
                    subscription_id,
                    SubscriptionUpdate(is_active=undo["is_active"]),
                    **_QUIET,
                )
            used = undo.get("last_used_on")
            await db.execute(
                update(FinanceRecurringTransaction)
                .where(
                    FinanceRecurringTransaction.id == subscription_id,
                    FinanceRecurringTransaction.user_id == user_id,
                )
                .values(last_used_on=date.fromisoformat(used) if used else None)
            )
    except HTTPException as error:
        # The user deleted it in the meantime.
        if error.status_code != status.HTTP_404_NOT_FOUND:
            raise
    return "subscription", subscription_id
