import re
from datetime import UTC, datetime, timedelta, tzinfo
from decimal import Decimal
from typing import Any

from fastapi import HTTPException, status
from sqlalchemy import func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.base import utcnow
from app.models.debt import Debt, DebtPayment
from app.models.finance import FinanceBudget, FinanceGoal, FinanceTransaction, FinanceWallet
from app.schemas.finance import (
    _MAX_AMOUNT,
    BudgetListResponse,
    BudgetOut,
    BudgetStatusOut,
    BudgetUpsert,
    CategorySpendingItem,
    FinanceSummaryResponse,
    GoalStatus,
    SavingsGoalCreate,
    SavingsGoalListResponse,
    SavingsGoalOut,
    SavingsGoalUpdate,
    TransactionCreate,
    TransactionListResponse,
    TransactionOut,
    TransactionType,
    TransactionUpdate,
)
from app.services.audit import record_audit_log
from app.services.common import ensure_utc, resolve_timezone
from app.services.finance_wallets import get_owned_wallet, resolve_wallet_for_transaction
from app.services.preference import get_or_create_preference

_MONTH_RE = re.compile(r"^((?:19|20|21)\d{2})-(0[1-9]|1[0-2])$")


def _resolve_month_bounds(month: str, zone: tzinfo) -> tuple[datetime, datetime]:
    match = _MONTH_RE.fullmatch(month.strip())
    if match is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "INVALID_MONTH",
                "message": "month must follow YYYY-MM format",
                "details": {"month": month},
            },
        )
    year = int(match.group(1))
    mon = int(match.group(2))
    start_local = datetime(year, mon, 1, 0, 0, 0, tzinfo=zone)
    next_year = year + 1 if mon == 12 else year
    next_mon = 1 if mon == 12 else mon + 1
    end_local = datetime(next_year, next_mon, 1, 0, 0, 0, tzinfo=zone)
    return start_local.astimezone(UTC), end_local.astimezone(UTC)

_CATEGORY_KEYWORDS: tuple[tuple[str, tuple[str, ...]], ...] = (
    (
        "salary",
        ("gaji", "salary", "bonus", "payroll", "thr"),
    ),
    (
        "food",
        (
            "kopi",
            "coffee",
            "makan",
            "lunch",
            "dinner",
            "breakfast",
            "sarapan",
            "cafe",
            "kafe",
            "food",
            "restoran",
            "restaurant",
            "warteg",
            "bakso",
            "nasi",
            "snack",
            "boba",
            "steak",
            "gofood",
            "grabfood",
        ),
    ),
    (
        "transport",
        (
            "grab",
            "gojek",
            "bensin",
            "bbm",
            "pertamax",
            "pertalite",
            "uber",
            "parkir",
            "parking",
            "transport",
            "toll",
            "tol ",
            "kereta",
            "krl",
            "mrt",
            "lrt",
            "bus",
            "flight",
            "pesawat",
            "taxi",
            "taksi",
            "ojek",
        ),
    ),
    (
        "bills",
        (
            "listrik",
            "pln",
            "wifi",
            "internet",
            "indihome",
            "kos",
            "kost",
            "rent",
            "sewa",
            "tagihan",
            "bill",
            "pdam",
            "pulsa",
            "paket data",
            "asuransi",
            "insurance",
            "bpjs",
        ),
    ),
    (
        "shopping",
        (
            "belanja",
            "shopping",
            "tokopedia",
            "shopee",
            "lazada",
            "supermarket",
            "indomaret",
            "alfamart",
            "groceries",
        ),
    ),
    (
        "health",
        (
            "obat",
            "apotek",
            "dokter",
            "doctor",
            "hospital",
            "rumah sakit",
            "klinik",
            "clinic",
            "vitamin",
            "gym",
            "fitness",
        ),
    ),
    (
        "entertainment",
        (
            "bioskop",
            "cinema",
            "netflix",
            "spotify",
            "youtube",
            "game",
            "steam",
            "konser",
            "concert",
            "hiburan",
        ),
    ),
)


def _to_decimal(value: float | Decimal) -> Decimal:
    return Decimal(str(round(float(value), 2))).quantize(Decimal("0.01"))


def infer_finance_category(description: str, tx_type: str = "expense") -> str:
    text = f" {description.lower().strip()} "
    if tx_type == "income":
        for kw in _CATEGORY_KEYWORDS[0][1]:
            if kw in text:
                return "salary"
    for category, keywords in _CATEGORY_KEYWORDS:
        if tx_type == "expense" and category == "salary":
            continue
        for kw in keywords:
            if kw in text:
                return category
    return "other"


def to_transaction_out(row: FinanceTransaction) -> TransactionOut:
    return TransactionOut(
        id=row.id,
        user_id=row.user_id,
        wallet_id=row.wallet_id,
        recurring_id=row.recurring_id,
        tx_type=row.tx_type,  # type: ignore[arg-type]
        amount=float(row.amount),
        currency=row.currency,
        category=row.category,
        description=row.description,
        occurred_at=ensure_utc(row.occurred_at) or utcnow(),
        notes=row.notes,
        is_loan=row.is_loan,
        created_at=ensure_utc(row.created_at) or utcnow(),
        updated_at=ensure_utc(row.updated_at) or utcnow(),
    )


def to_budget_out(row: FinanceBudget) -> BudgetOut:
    return BudgetOut(
        id=row.id,
        user_id=row.user_id,
        category=row.category,
        wallet_id=row.wallet_id,
        monthly_limit=float(row.monthly_limit),
        currency=row.currency,
        created_at=ensure_utc(row.created_at) or utcnow(),
        updated_at=ensure_utc(row.updated_at) or utcnow(),
    )


def to_goal_out(row: FinanceGoal) -> SavingsGoalOut:
    target = float(row.target_amount)
    current = float(row.current_amount)
    progress = round(min((current / target) * 100.0, 100.0), 1) if target > 0 else 0.0
    return SavingsGoalOut(
        id=row.id,
        user_id=row.user_id,
        name=row.name,
        target_amount=target,
        current_amount=current,
        currency=row.currency,
        target_date=ensure_utc(row.target_date),
        status=row.status,  # type: ignore[arg-type]
        progress_percent=progress,
        created_at=ensure_utc(row.created_at) or utcnow(),
        updated_at=ensure_utc(row.updated_at) or utcnow(),
    )


async def create_transaction(
    db: AsyncSession,
    user_id: str,
    req: TransactionCreate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> TransactionOut:
    currency_explicit = "currency" in req.model_fields_set and req.currency is not None
    wallet, resolved_currency = await resolve_wallet_for_transaction(
        db,
        user_id,
        wallet_id=req.wallet_id,
        currency=req.currency,
        currency_explicit=currency_explicit,
    )
    category = req.category or infer_finance_category(req.description, req.tx_type)
    occurred_at = ensure_utc(req.occurred_at) if req.occurred_at is not None else utcnow()

    tx = FinanceTransaction(
        user_id=user_id,
        wallet_id=wallet.id,
        tx_type=req.tx_type,
        amount=_to_decimal(req.amount),
        currency=resolved_currency,
        category=category,
        description=req.description,
        occurred_at=occurred_at,
        notes=req.notes,
    )
    db.add(tx)
    await db.flush()

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="record_transaction",
            target_type="finance_transaction",
            target_id=tx.id,
            status="success",
            details={
                "wallet_id": tx.wallet_id,
                "tx_type": tx.tx_type,
                "amount": float(tx.amount),
                "currency": tx.currency,
                "category": tx.category,
            },
            commit=False,
        )

    if commit:
        await db.commit()
        await db.refresh(tx)

    return to_transaction_out(tx)


async def list_transactions(
    db: AsyncSession,
    user_id: str,
    *,
    tx_type: TransactionType | None = None,
    category: str | None = None,
    wallet_id: str | None = None,
    month: str | None = None,
    start_date: datetime | None = None,
    end_date: datetime | None = None,
    q: str | None = None,
    limit: int = 100,
    offset: int = 0,
) -> TransactionListResponse:
    query = select(FinanceTransaction).where(FinanceTransaction.user_id == user_id)
    count_query = (
        select(func.count())
        .select_from(FinanceTransaction)
        .where(FinanceTransaction.user_id == user_id)
    )

    if tx_type is not None or (category is not None and category.strip()):
        # Lent money is no expense and has no category of the user.
        query = query.where(FinanceTransaction.is_loan.is_(False))
        count_query = count_query.where(FinanceTransaction.is_loan.is_(False))

    if tx_type is not None:
        query = query.where(FinanceTransaction.tx_type == tx_type)
        count_query = count_query.where(FinanceTransaction.tx_type == tx_type)

    if category is not None and category.strip():
        cat_norm = category.strip().lower()
        query = query.where(FinanceTransaction.category == cat_norm)
        count_query = count_query.where(FinanceTransaction.category == cat_norm)

    if wallet_id is not None and wallet_id.strip():
        wid = wallet_id.strip()
        query = query.where(FinanceTransaction.wallet_id == wid)
        count_query = count_query.where(FinanceTransaction.wallet_id == wid)

    if month is not None:
        pref = await get_or_create_preference(db, user_id)
        zone, _ = resolve_timezone(pref.timezone)
        month_start_utc, month_end_utc = _resolve_month_bounds(month, zone)
        query = query.where(
            FinanceTransaction.occurred_at >= month_start_utc,
            FinanceTransaction.occurred_at < month_end_utc,
        )
        count_query = count_query.where(
            FinanceTransaction.occurred_at >= month_start_utc,
            FinanceTransaction.occurred_at < month_end_utc,
        )

    if start_date is not None:
        start_utc = ensure_utc(start_date)
        query = query.where(FinanceTransaction.occurred_at >= start_utc)
        count_query = count_query.where(FinanceTransaction.occurred_at >= start_utc)

    if end_date is not None:
        end_utc = ensure_utc(end_date)
        query = query.where(FinanceTransaction.occurred_at <= end_utc)
        count_query = count_query.where(FinanceTransaction.occurred_at <= end_utc)

    if q is not None and q.strip():
        q_clean = q.strip()
        escaped = q_clean.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")
        pattern = f"%{escaped}%"
        q_cond = or_(
            FinanceTransaction.description.ilike(pattern, escape="\\"),
            FinanceTransaction.notes.ilike(pattern, escape="\\"),
        )
        query = query.where(q_cond)
        count_query = count_query.where(q_cond)

    total = int((await db.execute(count_query)).scalar() or 0)
    query = (
        query.order_by(
            FinanceTransaction.occurred_at.desc(),
            FinanceTransaction.created_at.desc(),
            FinanceTransaction.id.desc(),
        )
        .offset(offset)
        .limit(limit)
    )
    rows = (await db.execute(query)).scalars().all()
    return TransactionListResponse(items=[to_transaction_out(r) for r in rows], total=total)


async def _reject_change_of_debt(db: AsyncSession, tx: FinanceTransaction) -> None:
    """The amount of a debt and that of its transaction stay the same."""
    for model in (Debt, DebtPayment):
        link = await db.scalar(select(model.id).where(model.transaction_id == tx.id).limit(1))
        if link is not None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail={
                    "code": "TRANSACTION_OF_DEBT",
                    "message": "This transaction belongs to a debt; change the debt instead",
                    "details": {},
                },
            )


async def update_transaction(
    db: AsyncSession,
    user_id: str,
    transaction_id: str,
    req: TransactionUpdate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> TransactionOut:
    res = await db.execute(
        select(FinanceTransaction).where(
            FinanceTransaction.id == transaction_id,
            FinanceTransaction.user_id == user_id,
        )
    )
    tx = res.scalar_one_or_none()
    if tx is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "TRANSACTION_NOT_FOUND",
                "message": "Transaction not found",
                "details": {},
            },
        )

    fields_set = req.model_fields_set
    if tx.is_loan and fields_set & {"amount", "tx_type", "wallet_id", "currency"}:
        await _reject_change_of_debt(db, tx)
    wallet_in_req = "wallet_id" in fields_set and req.wallet_id is not None
    currency_in_req = "currency" in fields_set and req.currency is not None

    if wallet_in_req:
        target_wallet = (
            await db.execute(
                select(FinanceWallet).where(
                    FinanceWallet.id == req.wallet_id,
                    FinanceWallet.user_id == user_id,
                )
            )
        ).scalar_one_or_none()
        if target_wallet is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={
                    "code": "WALLET_NOT_FOUND",
                    "message": "Wallet not found",
                    "details": {},
                },
            )
        if target_wallet.id != tx.wallet_id and target_wallet.is_archived:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail={
                    "code": "WALLET_ARCHIVED",
                    "message": "Cannot move a transaction to an archived wallet",
                    "details": {},
                },
            )
        if currency_in_req and req.currency != target_wallet.currency:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "WALLET_CURRENCY_MISMATCH",
                    "message": (
                        f"Currency '{req.currency}' does not match wallet currency "
                        f"'{target_wallet.currency}'"
                    ),
                    "details": {
                        "requested": req.currency,
                        "wallet_currency": target_wallet.currency,
                    },
                },
            )
        tx.wallet_id = target_wallet.id
        tx.currency = target_wallet.currency
    elif currency_in_req:
        current_wallet = (
            await db.execute(
                select(FinanceWallet).where(
                    FinanceWallet.id == tx.wallet_id,
                    FinanceWallet.user_id == user_id,
                )
            )
        ).scalar_one_or_none()
        expected_currency = current_wallet.currency if current_wallet is not None else tx.currency
        if req.currency != expected_currency:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "WALLET_CURRENCY_MISMATCH",
                    "message": (
                        f"Currency '{req.currency}' does not match wallet currency "
                        f"'{expected_currency}'"
                    ),
                    "details": {
                        "requested": req.currency,
                        "wallet_currency": expected_currency,
                    },
                },
            )
        tx.currency = expected_currency

    if "tx_type" in fields_set and req.tx_type is not None:
        tx.tx_type = req.tx_type
    if "amount" in fields_set and req.amount is not None:
        tx.amount = _to_decimal(req.amount)
    if "category" in fields_set and req.category is not None:
        tx.category = req.category
    if "description" in fields_set and req.description is not None:
        tx.description = req.description
    if "occurred_at" in fields_set and req.occurred_at is not None:
        tx.occurred_at = ensure_utc(req.occurred_at) or tx.occurred_at
    if "notes" in fields_set:
        tx.notes = req.notes

    await db.flush()

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="update_transaction",
            target_type="finance_transaction",
            target_id=tx.id,
            status="success",
            details={"fields": sorted(fields_set)},
            commit=False,
        )

    if commit:
        await db.commit()
        await db.refresh(tx)

    return to_transaction_out(tx)


async def delete_transaction(
    db: AsyncSession,
    user_id: str,
    transaction_id: str,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> None:
    res = await db.execute(
        select(FinanceTransaction).where(
            FinanceTransaction.id == transaction_id,
            FinanceTransaction.user_id == user_id,
        )
    )
    tx = res.scalar_one_or_none()
    if tx is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "TRANSACTION_NOT_FOUND",
                "message": "Transaction not found",
                "details": {},
            },
        )

    await db.delete(tx)
    await db.flush()

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="delete_transaction",
            target_type="finance_transaction",
            target_id=transaction_id,
            status="success",
            details={"deleted_transaction_id": transaction_id},
            commit=False,
        )

    if commit:
        await db.commit()


def same_budget(user_id: str, category: str, wallet_id: str | None) -> tuple[Any, ...]:
    """Conditions for the budget of a category, in one wallet or over all of them."""
    return (
        FinanceBudget.user_id == user_id,
        FinanceBudget.category == category,
        FinanceBudget.wallet_id.is_(None)
        if wallet_id is None
        else FinanceBudget.wallet_id == wallet_id,
    )


async def _budget_currency(db: AsyncSession, user_id: str, req: BudgetUpsert) -> str:
    """A budget of a wallet is in the currency of that wallet."""
    if req.wallet_id is None:
        return req.currency
    wallet = await get_owned_wallet(db, user_id, req.wallet_id)
    if wallet.is_archived:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "WALLET_ARCHIVED",
                "message": "An archived wallet cannot get a budget",
                "details": {"wallet_id": wallet.id},
            },
        )
    if "currency" in req.model_fields_set and req.currency != wallet.currency:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "WALLET_CURRENCY_MISMATCH",
                "message": "The budget and its wallet have different currencies",
                "details": {
                    "wallet_currency": wallet.currency,
                    "requested_currency": req.currency,
                },
            },
        )
    return wallet.currency


async def upsert_budget(
    db: AsyncSession,
    user_id: str,
    req: BudgetUpsert,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> BudgetOut:
    currency = await _budget_currency(db, user_id, req)
    res = await db.execute(
        select(FinanceBudget).where(*same_budget(user_id, req.category, req.wallet_id))
    )
    budget = res.scalar_one_or_none()
    if budget is None:
        budget = FinanceBudget(
            user_id=user_id,
            category=req.category,
            wallet_id=req.wallet_id,
            monthly_limit=_to_decimal(req.monthly_limit),
            currency=currency,
        )
        db.add(budget)
    else:
        budget.monthly_limit = _to_decimal(req.monthly_limit)
        budget.currency = currency

    await db.flush()

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="set_budget",
            target_type="finance_budget",
            target_id=budget.id,
            status="success",
            details={
                "category": budget.category,
                "wallet_id": budget.wallet_id,
                "monthly_limit": float(budget.monthly_limit),
                "currency": budget.currency,
            },
            commit=False,
        )

    if commit:
        await db.commit()
        await db.refresh(budget)

    return to_budget_out(budget)


async def list_budgets(db: AsyncSession, user_id: str) -> BudgetListResponse:
    rows = (
        (
            await db.execute(
                select(FinanceBudget)
                .where(FinanceBudget.user_id == user_id)
                .order_by(FinanceBudget.category.asc(), FinanceBudget.created_at.asc())
            )
        )
        .scalars()
        .all()
    )
    items = [to_budget_out(r) for r in rows]
    return BudgetListResponse(items=items, total=len(items))


async def delete_budget(
    db: AsyncSession,
    user_id: str,
    budget_id: str,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> None:
    res = await db.execute(
        select(FinanceBudget).where(
            FinanceBudget.id == budget_id,
            FinanceBudget.user_id == user_id,
        )
    )
    budget = res.scalar_one_or_none()
    if budget is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "BUDGET_NOT_FOUND",
                "message": "Budget not found",
                "details": {},
            },
        )

    await db.delete(budget)
    await db.flush()

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="delete_budget",
            target_type="finance_budget",
            target_id=budget_id,
            status="success",
            details={"deleted_budget_id": budget_id},
            commit=False,
        )

    if commit:
        await db.commit()


async def create_savings_goal(
    db: AsyncSession,
    user_id: str,
    req: SavingsGoalCreate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> SavingsGoalOut:
    target_dec = _to_decimal(req.target_amount)
    current_dec = _to_decimal(req.current_amount)
    goal_status: GoalStatus = "completed" if current_dec >= target_dec else "active"

    goal = FinanceGoal(
        user_id=user_id,
        name=req.name,
        target_amount=target_dec,
        current_amount=current_dec,
        currency=req.currency,
        target_date=ensure_utc(req.target_date),
        status=goal_status,
    )
    db.add(goal)
    await db.flush()

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="create_savings_goal",
            target_type="finance_goal",
            target_id=goal.id,
            status="success",
            details={
                "name": goal.name,
                "target_amount": float(goal.target_amount),
                "current_amount": float(goal.current_amount),
            },
            commit=False,
        )

    if commit:
        await db.commit()
        await db.refresh(goal)

    return to_goal_out(goal)


async def list_savings_goals(
    db: AsyncSession,
    user_id: str,
    *,
    status_filter: GoalStatus | None = None,
) -> SavingsGoalListResponse:
    query = select(FinanceGoal).where(FinanceGoal.user_id == user_id)
    if status_filter is not None:
        query = query.where(FinanceGoal.status == status_filter)
    query = query.order_by(FinanceGoal.created_at.desc(), FinanceGoal.id.desc())
    rows = (await db.execute(query)).scalars().all()
    items = [to_goal_out(r) for r in rows]
    return SavingsGoalListResponse(items=items, total=len(items))


async def update_savings_goal(
    db: AsyncSession,
    user_id: str,
    goal_id: str,
    req: SavingsGoalUpdate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> SavingsGoalOut:
    res = await db.execute(
        select(FinanceGoal).where(
            FinanceGoal.id == goal_id,
            FinanceGoal.user_id == user_id,
        )
    )
    goal = res.scalar_one_or_none()
    if goal is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "GOAL_NOT_FOUND",
                "message": "Savings goal not found",
                "details": {},
            },
        )

    fields_set = req.model_fields_set
    amounts_before = (_to_decimal(goal.current_amount), _to_decimal(goal.target_amount))
    if "name" in fields_set and req.name is not None:
        goal.name = req.name
    if "target_amount" in fields_set and req.target_amount is not None:
        goal.target_amount = _to_decimal(req.target_amount)
    if "current_amount" in fields_set and req.current_amount is not None:
        goal.current_amount = _to_decimal(req.current_amount)
    if "add_amount" in fields_set and req.add_amount is not None:
        new_current = _to_decimal(goal.current_amount) + _to_decimal(req.add_amount)
        if new_current < Decimal("0.00"):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "INVALID_AMOUNT",
                    "message": "Resulting current_amount cannot be negative",
                    "details": {},
                },
            )
        if new_current >= _to_decimal(_MAX_AMOUNT):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "INVALID_AMOUNT",
                    "message": "Resulting current_amount must be less than 1e12",
                    "details": {},
                },
            )
        goal.current_amount = new_current
    if "target_date" in fields_set:
        goal.target_date = ensure_utc(req.target_date)

    explicit_status = req.status if "status" in fields_set else None
    if explicit_status is not None:
        goal.status = explicit_status

    amounts_after = (_to_decimal(goal.current_amount), _to_decimal(goal.target_amount))
    amounts_changed = amounts_after != amounts_before
    reached = amounts_after[0] >= amounts_after[1]
    if explicit_status is None:
        if amounts_changed and reached:
            goal.status = "completed"
        elif amounts_changed and goal.status == "completed":
            goal.status = "active"
    elif reached and explicit_status != "paused":
        goal.status = "completed"

    await db.flush()

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="update_savings_goal",
            target_type="finance_goal",
            target_id=goal.id,
            status="success",
            details={"fields": sorted(fields_set), "status": goal.status},
            commit=False,
        )

    if commit:
        await db.commit()
        await db.refresh(goal)

    return to_goal_out(goal)


async def delete_savings_goal(
    db: AsyncSession,
    user_id: str,
    goal_id: str,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> None:
    res = await db.execute(
        select(FinanceGoal).where(
            FinanceGoal.id == goal_id,
            FinanceGoal.user_id == user_id,
        )
    )
    goal = res.scalar_one_or_none()
    if goal is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "GOAL_NOT_FOUND",
                "message": "Savings goal not found",
                "details": {},
            },
        )

    await db.delete(goal)
    await db.flush()

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="delete_savings_goal",
            target_type="finance_goal",
            target_id=goal_id,
            status="success",
            details={"deleted_goal_id": goal_id},
            commit=False,
        )

    if commit:
        await db.commit()


async def get_finance_summary(
    db: AsyncSession,
    user_id: str,
    *,
    month: str | None = None,
    days: int | None = None,
) -> FinanceSummaryResponse:
    pref = await get_or_create_preference(db, user_id)
    zone, _ = resolve_timezone(pref.timezone)
    now_utc = utcnow()
    now_local = now_utc.astimezone(zone)

    inclusive_end = False
    if month is not None:
        period_start_utc, period_end_utc = _resolve_month_bounds(month, zone)
    elif days is not None:
        end_local = now_local
        start_local = now_local - timedelta(days=days)
        inclusive_end = True
        period_start_utc = start_local.astimezone(UTC)
        period_end_utc = end_local.astimezone(UTC)
    else:
        start_local = now_local.replace(day=1, hour=0, minute=0, second=0, microsecond=0)
        next_year = start_local.year + 1 if start_local.month == 12 else start_local.year
        next_mon = 1 if start_local.month == 12 else start_local.month + 1
        end_local = datetime(next_year, next_mon, 1, 0, 0, 0, tzinfo=zone)
        period_start_utc = start_local.astimezone(UTC)
        period_end_utc = end_local.astimezone(UTC)

    tx_query = select(FinanceTransaction).where(
        FinanceTransaction.user_id == user_id,
        FinanceTransaction.occurred_at >= period_start_utc,
        FinanceTransaction.is_loan.is_(False),
    )
    if inclusive_end:
        tx_query = tx_query.where(FinanceTransaction.occurred_at <= period_end_utc)
    else:
        tx_query = tx_query.where(FinanceTransaction.occurred_at < period_end_utc)

    tx_rows = (await db.execute(tx_query)).scalars().all()
    budget_rows = (
        (
            await db.execute(
                select(FinanceBudget)
                .where(FinanceBudget.user_id == user_id)
                .order_by(FinanceBudget.category.asc(), FinanceBudget.created_at.asc())
            )
        )
        .scalars()
        .all()
    )
    goal_rows = (
        (
            await db.execute(
                select(FinanceGoal)
                .where(FinanceGoal.user_id == user_id)
                .order_by(FinanceGoal.created_at.desc(), FinanceGoal.id.desc())
            )
        )
        .scalars()
        .all()
    )

    wallets = {
        wallet.id: wallet
        for wallet in (
            await db.execute(select(FinanceWallet).where(FinanceWallet.user_id == user_id))
        ).scalars()
    }
    default_currency = next((w.currency for w in wallets.values() if w.is_default), "IDR")

    total_income_dec = Decimal("0.00")
    total_expense_dec = Decimal("0.00")
    cat_totals: dict[str, Decimal] = {}
    cat_counts: dict[str, int] = {}
    expense_by_currency: dict[str, Decimal] = {}
    cat_expense_by_currency: dict[tuple[str, str], Decimal] = {}
    expense_by_wallet: dict[tuple[str | None, str], Decimal] = {}

    for tx in tx_rows:
        amt = _to_decimal(tx.amount)
        if tx.tx_type == "income":
            if tx.currency == default_currency:
                total_income_dec += amt
        else:
            expense_by_currency[tx.currency] = (
                expense_by_currency.get(tx.currency, Decimal("0.00")) + amt
            )
            key = (tx.currency, tx.category)
            cat_expense_by_currency[key] = (
                cat_expense_by_currency.get(key, Decimal("0.00")) + amt
            )
            for category in ("overall", tx.category):
                in_wallet = (tx.wallet_id, category)
                expense_by_wallet[in_wallet] = (
                    expense_by_wallet.get(in_wallet, Decimal("0.00")) + amt
                )
            if tx.currency == default_currency:
                total_expense_dec += amt
                cat_totals[tx.category] = cat_totals.get(tx.category, Decimal("0.00")) + amt
                cat_counts[tx.category] = cat_counts.get(tx.category, 0) + 1

    total_income = float(total_income_dec)
    total_expense = float(total_expense_dec)
    net_cashflow = float(total_income_dec - total_expense_dec)

    by_category: list[CategorySpendingItem] = []
    for cat, amt_dec in sorted(cat_totals.items(), key=lambda kv: (-kv[1], kv[0])):
        amt_float = float(amt_dec)
        share = round((amt_float / total_expense) * 100.0, 1) if total_expense > 0 else 0.0
        by_category.append(
            CategorySpendingItem(
                category=cat,
                total=amt_float,
                count=cat_counts[cat],
                share_percent=share,
            )
        )

    budgets_status: list[BudgetStatusOut] = []
    for b in budget_rows:
        wallet = None if b.wallet_id is None else wallets.get(b.wallet_id)
        if wallet is not None and wallet.is_archived:
            continue
        limit_dec = _to_decimal(b.monthly_limit)
        if b.wallet_id is not None:
            spent_dec = expense_by_wallet.get((b.wallet_id, b.category), Decimal("0.00"))
        elif b.category == "overall":
            spent_dec = expense_by_currency.get(b.currency, Decimal("0.00"))
        else:
            spent_dec = cat_expense_by_currency.get((b.currency, b.category), Decimal("0.00"))
        limit_val = float(limit_dec)
        spent_val = float(spent_dec)
        remaining_val = float(limit_dec - spent_dec)
        percent_used = round((spent_val / limit_val) * 100.0, 1) if limit_val > 0 else 0.0
        budgets_status.append(
            BudgetStatusOut(
                id=b.id,
                category=b.category,
                wallet_id=b.wallet_id,
                wallet_name=None if wallet is None else wallet.name,
                monthly_limit=limit_val,
                currency=b.currency,
                spent=spent_val,
                remaining=remaining_val,
                percent_used=percent_used,
                is_over_budget=spent_dec > limit_dec,
            )
        )

    goals_out = [to_goal_out(g) for g in goal_rows]

    return FinanceSummaryResponse(
        period_start=period_start_utc,
        period_end=period_end_utc,
        currency=default_currency,
        total_income=total_income,
        total_expense=total_expense,
        net_cashflow=net_cashflow,
        by_category=by_category,
        budgets=budgets_status,
        goals=goals_out,
    )
