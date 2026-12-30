import asyncio
import calendar
import csv
import io
import logging
from datetime import UTC, date, datetime, timedelta, tzinfo

from fastapi import HTTPException, status
from sqlalchemy import or_, select, update
from sqlalchemy.exc import OperationalError
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm.exc import StaleDataError

from app.models.base import utcnow
from app.models.finance import (
    FinanceRecurringTransaction,
    FinanceTransaction,
    FinanceTransfer,
    FinanceWallet,
)
from app.schemas.finance import (
    RecurringCreate,
    RecurringFrequency,
    RecurringListResponse,
    RecurringOut,
    RecurringRunResponse,
    RecurringUpdate,
    TransactionOut,
    TransactionType,
)
from app.services.audit import record_audit_log
from app.services.common import ensure_utc, resolve_timezone
from app.services.finance import infer_finance_category, to_transaction_out
from app.services.finance_stats import (
    _invalid_period,
    _local_date_range_to_utc,
    _parse_local_date,
)
from app.services.finance_wallets import _to_decimal, resolve_wallet_for_transaction
from app.services.preference import get_or_create_preference

logger = logging.getLogger(__name__)

_MAX_PAST_OCCURRENCES = 1000
# So that a sheet that adds up the expenses leaves lent money out.
_LOAN_TYPES = {"expense": "debt_out", "income": "debt_in"}
_FORMULA_PREFIXES = ("=", "+", "-", "@", "\t", "\r")
_CSV_HEADER = (
    "date",
    "time",
    "type",
    "amount",
    "currency",
    "category",
    "wallet",
    "to_wallet",
    "description",
    "notes",
)


def _recurring_not_found() -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_404_NOT_FOUND,
        detail={
            "code": "RECURRING_NOT_FOUND",
            "message": "Recurring transaction rule not found",
            "details": {},
        },
    )


def _occurrence_at_index(
    start_date: date,
    frequency: RecurringFrequency,
    interval: int,
    index: int,
) -> date | None:
    if index <= 0:
        return start_date
    try:
        if frequency == "daily":
            return start_date + timedelta(days=index * interval)
        if frequency == "weekly":
            return start_date + timedelta(weeks=index * interval)
        if frequency == "monthly":
            total_months = (start_date.year * 12 + (start_date.month - 1)) + index * interval
            year, month_zero = divmod(total_months, 12)
            if year > 9999:
                return None
            month = month_zero + 1
            max_day = calendar.monthrange(year, month)[1]
            return date(year, month, min(start_date.day, max_day))
        if frequency == "yearly":
            year = start_date.year + index * interval
            if year > 9999:
                return None
            max_day = calendar.monthrange(year, start_date.month)[1]
            return date(year, start_date.month, min(start_date.day, max_day))
    except OverflowError:
        return None
    return None


def first_occurrence_on_or_after(
    start_date: date,
    frequency: RecurringFrequency,
    interval: int,
    min_date: date,
    end_date: date | None,
) -> date | None:
    if end_date is not None and min_date > end_date:
        return None

    if min_date <= start_date:
        cand: date | None = start_date
    else:
        if frequency == "daily":
            k = (min_date - start_date).days // interval
        elif frequency == "weekly":
            k = (min_date - start_date).days // (7 * interval)
        elif frequency == "monthly":
            months_diff = (min_date.year - start_date.year) * 12 + (
                min_date.month - start_date.month
            )
            k = max(0, months_diff // interval)
        else:
            k = max(0, (min_date.year - start_date.year) // interval)

        cand = _occurrence_at_index(start_date, frequency, interval, k)
        while cand is not None and cand < min_date:
            k += 1
            cand = _occurrence_at_index(start_date, frequency, interval, k)
        while k > 0:
            prev_cand = _occurrence_at_index(start_date, frequency, interval, k - 1)
            if prev_cand is not None and prev_cand >= min_date:
                k -= 1
                cand = prev_cand
            else:
                break

    if cand is None:
        return None
    if end_date is not None and cand > end_date:
        return None
    return cand


def next_occurrence_after(
    start_date: date,
    frequency: RecurringFrequency,
    interval: int,
    after_date: date,
    end_date: date | None,
) -> date | None:
    if after_date >= date.max:
        return None
    return first_occurrence_on_or_after(
        start_date,
        frequency,
        interval,
        after_date + timedelta(days=1),
        end_date,
    )


def _reject_too_many_past_dates(
    next_due: date | None,
    frequency: RecurringFrequency,
    interval: int,
    end_date: date | None,
    now_utc: datetime,
) -> None:
    """Bound how many transactions one rule can create at once (a mistyped year, for example)."""
    if next_due is None:
        return
    last = now_utc.date() if end_date is None else min(end_date, now_utc.date())
    beyond_limit = _occurrence_at_index(next_due, frequency, interval, _MAX_PAST_OCCURRENCES)
    if beyond_limit is not None and beyond_limit <= last:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "TOO_MANY_PAST_DATES",
                "message": (
                    f"The rule would create more than {_MAX_PAST_OCCURRENCES} past "
                    "transactions; choose a later start_date"
                ),
                "details": {"max_past_dates": _MAX_PAST_OCCURRENCES},
            },
        )


def to_recurring_out(row: FinanceRecurringTransaction) -> RecurringOut:
    return RecurringOut(
        id=row.id,
        tx_type=row.tx_type,  # type: ignore[arg-type]
        amount=float(_to_decimal(row.amount)),
        currency=row.currency,
        wallet_id=row.wallet_id,
        category=row.category,
        description=row.description,
        notes=row.notes,
        frequency=row.frequency,  # type: ignore[arg-type]
        interval=row.interval,
        start_date=row.start_date,
        end_date=row.end_date,
        next_due_date=row.next_due_date,
        last_run_date=row.last_run_date,
        is_active=row.is_active,
        created_at=ensure_utc(row.created_at) or utcnow(),
        updated_at=ensure_utc(row.updated_at) or utcnow(),
    )


async def list_recurring_transactions(
    db: AsyncSession,
    user_id: str,
) -> RecurringListResponse:
    rows = (
        (
            await db.execute(
                select(FinanceRecurringTransaction)
                .where(
                    FinanceRecurringTransaction.user_id == user_id,
                    FinanceRecurringTransaction.is_subscription.is_(False),
                )
                .order_by(
                    FinanceRecurringTransaction.is_active.desc(),
                    FinanceRecurringTransaction.next_due_date.is_(None).asc(),
                    FinanceRecurringTransaction.next_due_date.asc(),
                    FinanceRecurringTransaction.created_at.asc(),
                    FinanceRecurringTransaction.id.asc(),
                )
            )
        )
        .scalars()
        .all()
    )
    items = [to_recurring_out(r) for r in rows]
    return RecurringListResponse(items=items, total=len(items))


async def create_recurring_transaction(
    db: AsyncSession,
    user_id: str,
    req: RecurringCreate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> RecurringOut:
    _reject_too_many_past_dates(
        req.start_date, req.frequency, req.interval, req.end_date, utcnow()
    )
    wallet, resolved_currency = await resolve_wallet_for_transaction(
        db,
        user_id,
        wallet_id=req.wallet_id,
        currency=None,
        currency_explicit=False,
    )
    category = req.category or infer_finance_category(req.description, req.tx_type)

    row = FinanceRecurringTransaction(
        user_id=user_id,
        wallet_id=wallet.id,
        tx_type=req.tx_type,
        amount=_to_decimal(req.amount),
        currency=resolved_currency,
        category=category,
        description=req.description,
        notes=req.notes,
        frequency=req.frequency,
        interval=req.interval,
        start_date=req.start_date,
        end_date=req.end_date,
        next_due_date=req.start_date,
        last_run_date=None,
        is_active=True,
    )
    db.add(row)
    await db.flush()

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="create_recurring_transaction",
            target_type="finance_recurring_transaction",
            target_id=row.id,
            status="success",
            details={
                "wallet_id": row.wallet_id,
                "tx_type": row.tx_type,
                "amount": float(row.amount),
                "currency": row.currency,
                "frequency": row.frequency,
                "interval": row.interval,
                "start_date": row.start_date.isoformat(),
            },
            commit=False,
        )

    if commit:
        await db.commit()
        await db.refresh(row)

    return to_recurring_out(row)


async def update_recurring_transaction(
    db: AsyncSession,
    user_id: str,
    recurring_id: str,
    req: RecurringUpdate,
    *,
    now_utc: datetime | None = None,
    record_audit: bool = True,
    commit: bool = True,
) -> RecurringOut:
    row = (
        await db.execute(
            select(FinanceRecurringTransaction).where(
                FinanceRecurringTransaction.id == recurring_id,
                FinanceRecurringTransaction.user_id == user_id,
            )
        )
    ).scalar_one_or_none()
    if row is None:
        raise _recurring_not_found()

    fields_set = req.model_fields_set
    was_active = row.is_active

    effective_start = (
        req.start_date
        if ("start_date" in fields_set and req.start_date is not None)
        else row.start_date
    )
    effective_end = req.end_date if "end_date" in fields_set else row.end_date
    if effective_end is not None and effective_end < effective_start:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail={
                "code": "INVALID_DATE_RANGE",
                "message": "end_date must be on or after start_date",
                "details": {
                    "start_date": effective_start.isoformat(),
                    "end_date": effective_end.isoformat(),
                },
            },
        )

    target_wallet_id = row.wallet_id
    if "wallet_id" in fields_set and req.wallet_id is not None:
        wallet, resolved_currency = await resolve_wallet_for_transaction(
            db,
            user_id,
            wallet_id=req.wallet_id,
            currency=None,
            currency_explicit=False,
        )
        row.wallet_id = wallet.id
        row.currency = resolved_currency
        target_wallet_id = wallet.id

    reactivating = (
        "is_active" in fields_set and req.is_active is True and not was_active
    )
    if reactivating:
        target_wallet = (
            await db.execute(
                select(FinanceWallet).where(
                    FinanceWallet.id == target_wallet_id,
                    FinanceWallet.user_id == user_id,
                )
            )
        ).scalar_one_or_none()
        if target_wallet is not None and target_wallet.is_archived:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail={
                    "code": "WALLET_ARCHIVED",
                    "message": "Cannot reactivate a recurring rule on an archived wallet",
                    "details": {},
                },
            )

    if "tx_type" in fields_set and req.tx_type is not None:
        row.tx_type = req.tx_type
    if "amount" in fields_set and req.amount is not None:
        row.amount = _to_decimal(req.amount)
    if "description" in fields_set and req.description is not None:
        row.description = req.description
    if "category" in fields_set and req.category is not None:
        row.category = req.category
    if "notes" in fields_set:
        row.notes = req.notes
    if "frequency" in fields_set and req.frequency is not None:
        row.frequency = req.frequency
    if "interval" in fields_set and req.interval is not None:
        row.interval = req.interval
    if "start_date" in fields_set and req.start_date is not None:
        row.start_date = req.start_date
    if "end_date" in fields_set:
        row.end_date = req.end_date

    schedule_changed = bool(
        fields_set & {"frequency", "interval", "start_date", "end_date"}
    )

    if "is_active" in fields_set and req.is_active is False:
        row.is_active = False

    if reactivating:
        pref = await get_or_create_preference(db, user_id)
        zone, _ = resolve_timezone(pref.timezone)
        effective_now = ensure_utc(now_utc) or utcnow()
        today_local = effective_now.astimezone(zone).date()
        min_date = today_local
        if row.last_run_date is not None and row.last_run_date >= today_local:
            min_date = row.last_run_date + timedelta(days=1)
        next_due = first_occurrence_on_or_after(
            row.start_date,
            row.frequency,  # type: ignore[arg-type]
            row.interval,
            min_date,
            row.end_date,
        )
        row.next_due_date = next_due
        row.is_active = next_due is not None
    elif schedule_changed:
        min_date = (
            row.last_run_date + timedelta(days=1)
            if row.last_run_date is not None
            else row.start_date
        )
        next_due = first_occurrence_on_or_after(
            row.start_date,
            row.frequency,  # type: ignore[arg-type]
            row.interval,
            min_date,
            row.end_date,
        )
        row.next_due_date = next_due
        if next_due is None:
            row.is_active = False
        elif row.is_active:
            _reject_too_many_past_dates(
                next_due,
                row.frequency,  # type: ignore[arg-type]
                row.interval,
                row.end_date,
                ensure_utc(now_utc) or utcnow(),
            )

    try:
        await db.flush()
    except StaleDataError as exc:
        await db.rollback()
        raise _recurring_not_found() from exc

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="update_recurring_transaction",
            target_type="finance_recurring_transaction",
            target_id=row.id,
            status="success",
            details={"fields": sorted(fields_set)},
            commit=False,
        )

    if commit:
        await db.commit()
        await db.refresh(row)

    return to_recurring_out(row)


async def delete_recurring_transaction(
    db: AsyncSession,
    user_id: str,
    recurring_id: str,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> None:
    row = (
        await db.execute(
            select(FinanceRecurringTransaction).where(
                FinanceRecurringTransaction.id == recurring_id,
                FinanceRecurringTransaction.user_id == user_id,
            )
        )
    ).scalar_one_or_none()
    if row is None:
        raise _recurring_not_found()

    await db.execute(
        update(FinanceTransaction)
        .where(
            FinanceTransaction.user_id == user_id,
            FinanceTransaction.recurring_id == recurring_id,
        )
        .values(recurring_id=None)
    )
    await db.delete(row)
    await db.flush()

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="delete_recurring_transaction",
            target_type="finance_recurring_transaction",
            target_id=recurring_id,
            status="success",
            details={"deleted_recurring_id": recurring_id},
            commit=False,
        )

    if commit:
        await db.commit()


async def _run_single_rule_due(
    db: AsyncSession,
    rule_id: str,
    rule_user_id: str,
    zone: tzinfo,
    today_local: date,
    effective_now: datetime,
) -> list[TransactionOut]:
    created: list[TransactionOut] = []

    while True:
        claimed_or_done = False
        for attempt in range(6):
            try:
                rule = (
                    await db.execute(
                        select(FinanceRecurringTransaction).where(
                            FinanceRecurringTransaction.id == rule_id,
                            FinanceRecurringTransaction.user_id == rule_user_id,
                        )
                    )
                ).scalar_one_or_none()
                if (
                    rule is None
                    or not rule.is_active
                    or rule.is_subscription
                    or rule.next_due_date is None
                    or rule.next_due_date > today_local
                ):
                    return created

                occ_date = rule.next_due_date
                new_next_due = next_occurrence_after(
                    rule.start_date,
                    rule.frequency,  # type: ignore[arg-type]
                    rule.interval,
                    occ_date,
                    rule.end_date,
                )
                if new_next_due is not None and new_next_due <= occ_date:
                    return created
                new_is_active = new_next_due is not None

                claim_stmt = (
                    update(FinanceRecurringTransaction)
                    .where(
                        FinanceRecurringTransaction.id == rule_id,
                        FinanceRecurringTransaction.user_id == rule_user_id,
                        FinanceRecurringTransaction.is_active.is_(True),
                        FinanceRecurringTransaction.next_due_date == occ_date,
                    )
                    .values(
                        last_run_date=occ_date,
                        next_due_date=new_next_due,
                        is_active=new_is_active,
                        updated_at=effective_now,
                    )
                )
                claim_res = await db.execute(claim_stmt)
                if (claim_res.rowcount or 0) != 1:
                    await db.rollback()
                    claimed_or_done = True
                    break

                already_created = (
                    await db.execute(
                        select(FinanceTransaction.id).where(
                            FinanceTransaction.recurring_id == rule_id,
                            FinanceTransaction.recurring_occurrence_date == occ_date,
                        )
                    )
                ).scalar_one_or_none()
                if already_created is not None:
                    # An edit that raced with a run can move the rule back to this date.
                    await db.commit()
                    claimed_or_done = True
                    break

                occurred_at = datetime(
                    occ_date.year,
                    occ_date.month,
                    occ_date.day,
                    0,
                    0,
                    0,
                    tzinfo=zone,
                ).astimezone(UTC)

                tx = FinanceTransaction(
                    user_id=rule.user_id,
                    wallet_id=rule.wallet_id,
                    recurring_id=rule.id,
                    recurring_occurrence_date=occ_date,
                    tx_type=rule.tx_type,
                    amount=_to_decimal(rule.amount),
                    currency=rule.currency,
                    category=rule.category,
                    description=rule.description,
                    occurred_at=occurred_at,
                    notes=rule.notes,
                )
                db.add(tx)
                await db.flush()
                await db.commit()
                await db.refresh(tx)
                created.append(to_transaction_out(tx))
                claimed_or_done = True
                break
            except OperationalError as exc:
                await db.rollback()
                if "locked" not in str(exc).lower() or attempt >= 5:
                    raise
                await asyncio.sleep(0.02 * (attempt + 1))

        if not claimed_or_done:
            break

    return created


async def run_due_recurring_transactions(
    db: AsyncSession,
    *,
    user_id: str | None = None,
    now_utc: datetime | None = None,
) -> RecurringRunResponse:
    effective_now = ensure_utc(now_utc) or utcnow()

    stmt = (
        select(
            FinanceRecurringTransaction.id,
            FinanceRecurringTransaction.user_id,
            FinanceRecurringTransaction.next_due_date,
        )
        .where(
            FinanceRecurringTransaction.is_active.is_(True),
            FinanceRecurringTransaction.next_due_date.is_not(None),
            FinanceRecurringTransaction.is_subscription.is_(False),
        )
        .order_by(
            FinanceRecurringTransaction.next_due_date.asc(),
            FinanceRecurringTransaction.id.asc(),
        )
    )
    if user_id is not None:
        stmt = stmt.where(FinanceRecurringTransaction.user_id == user_id)

    candidates = (await db.execute(stmt)).all()
    zone_by_user: dict[str, tuple[tzinfo, date]] = {}
    due_rules: list[tuple[str, str, tzinfo, date]] = []

    for rule_id, rule_user_id, next_due in candidates:
        if next_due is None:
            continue
        user_zone_info = zone_by_user.get(rule_user_id)
        if user_zone_info is None:
            pref = await get_or_create_preference(db, rule_user_id)
            zone, _ = resolve_timezone(pref.timezone)
            today_local = effective_now.astimezone(zone).date()
            user_zone_info = (zone, today_local)
            zone_by_user[rule_user_id] = user_zone_info

        zone, today_local = user_zone_info
        if next_due <= today_local:
            due_rules.append((rule_id, rule_user_id, zone, today_local))

    all_created: list[TransactionOut] = []
    for rule_id, rule_user_id, zone, today_local in due_rules:
        try:
            created = await _run_single_rule_due(
                db,
                rule_id,
                rule_user_id,
                zone,
                today_local,
                effective_now,
            )
            all_created.extend(created)
        except Exception:
            await db.rollback()
            logger.warning(
                "Failed to run due recurring transaction rule %s for user %s",
                rule_id,
                rule_user_id,
                exc_info=True,
            )

    return RecurringRunResponse(created=len(all_created), transactions=all_created)


def _sanitize_csv_cell(value: str) -> str:
    if value and value[0] in _FORMULA_PREFIXES:
        return f"'{value}"
    return value


async def export_finance_csv(
    db: AsyncSession,
    user_id: str,
    *,
    start_date: str | None = None,
    end_date: str | None = None,
    wallet_id: str | None = None,
    tx_type: TransactionType | None = None,
    category: str | None = None,
    include_transfers: bool = True,
) -> tuple[bytes, str]:
    pref = await get_or_create_preference(db, user_id)
    zone, _ = resolve_timezone(pref.timezone)

    start_clean = start_date.strip() if start_date is not None else ""
    end_clean = end_date.strip() if end_date is not None else ""
    start_d = _parse_local_date(start_clean, "start_date") if start_clean else None
    end_d = _parse_local_date(end_clean, "end_date") if end_clean else None

    if start_d is not None and end_d is not None and end_d < start_d:
        raise _invalid_period(
            "end_date must be on or after start_date",
            {"start_date": start_d.isoformat(), "end_date": end_d.isoformat()},
        )

    start_utc: datetime | None = None
    end_utc: datetime | None = None
    if start_d is not None and end_d is not None:
        start_utc, end_utc = _local_date_range_to_utc(start_d, end_d, zone)
    elif start_d is not None:
        start_utc, _ = _local_date_range_to_utc(start_d, start_d, zone)
    elif end_d is not None:
        _, end_utc = _local_date_range_to_utc(end_d, end_d, zone)

    wid = wallet_id.strip() if wallet_id is not None and wallet_id.strip() else None
    if wid is not None:
        wallet_exists = (
            await db.execute(
                select(FinanceWallet.id).where(
                    FinanceWallet.id == wid,
                    FinanceWallet.user_id == user_id,
                )
            )
        ).scalar_one_or_none()
        if wallet_exists is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={
                    "code": "WALLET_NOT_FOUND",
                    "message": "Wallet not found",
                    "details": {},
                },
            )

    cat_norm = category.strip().lower() if category is not None and category.strip() else None

    wallet_rows = (
        await db.execute(
            select(FinanceWallet.id, FinanceWallet.name).where(
                FinanceWallet.user_id == user_id
            )
        )
    ).all()
    wallet_names: dict[str, str] = {w_id: w_name for w_id, w_name in wallet_rows}

    tx_query = select(FinanceTransaction).where(FinanceTransaction.user_id == user_id)
    if wid is not None:
        tx_query = tx_query.where(FinanceTransaction.wallet_id == wid)
    if tx_type is not None or cat_norm is not None:
        tx_query = tx_query.where(FinanceTransaction.is_loan.is_(False))
    if tx_type is not None:
        tx_query = tx_query.where(FinanceTransaction.tx_type == tx_type)
    if cat_norm is not None:
        tx_query = tx_query.where(FinanceTransaction.category == cat_norm)
    if start_utc is not None:
        tx_query = tx_query.where(FinanceTransaction.occurred_at >= start_utc)
    if end_utc is not None:
        tx_query = tx_query.where(FinanceTransaction.occurred_at < end_utc)

    tx_rows = (await db.execute(tx_query)).scalars().all()

    should_include_transfers = include_transfers and tx_type is None and cat_norm is None
    transfer_rows: list[FinanceTransfer] = []
    if should_include_transfers:
        tr_query = select(FinanceTransfer).where(FinanceTransfer.user_id == user_id)
        if wid is not None:
            tr_query = tr_query.where(
                or_(
                    FinanceTransfer.from_wallet_id == wid,
                    FinanceTransfer.to_wallet_id == wid,
                )
            )
        if start_utc is not None:
            tr_query = tr_query.where(FinanceTransfer.occurred_at >= start_utc)
        if end_utc is not None:
            tr_query = tr_query.where(FinanceTransfer.occurred_at < end_utc)
        transfer_rows = list((await db.execute(tr_query)).scalars().all())

    entries: list[tuple[datetime, datetime, str, list[str]]] = []
    for tx in tx_rows:
        occ_utc = ensure_utc(tx.occurred_at) or utcnow()
        created_utc = ensure_utc(tx.created_at) or occ_utc
        local_dt = occ_utc.astimezone(zone)
        entries.append(
            (
                occ_utc,
                created_utc,
                tx.id,
                [
                    local_dt.strftime("%Y-%m-%d"),
                    local_dt.strftime("%H:%M:%S"),
                    _LOAN_TYPES[tx.tx_type] if tx.is_loan else tx.tx_type,
                    f"{_to_decimal(tx.amount):.2f}",
                    _sanitize_csv_cell(tx.currency),
                    _sanitize_csv_cell(tx.category),
                    _sanitize_csv_cell(wallet_names.get(tx.wallet_id, "")),
                    "",
                    _sanitize_csv_cell(tx.description),
                    _sanitize_csv_cell(tx.notes or ""),
                ],
            )
        )

    for tr in transfer_rows:
        occ_utc = ensure_utc(tr.occurred_at) or utcnow()
        created_utc = ensure_utc(tr.created_at) or occ_utc
        local_dt = occ_utc.astimezone(zone)
        entries.append(
            (
                occ_utc,
                created_utc,
                tr.id,
                [
                    local_dt.strftime("%Y-%m-%d"),
                    local_dt.strftime("%H:%M:%S"),
                    "transfer",
                    f"{_to_decimal(tr.amount):.2f}",
                    _sanitize_csv_cell(tr.currency),
                    "",
                    _sanitize_csv_cell(wallet_names.get(tr.from_wallet_id, "")),
                    _sanitize_csv_cell(wallet_names.get(tr.to_wallet_id, "")),
                    "",
                    _sanitize_csv_cell(tr.notes or ""),
                ],
            )
        )

    entries.sort(key=lambda item: (item[0], item[1], item[2]), reverse=True)

    buf = io.StringIO()
    writer = csv.writer(buf, lineterminator="\r\n")
    writer.writerow(_CSV_HEADER)
    for _, _, _, row_cells in entries:
        writer.writerow(row_cells)

    start_label = start_d.isoformat() if start_d is not None else "all"
    end_label = end_d.isoformat() if end_d is not None else "all"
    filename = f"finance-{start_label}-{end_label}.csv"
    payload = b"\xef\xbb\xbf" + buf.getvalue().encode("utf-8")
    return payload, filename
