"""How the assistant changes a transaction that is there already."""

from typing import Any

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.finance import FinanceTransaction, FinanceWallet
from app.schemas.finance import TransactionUpdate
from app.services.common import ensure_utc
from app.services.finance import reject_change_of_debt, to_transaction_out, update_transaction
from app.services.kept_rows import changed, undo_rows
from app.services.tool_targets import given_fields, new_values, only_changes, tool_error

# These would change the debt that the money belongs to.
_FIXED_FOR_DEBTS = {"amount", "tx_type", "wallet_id"}

TRANSACTION_TOOLS: list[dict[str, Any]] = [
    {
        "name": "update_transaction",
        "description": (
            "Change a stored transaction, such as a wrong amount. Find it with "
            "list_transactions first; the newest comes first. Give only what changes."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "transaction_id": {"type": "string"},
                "amount": {"type": "number", "description": "New positive amount"},
                "description": {"type": "string"},
                "category": {"type": "string"},
                "wallet": {"type": "string", "description": "Name or ID"},
                "tx_type": {"type": "string", "enum": ["expense", "income"]},
                "occurred_at": {
                    "type": "string",
                    "description": "ISO 8601 timestamp with UTC offset",
                },
                "notes": {"type": "string"},
            },
            "required": ["transaction_id"],
        },
    },
]


async def _find(db: AsyncSession, user_id: str, transaction_id: Any) -> FinanceTransaction:
    found = await db.scalar(
        select(FinanceTransaction).where(
            FinanceTransaction.id == str(transaction_id or ""),
            FinanceTransaction.user_id == user_id,
        )
    )
    if found is None:
        raise tool_error(
            "TRANSACTION_NOT_FOUND", "Transaction not found. Use list_transactions", 404
        )
    return found


async def describe_transaction(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> dict[str, Any]:
    found = await _find(db, user_id, payload.get("transaction_id"))
    given = given_fields(payload, TransactionUpdate, can_be_emptied={"notes"})
    # It follows from the wallet.
    given.pop("currency", None)
    if "occurred_at" in given:
        given["occurred_at"] = ensure_utc(given["occurred_at"])
    current = to_transaction_out(found).model_dump()
    changes = only_changes(given, {field: current[field] for field in given})
    if found.is_loan and _FIXED_FOR_DEBTS & changes["before"].keys():
        await reject_change_of_debt(db, found)
    currency = found.currency
    if "wallet_id" in changes["before"]:
        wallets = {
            wallet.id: wallet
            for wallet in await db.scalars(
                select(FinanceWallet).where(FinanceWallet.user_id == user_id)
            )
        }
        if changes["wallet_id"] not in wallets:
            raise tool_error("WALLET_NOT_FOUND", "Wallet not found", 404)
        changes["wallet_name"] = wallets[changes["wallet_id"]].name
        changes["before"]["wallet_name"] = wallets[found.wallet_id].name
        currency = wallets[changes["wallet_id"]].currency
    return {
        "transaction_id": found.id,
        "transaction_name": found.description,
        "currency": currency,
        **changes,
    }


async def run_transaction_action(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> tuple[dict[str, Any], dict[str, Any], str, str]:
    found = await _find(db, user_id, payload.get("transaction_id"))
    change = new_values(payload, TransactionUpdate)
    fields = set(change.model_fields_set)
    if "wallet_id" in fields:
        fields.add("currency")
    kept = changed(found, *fields)
    out = await update_transaction(
        db, user_id, found.id, change, record_audit=False, commit=False
    )
    result = {"transaction_id": out.id, "transaction": out.model_dump(mode="json")}
    undo = undo_rows([kept], "finance_transaction", out.id)
    return result, undo, "finance_transaction", out.id
