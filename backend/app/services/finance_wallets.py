import asyncio
import re
from datetime import UTC, datetime, tzinfo
from decimal import Decimal

from fastapi import HTTPException, status
from sqlalchemy import func, or_, select, update
from sqlalchemy.exc import IntegrityError, OperationalError
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.base import utcnow
from app.models.finance import (
    FinanceBudget,
    FinanceRecurringTransaction,
    FinanceTransaction,
    FinanceTransfer,
    FinanceWallet,
)
from app.schemas.finance import (
    TransferCreate,
    TransferListResponse,
    TransferOut,
    TransferUpdate,
    WalletCreate,
    WalletCurrencyTotal,
    WalletListResponse,
    WalletOrderUpdate,
    WalletOut,
    WalletUpdate,
)
from app.services.audit import record_audit_log
from app.services.common import ensure_utc, resolve_timezone
from app.services.preference import get_or_create_preference

# Currencies without small change in daily use. Others are rounded to the cent.
WHOLE_CURRENCIES = {"IDR", "JPY", "KRW", "VND"}

_MONTH_RE = re.compile(r"^((?:19|20|21)\d{2})-(0[1-9]|1[0-2])$")


def _to_decimal(value: float | Decimal | int | None) -> Decimal:
    if value is None:
        return Decimal("0.00")
    if isinstance(value, Decimal):
        return value.quantize(Decimal("0.01"))
    return Decimal(str(round(float(value), 2))).quantize(Decimal("0.01"))


def _resolve_month_bounds_local(month: str, zone: tzinfo) -> tuple[datetime, datetime]:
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


def to_wallet_out(row: FinanceWallet, balance: Decimal) -> WalletOut:
    return WalletOut(
        id=row.id,
        name=row.name,
        wallet_type=row.wallet_type,  # type: ignore[arg-type]
        icon=row.icon,
        color=row.color,
        currency=row.currency,
        initial_balance=float(_to_decimal(row.initial_balance)),
        balance=float(_to_decimal(balance)),
        target_amount=None if row.target_amount is None else float(row.target_amount),
        target_date=row.target_date,
        sort_order=row.sort_order,
        is_default=row.is_default,
        is_archived=row.is_archived,
        created_at=ensure_utc(row.created_at) or utcnow(),
        updated_at=ensure_utc(row.updated_at) or utcnow(),
    )


def to_transfer_out(row: FinanceTransfer) -> TransferOut:
    return TransferOut(
        id=row.id,
        from_wallet_id=row.from_wallet_id,
        to_wallet_id=row.to_wallet_id,
        amount=float(_to_decimal(row.amount)),
        currency=row.currency,
        occurred_at=ensure_utc(row.occurred_at) or utcnow(),
        notes=row.notes,
        created_at=ensure_utc(row.created_at) or utcnow(),
        updated_at=ensure_utc(row.updated_at) or utcnow(),
    )


async def ensure_default_wallet(
    db: AsyncSession,
    user_id: str,
    *,
    commit: bool = False,
) -> FinanceWallet:
    for attempt in range(6):
        existing = (
            await db.execute(
                select(FinanceWallet).where(
                    FinanceWallet.user_id == user_id,
                    FinanceWallet.is_default.is_(True),
                )
            )
        ).scalar_one_or_none()
        if existing is not None:
            return existing

        if db.new or db.dirty or db.deleted:
            await db.flush()

        try:
            async with db.begin_nested():
                wallet = FinanceWallet(
                    user_id=user_id,
                    name="Main Wallet",
                    normalized_name="Main Wallet".casefold(),
                    wallet_type="cash",
                    icon="wallet",
                    color="#2563EB",
                    currency="IDR",
                    initial_balance=Decimal("0.00"),
                    sort_order=0,
                    is_default=True,
                    is_archived=False,
                )
                db.add(wallet)
                await db.flush()
            if commit:
                await db.commit()
                await db.refresh(wallet)
            return wallet
        except IntegrityError:
            existing = (
                await db.execute(
                    select(FinanceWallet).where(
                        FinanceWallet.user_id == user_id,
                        FinanceWallet.is_default.is_(True),
                    )
                )
            ).scalar_one_or_none()
            if existing is not None:
                return existing
            await asyncio.sleep(0.02 * (attempt + 1))
        except OperationalError as exc:
            if "locked" not in str(exc).lower() or attempt >= 5:
                raise
            if commit:
                await db.rollback()
            await asyncio.sleep(0.02 * (attempt + 1))

    existing = (
        await db.execute(
            select(FinanceWallet).where(
                FinanceWallet.user_id == user_id,
                FinanceWallet.is_default.is_(True),
            )
        )
    ).scalar_one_or_none()
    if existing is not None:
        return existing
    raise HTTPException(
        status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
        detail={
            "code": "DEFAULT_WALLET_INIT_FAILED",
            "message": "Failed to initialize default wallet",
            "details": {},
        },
    )


async def compute_wallet_balances(
    db: AsyncSession,
    user_id: str,
    wallets: list[FinanceWallet],
) -> dict[str, Decimal]:
    if not wallets:
        return {}

    wallet_ids = [w.id for w in wallets]
    balances: dict[str, Decimal] = {
        w.id: _to_decimal(w.initial_balance) for w in wallets
    }

    tx_rows = (
        await db.execute(
            select(
                FinanceTransaction.wallet_id,
                FinanceTransaction.tx_type,
                func.coalesce(func.sum(FinanceTransaction.amount), 0),
            )
            .where(
                FinanceTransaction.user_id == user_id,
                FinanceTransaction.wallet_id.in_(wallet_ids),
            )
            .group_by(FinanceTransaction.wallet_id, FinanceTransaction.tx_type)
        )
    ).all()
    for wallet_id, tx_type, total_val in tx_rows:
        dec = _to_decimal(total_val)
        if tx_type == "income":
            balances[wallet_id] = balances[wallet_id] + dec
        else:
            balances[wallet_id] = balances[wallet_id] - dec

    out_rows = (
        await db.execute(
            select(
                FinanceTransfer.from_wallet_id,
                func.coalesce(func.sum(FinanceTransfer.amount), 0),
            )
            .where(
                FinanceTransfer.user_id == user_id,
                FinanceTransfer.from_wallet_id.in_(wallet_ids),
            )
            .group_by(FinanceTransfer.from_wallet_id)
        )
    ).all()
    for wallet_id, total_val in out_rows:
        balances[wallet_id] = balances[wallet_id] - _to_decimal(total_val)

    in_rows = (
        await db.execute(
            select(
                FinanceTransfer.to_wallet_id,
                func.coalesce(func.sum(FinanceTransfer.amount), 0),
            )
            .where(
                FinanceTransfer.user_id == user_id,
                FinanceTransfer.to_wallet_id.in_(wallet_ids),
            )
            .group_by(FinanceTransfer.to_wallet_id)
        )
    ).all()
    for wallet_id, total_val in in_rows:
        balances[wallet_id] = balances[wallet_id] + _to_decimal(total_val)

    return balances


async def _wallet_is_in_use(db: AsyncSession, user_id: str, wallet_id: str) -> bool:
    tx_exists = (
        await db.execute(
            select(FinanceTransaction.id)
            .where(
                FinanceTransaction.user_id == user_id,
                FinanceTransaction.wallet_id == wallet_id,
            )
            .limit(1)
        )
    ).scalar_one_or_none()
    if tx_exists is not None:
        return True

    transfer_exists = (
        await db.execute(
            select(FinanceTransfer.id)
            .where(
                FinanceTransfer.user_id == user_id,
                or_(
                    FinanceTransfer.from_wallet_id == wallet_id,
                    FinanceTransfer.to_wallet_id == wallet_id,
                ),
            )
            .limit(1)
        )
    ).scalar_one_or_none()
    if transfer_exists is not None:
        return True

    recurring_exists = (
        await db.execute(
            select(FinanceRecurringTransaction.id)
            .where(
                FinanceRecurringTransaction.user_id == user_id,
                FinanceRecurringTransaction.wallet_id == wallet_id,
            )
            .limit(1)
        )
    ).scalar_one_or_none()
    return recurring_exists is not None


async def _wallet_has_active_recurring(
    db: AsyncSession, user_id: str, wallet_id: str
) -> bool:
    active_rule = (
        await db.execute(
            select(FinanceRecurringTransaction.id)
            .where(
                FinanceRecurringTransaction.user_id == user_id,
                FinanceRecurringTransaction.wallet_id == wallet_id,
                FinanceRecurringTransaction.is_active.is_(True),
            )
            .limit(1)
        )
    ).scalar_one_or_none()
    return active_rule is not None


async def _check_unique_wallet_name(
    db: AsyncSession,
    user_id: str,
    name: str,
    *,
    exclude_wallet_id: str | None = None,
) -> None:
    query = select(FinanceWallet.id).where(
        FinanceWallet.user_id == user_id,
        FinanceWallet.normalized_name == name.casefold(),
    )
    if exclude_wallet_id is not None:
        query = query.where(FinanceWallet.id != exclude_wallet_id)
    dup = (await db.execute(query.limit(1))).scalar_one_or_none()
    if dup is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "WALLET_NAME_EXISTS",
                "message": f"Wallet name '{name}' already exists",
                "details": {"name": name},
            },
        )


async def _next_sort_order(db: AsyncSession, user_id: str) -> int:
    max_order = (
        await db.execute(
            select(func.max(FinanceWallet.sort_order)).where(FinanceWallet.user_id == user_id)
        )
    ).scalar_one_or_none()
    return 0 if max_order is None else int(max_order) + 1


def _build_wallet_list_response(
    all_wallets: list[FinanceWallet],
    balances: dict[str, Decimal],
    *,
    include_archived: bool,
) -> WalletListResponse:
    default_currency: str | None = None
    currency_totals: dict[str, Decimal] = {}
    for w in all_wallets:
        if w.is_default:
            default_currency = w.currency
        if not w.is_archived:
            currency_totals[w.currency] = (
                currency_totals.get(w.currency, Decimal("0.00"))
                + balances.get(w.id, Decimal("0.00"))
            )

    sorted_currencies = sorted(
        currency_totals.keys(),
        key=lambda c: (0 if c == default_currency else 1, c),
    )
    totals = [
        WalletCurrencyTotal(currency=cur, balance=float(currency_totals[cur]))
        for cur in sorted_currencies
    ]

    visible = [w for w in all_wallets if include_archived or not w.is_archived]
    items = [to_wallet_out(w, balances.get(w.id, Decimal("0.00"))) for w in visible]
    return WalletListResponse(items=items, total=len(items), totals=totals)


async def list_wallets(
    db: AsyncSession,
    user_id: str,
    *,
    include_archived: bool = False,
) -> WalletListResponse:
    await ensure_default_wallet(db, user_id, commit=True)
    all_wallets = list(
        (
            await db.execute(
                select(FinanceWallet)
                .where(FinanceWallet.user_id == user_id)
                .order_by(
                    FinanceWallet.sort_order.asc(),
                    FinanceWallet.created_at.asc(),
                    FinanceWallet.id.asc(),
                )
            )
        )
        .scalars()
        .all()
    )
    wallets_for_balance = (
        all_wallets if include_archived else [w for w in all_wallets if not w.is_archived]
    )
    balances = await compute_wallet_balances(db, user_id, wallets_for_balance)
    return _build_wallet_list_response(all_wallets, balances, include_archived=include_archived)


async def create_wallet(
    db: AsyncSession,
    user_id: str,
    req: WalletCreate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> WalletOut:
    await ensure_default_wallet(db, user_id, commit=False)
    await _check_unique_wallet_name(db, user_id, req.name)
    sort_order = await _next_sort_order(db, user_id)

    initial_dec = _to_decimal(req.initial_balance)
    wallet = FinanceWallet(
        user_id=user_id,
        name=req.name,
        normalized_name=req.name.casefold(),
        wallet_type=req.wallet_type,
        icon=req.icon,
        color=req.color,
        currency=req.currency,
        initial_balance=initial_dec,
        target_amount=None if req.target_amount is None else _to_decimal(req.target_amount),
        target_date=req.target_date,
        sort_order=sort_order,
        is_default=False,
        is_archived=False,
    )
    try:
        async with db.begin_nested():
            db.add(wallet)
            await db.flush()
    except IntegrityError as exc:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "WALLET_NAME_EXISTS",
                "message": f"Wallet name '{req.name}' already exists",
                "details": {"name": req.name},
            },
        ) from exc

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="create_wallet",
            target_type="finance_wallet",
            target_id=wallet.id,
            status="success",
            details={
                "name": wallet.name,
                "wallet_type": wallet.wallet_type,
                "currency": wallet.currency,
            },
            commit=False,
        )

    if commit:
        await db.commit()
        await db.refresh(wallet)

    return to_wallet_out(wallet, initial_dec)


async def update_wallet(
    db: AsyncSession,
    user_id: str,
    wallet_id: str,
    req: WalletUpdate,
    *,
    record_audit: bool = True,
    commit: bool = True,
    conflict_retries: int = 5,
) -> WalletOut:
    wallet = (
        await db.execute(
            select(FinanceWallet).where(
                FinanceWallet.id == wallet_id,
                FinanceWallet.user_id == user_id,
            )
        )
    ).scalar_one_or_none()
    if wallet is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "WALLET_NOT_FOUND",
                "message": "Wallet not found",
                "details": {},
            },
        )

    fields_set = req.model_fields_set

    if "name" in fields_set and req.name is not None:
        await _check_unique_wallet_name(db, user_id, req.name, exclude_wallet_id=wallet.id)

    effective_archived = (
        req.is_archived
        if ("is_archived" in fields_set and req.is_archived is not None)
        else wallet.is_archived
    )

    if "is_default" in fields_set and req.is_default is False and wallet.is_default:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "WALLET_IS_DEFAULT",
                "message": "Cannot unset default on the default wallet",
                "details": {},
            },
        )

    if "is_archived" in fields_set and req.is_archived is True and wallet.is_default:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "WALLET_IS_DEFAULT",
                "message": "Cannot archive the default wallet",
                "details": {},
            },
        )

    if (
        "is_archived" in fields_set
        and req.is_archived is True
        and await _wallet_has_active_recurring(db, user_id, wallet.id)
    ):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "WALLET_HAS_ACTIVE_RECURRING",
                "message": "Cannot archive a wallet used by an active recurring rule",
                "details": {},
            },
        )

    if "is_default" in fields_set and req.is_default is True and effective_archived:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "WALLET_ARCHIVED",
                "message": "An archived wallet cannot become the default",
                "details": {},
            },
        )

    if "currency" in fields_set and req.currency is not None and req.currency != wallet.currency:
        if await _wallet_is_in_use(db, user_id, wallet.id):
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail={
                    "code": "WALLET_IN_USE",
                    "message": "Cannot change currency of a wallet with transactions or transfers",
                    "details": {},
                },
            )
        wallet.currency = req.currency
        await db.execute(
            update(FinanceBudget)
            .where(FinanceBudget.wallet_id == wallet.id)
            .values(currency=req.currency)
        )

    if "name" in fields_set and req.name is not None:
        wallet.name = req.name
        wallet.normalized_name = req.name.casefold()
    if "wallet_type" in fields_set and req.wallet_type is not None:
        wallet.wallet_type = req.wallet_type
    if "icon" in fields_set and req.icon is not None:
        wallet.icon = req.icon
    if "color" in fields_set and req.color is not None:
        wallet.color = req.color
    if "initial_balance" in fields_set and req.initial_balance is not None:
        wallet.initial_balance = _to_decimal(req.initial_balance)
    if "target_amount" in fields_set:
        wallet.target_amount = (
            None if req.target_amount is None else _to_decimal(req.target_amount)
        )
    if "target_date" in fields_set:
        wallet.target_date = req.target_date
    if "is_archived" in fields_set and req.is_archived is not None:
        wallet.is_archived = req.is_archived

    if "is_default" in fields_set and req.is_default is True and not wallet.is_default:
        prev_defaults = (
            await db.execute(
                select(FinanceWallet).where(
                    FinanceWallet.user_id == user_id,
                    FinanceWallet.is_default.is_(True),
                    FinanceWallet.id != wallet.id,
                )
            )
        ).scalars().all()
        for prev in prev_defaults:
            prev.is_default = False
        await db.flush()
        wallet.is_default = True

    try:
        await db.flush()
    except IntegrityError as exc:
        # A concurrent request took the name or the default flag after the checks above.
        # Check again against its committed state.
        await db.rollback()
        if conflict_retries > 0:
            await asyncio.sleep(0.02)
            return await update_wallet(
                db,
                user_id,
                wallet_id,
                req,
                record_audit=record_audit,
                commit=commit,
                conflict_retries=conflict_retries - 1,
            )
        if req.name is None:
            raise
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "WALLET_NAME_EXISTS",
                "message": f"Wallet name '{req.name}' already exists",
                "details": {"name": req.name},
            },
        ) from exc

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="update_wallet",
            target_type="finance_wallet",
            target_id=wallet.id,
            status="success",
            details={"fields": sorted(fields_set)},
            commit=False,
        )

    if commit:
        await db.commit()
        await db.refresh(wallet)

    balances = await compute_wallet_balances(db, user_id, [wallet])
    return to_wallet_out(wallet, balances.get(wallet.id, _to_decimal(wallet.initial_balance)))


async def reorder_wallets(
    db: AsyncSession,
    user_id: str,
    req: WalletOrderUpdate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> WalletListResponse:
    await ensure_default_wallet(db, user_id, commit=False)
    all_wallets = list(
        (
            await db.execute(
                select(FinanceWallet)
                .where(FinanceWallet.user_id == user_id)
                .order_by(
                    FinanceWallet.sort_order.asc(),
                    FinanceWallet.created_at.asc(),
                    FinanceWallet.id.asc(),
                )
            )
        )
        .scalars()
        .all()
    )
    active_wallets = [w for w in all_wallets if not w.is_archived]
    active_by_id = {w.id: w for w in active_wallets}

    if len(req.wallet_ids) != len(active_wallets) or set(req.wallet_ids) != set(
        active_by_id.keys()
    ):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "INVALID_WALLET_ORDER",
                "message": "wallet_ids must contain every non-archived wallet exactly once",
                "details": {},
            },
        )

    for idx, wid in enumerate(req.wallet_ids):
        active_by_id[wid].sort_order = idx

    await db.flush()

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="reorder_wallets",
            target_type="finance_wallet",
            target_id=None,
            status="success",
            details={"wallet_ids": req.wallet_ids},
            commit=False,
        )

    if commit:
        await db.commit()

    ordered_all = list(
        (
            await db.execute(
                select(FinanceWallet)
                .where(FinanceWallet.user_id == user_id)
                .order_by(
                    FinanceWallet.sort_order.asc(),
                    FinanceWallet.created_at.asc(),
                    FinanceWallet.id.asc(),
                )
            )
        )
        .scalars()
        .all()
    )
    active_only = [w for w in ordered_all if not w.is_archived]
    balances = await compute_wallet_balances(db, user_id, active_only)
    return _build_wallet_list_response(ordered_all, balances, include_archived=False)


async def delete_wallet(
    db: AsyncSession,
    user_id: str,
    wallet_id: str,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> None:
    wallet = (
        await db.execute(
            select(FinanceWallet).where(
                FinanceWallet.id == wallet_id,
                FinanceWallet.user_id == user_id,
            )
        )
    ).scalar_one_or_none()
    if wallet is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "WALLET_NOT_FOUND",
                "message": "Wallet not found",
                "details": {},
            },
        )

    if wallet.is_default:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "WALLET_IS_DEFAULT",
                "message": "Cannot delete the default wallet",
                "details": {},
            },
        )

    if await _wallet_is_in_use(db, user_id, wallet.id):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "WALLET_IN_USE",
                "message": (
                    "Cannot delete a wallet with transactions or transfers; archive it instead"
                ),
                "details": {},
            },
        )

    await db.delete(wallet)
    await db.flush()

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="delete_wallet",
            target_type="finance_wallet",
            target_id=wallet_id,
            status="success",
            details={"deleted_wallet_id": wallet_id},
            commit=False,
        )

    if commit:
        await db.commit()


async def resolve_wallet_for_transaction(
    db: AsyncSession,
    user_id: str,
    *,
    wallet_id: str | None,
    currency: str | None,
    currency_explicit: bool,
) -> tuple[FinanceWallet, str]:
    if wallet_id is not None:
        wallet = (
            await db.execute(
                select(FinanceWallet).where(
                    FinanceWallet.id == wallet_id,
                    FinanceWallet.user_id == user_id,
                )
            )
        ).scalar_one_or_none()
        if wallet is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={
                    "code": "WALLET_NOT_FOUND",
                    "message": "Wallet not found",
                    "details": {},
                },
            )
        if wallet.is_archived:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail={
                    "code": "WALLET_ARCHIVED",
                    "message": "Cannot record a transaction in an archived wallet",
                    "details": {},
                },
            )
        if currency_explicit and currency is not None and currency != wallet.currency:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "WALLET_CURRENCY_MISMATCH",
                    "message": (
                        f"Currency '{currency}' does not match wallet currency '{wallet.currency}'"
                    ),
                    "details": {"requested": currency, "wallet_currency": wallet.currency},
                },
            )
        return wallet, wallet.currency

    default_wallet = await ensure_default_wallet(db, user_id, commit=False)
    requested_currency = currency if currency_explicit else None
    if requested_currency is None or default_wallet.currency == requested_currency:
        return default_wallet, default_wallet.currency

    for attempt in range(6):
        matching = (
            await db.execute(
                select(FinanceWallet)
                .where(
                    FinanceWallet.user_id == user_id,
                    FinanceWallet.is_archived.is_(False),
                    FinanceWallet.currency == requested_currency,
                )
                .order_by(
                    FinanceWallet.sort_order.asc(),
                    FinanceWallet.created_at.asc(),
                    FinanceWallet.id.asc(),
                )
                .limit(1)
            )
        ).scalar_one_or_none()
        if matching is not None:
            return matching, matching.currency

        base_name = f"Main Wallet ({requested_currency})"
        name = base_name
        suffix = 2
        reused_wallet: FinanceWallet | None = None
        while True:
            existing_named = (
                await db.execute(
                    select(FinanceWallet)
                    .where(
                        FinanceWallet.user_id == user_id,
                        FinanceWallet.normalized_name == name.casefold(),
                    )
                    .limit(1)
                )
            ).scalar_one_or_none()
            if existing_named is None:
                break
            if not existing_named.is_archived and existing_named.currency == requested_currency:
                reused_wallet = existing_named
                break
            name = f"{base_name} {suffix}"
            suffix += 1
        if reused_wallet is not None:
            return reused_wallet, reused_wallet.currency

        sort_order = await _next_sort_order(db, user_id)
        if db.new or db.dirty or db.deleted:
            await db.flush()
        try:
            async with db.begin_nested():
                new_wallet = FinanceWallet(
                    user_id=user_id,
                    name=name,
                    normalized_name=name.casefold(),
                    wallet_type="cash",
                    icon="wallet",
                    color="#2563EB",
                    currency=requested_currency,
                    initial_balance=Decimal("0.00"),
                    sort_order=sort_order,
                    is_default=False,
                    is_archived=False,
                )
                db.add(new_wallet)
                await db.flush()
            return new_wallet, new_wallet.currency
        except IntegrityError:
            await asyncio.sleep(0.02 * (attempt + 1))
        except OperationalError as exc:
            if "locked" not in str(exc).lower() or attempt >= 5:
                raise
            await asyncio.sleep(0.02 * (attempt + 1))

    matching = (
        await db.execute(
            select(FinanceWallet)
            .where(
                FinanceWallet.user_id == user_id,
                FinanceWallet.is_archived.is_(False),
                FinanceWallet.currency == requested_currency,
            )
            .order_by(
                FinanceWallet.sort_order.asc(),
                FinanceWallet.created_at.asc(),
                FinanceWallet.id.asc(),
            )
            .limit(1)
        )
    ).scalar_one_or_none()
    if matching is not None:
        return matching, matching.currency
    raise HTTPException(
        status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
        detail={
            "code": "WALLET_INIT_FAILED",
            "message": "Failed to resolve wallet for currency",
            "details": {"currency": requested_currency},
        },
    )


async def resolve_wallet_by_ref(
    db: AsyncSession,
    user_id: str,
    wallet_ref: str,
) -> tuple[FinanceWallet | None, list[str]]:
    await ensure_default_wallet(db, user_id, commit=False)
    wallets = list(
        (
            await db.execute(
                select(FinanceWallet)
                .where(FinanceWallet.user_id == user_id)
                .order_by(
                    FinanceWallet.sort_order.asc(),
                    FinanceWallet.created_at.asc(),
                    FinanceWallet.id.asc(),
                )
            )
        )
        .scalars()
        .all()
    )
    cleaned = wallet_ref.strip()
    folded = cleaned.casefold()
    for w in wallets:
        if w.id == cleaned:
            return w, []
    for w in wallets:
        if w.normalized_name == folded:
            return w, []

    active_names = [w.name for w in wallets if not w.is_archived]
    available = active_names or [w.name for w in wallets]
    return None, available


async def get_owned_wallet(
    db: AsyncSession,
    user_id: str,
    wallet_id: str,
) -> FinanceWallet:
    wallet = (
        await db.execute(
            select(FinanceWallet).where(
                FinanceWallet.id == wallet_id,
                FinanceWallet.user_id == user_id,
            )
        )
    ).scalar_one_or_none()
    if wallet is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "WALLET_NOT_FOUND",
                "message": "Wallet not found",
                "details": {},
            },
        )
    return wallet


async def create_transfer(
    db: AsyncSession,
    user_id: str,
    req: TransferCreate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> TransferOut:
    from_wallet = await get_owned_wallet(db, user_id, req.from_wallet_id)
    to_wallet = await get_owned_wallet(db, user_id, req.to_wallet_id)

    if from_wallet.id == to_wallet.id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "TRANSFER_SAME_WALLET",
                "message": "from_wallet_id and to_wallet_id must be different",
                "details": {},
            },
        )
    if from_wallet.is_archived or to_wallet.is_archived:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "WALLET_ARCHIVED",
                "message": "Cannot transfer involving an archived wallet",
                "details": {},
            },
        )
    if from_wallet.currency != to_wallet.currency:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "WALLET_CURRENCY_MISMATCH",
                "message": "Transfers require wallets of the same currency",
                "details": {
                    "from_currency": from_wallet.currency,
                    "to_currency": to_wallet.currency,
                },
            },
        )

    occurred_at = ensure_utc(req.occurred_at) if req.occurred_at is not None else utcnow()
    transfer = FinanceTransfer(
        user_id=user_id,
        from_wallet_id=from_wallet.id,
        to_wallet_id=to_wallet.id,
        amount=_to_decimal(req.amount),
        currency=from_wallet.currency,
        occurred_at=occurred_at,
        notes=req.notes,
    )
    db.add(transfer)
    await db.flush()

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="transfer_between_wallets",
            target_type="finance_transfer",
            target_id=transfer.id,
            status="success",
            details={
                "from_wallet_id": transfer.from_wallet_id,
                "to_wallet_id": transfer.to_wallet_id,
                "amount": float(transfer.amount),
                "currency": transfer.currency,
            },
            commit=False,
        )

    if commit:
        await db.commit()
        await db.refresh(transfer)

    return to_transfer_out(transfer)


async def list_transfers(
    db: AsyncSession,
    user_id: str,
    *,
    wallet_id: str | None = None,
    month: str | None = None,
    limit: int = 100,
    offset: int = 0,
) -> TransferListResponse:
    query = select(FinanceTransfer).where(FinanceTransfer.user_id == user_id)
    count_query = (
        select(func.count())
        .select_from(FinanceTransfer)
        .where(FinanceTransfer.user_id == user_id)
    )

    if wallet_id is not None and wallet_id.strip():
        wid = wallet_id.strip()
        cond = or_(
            FinanceTransfer.from_wallet_id == wid,
            FinanceTransfer.to_wallet_id == wid,
        )
        query = query.where(cond)
        count_query = count_query.where(cond)

    if month is not None:
        pref = await get_or_create_preference(db, user_id)
        zone, _ = resolve_timezone(pref.timezone)
        month_start_utc, month_end_utc = _resolve_month_bounds_local(month, zone)
        query = query.where(
            FinanceTransfer.occurred_at >= month_start_utc,
            FinanceTransfer.occurred_at < month_end_utc,
        )
        count_query = count_query.where(
            FinanceTransfer.occurred_at >= month_start_utc,
            FinanceTransfer.occurred_at < month_end_utc,
        )

    total = int((await db.execute(count_query)).scalar() or 0)
    query = (
        query.order_by(
            FinanceTransfer.occurred_at.desc(),
            FinanceTransfer.created_at.desc(),
            FinanceTransfer.id.desc(),
        )
        .offset(offset)
        .limit(limit)
    )
    rows = (await db.execute(query)).scalars().all()
    return TransferListResponse(items=[to_transfer_out(r) for r in rows], total=total)


async def update_transfer(
    db: AsyncSession,
    user_id: str,
    transfer_id: str,
    req: TransferUpdate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> TransferOut:
    transfer = (
        await db.execute(
            select(FinanceTransfer).where(
                FinanceTransfer.id == transfer_id,
                FinanceTransfer.user_id == user_id,
            )
        )
    ).scalar_one_or_none()
    if transfer is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "TRANSFER_NOT_FOUND",
                "message": "Transfer not found",
                "details": {},
            },
        )

    fields_set = req.model_fields_set
    new_from_id = (
        req.from_wallet_id
        if ("from_wallet_id" in fields_set and req.from_wallet_id is not None)
        else transfer.from_wallet_id
    )
    new_to_id = (
        req.to_wallet_id
        if ("to_wallet_id" in fields_set and req.to_wallet_id is not None)
        else transfer.to_wallet_id
    )

    from_wallet = await get_owned_wallet(db, user_id, new_from_id)
    to_wallet = await get_owned_wallet(db, user_id, new_to_id)

    if from_wallet.id == to_wallet.id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "TRANSFER_SAME_WALLET",
                "message": "from_wallet_id and to_wallet_id must be different",
                "details": {},
            },
        )
    if (new_from_id != transfer.from_wallet_id and from_wallet.is_archived) or (
        new_to_id != transfer.to_wallet_id and to_wallet.is_archived
    ):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "WALLET_ARCHIVED",
                "message": "Cannot move transfer to an archived wallet",
                "details": {},
            },
        )
    if from_wallet.currency != to_wallet.currency:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "WALLET_CURRENCY_MISMATCH",
                "message": "Transfers require wallets of the same currency",
                "details": {
                    "from_currency": from_wallet.currency,
                    "to_currency": to_wallet.currency,
                },
            },
        )

    transfer.from_wallet_id = from_wallet.id
    transfer.to_wallet_id = to_wallet.id
    transfer.currency = from_wallet.currency
    if "amount" in fields_set and req.amount is not None:
        transfer.amount = _to_decimal(req.amount)
    if "occurred_at" in fields_set and req.occurred_at is not None:
        transfer.occurred_at = ensure_utc(req.occurred_at) or transfer.occurred_at
    if "notes" in fields_set:
        transfer.notes = req.notes

    await db.flush()

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="update_transfer",
            target_type="finance_transfer",
            target_id=transfer.id,
            status="success",
            details={"fields": sorted(fields_set)},
            commit=False,
        )

    if commit:
        await db.commit()
        await db.refresh(transfer)

    return to_transfer_out(transfer)


async def delete_transfer(
    db: AsyncSession,
    user_id: str,
    transfer_id: str,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> None:
    transfer = (
        await db.execute(
            select(FinanceTransfer).where(
                FinanceTransfer.id == transfer_id,
                FinanceTransfer.user_id == user_id,
            )
        )
    ).scalar_one_or_none()
    if transfer is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "TRANSFER_NOT_FOUND",
                "message": "Transfer not found",
                "details": {},
            },
        )

    await db.delete(transfer)
    await db.flush()

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="delete_transfer",
            target_type="finance_transfer",
            target_id=transfer_id,
            status="success",
            details={"deleted_transfer_id": transfer_id},
            commit=False,
        )

    if commit:
        await db.commit()
