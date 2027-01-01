"""Subscriptions: recurring expenses that the user marks as paid instead of being recorded."""

from datetime import date, datetime, time, timedelta, tzinfo
from decimal import ROUND_HALF_UP, Decimal
from typing import Any

from fastapi import HTTPException, status
from sqlalchemy import delete, func, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.base import utcnow
from app.models.finance import FinanceRecurringTransaction, FinanceTransaction
from app.models.productivity import Reminder
from app.schemas.finance import RecurringUpdate
from app.schemas.subscription import (
    SubscriptionAdopt,
    SubscriptionCandidate,
    SubscriptionCreate,
    SubscriptionListResponse,
    SubscriptionOut,
    SubscriptionTotals,
    SubscriptionUpdate,
)
from app.services.audit import record_audit_log
from app.services.common import moment_of_day
from app.services.finance_recurring import (
    delete_recurring_transaction,
    first_occurrence_on_or_after,
    next_occurrence_after,
    update_recurring_transaction,
)
from app.services.finance_wallets import (
    WHOLE_CURRENCIES,
    _to_decimal,
    resolve_wallet_for_transaction,
)
from app.services.preference import get_or_create_preference
from app.services.reminder import get_user_zone

# A forgotten subscription may be a year late, not more. An older date is a mistyped one.
_OLDEST_DUE = timedelta(days=366)
# About two months: a monthly one was paid twice by then without a mark that it is used.
LOOK_AFTER = timedelta(days=60)
_REMIND_AT = time(9)

Row = FinanceRecurringTransaction


def _error(code: str, message: str, status_code: int = status.HTTP_409_CONFLICT) -> HTTPException:
    return HTTPException(
        status_code=status_code, detail={"code": code, "message": message, "details": {}}
    )


def _not_found() -> HTTPException:
    return _error("SUBSCRIPTION_NOT_FOUND", "Subscription not found", status.HTTP_404_NOT_FOUND)


def _changed() -> HTTPException:
    return _error("SUBSCRIPTION_CHANGED", "The next date of this subscription is another one")


def _per_year(amount: Decimal, frequency: str, interval: int) -> Decimal:
    """What it costs in a year.

    A year is 12 months and 365 days. So one of every 4 weeks counts 365 / 28 = 13.04 times a year
    and not 12 times, and a month is a twelfth of a year for all of them.
    """
    times = {
        "daily": Decimal(365),
        "weekly": Decimal(365) / 7,
        "monthly": Decimal(12),
        "yearly": Decimal(1),
    }[frequency]
    return amount * times / interval


def _rounded(amount: Decimal, currency: str) -> float:
    unit = Decimal(1) if currency in WHOLE_CURRENCIES else Decimal("0.01")
    return float(amount.quantize(unit, rounding=ROUND_HALF_UP))


async def _today(db: AsyncSession, user_id: str) -> tuple[date, tzinfo]:
    zone = await get_user_zone(db, user_id)
    return datetime.now(zone).date(), zone


async def _payment_counts(db: AsyncSession, user_id: str) -> dict[str, int]:
    found = await db.execute(
        select(FinanceTransaction.recurring_id, func.count())
        .where(
            FinanceTransaction.user_id == user_id,
            FinanceTransaction.recurring_id.is_not(None),
        )
        .group_by(FinanceTransaction.recurring_id)
    )
    return {recurring_id: count for recurring_id, count in found}


def _to_out(row: Row, today: date, zone: tzinfo, payment_count: int) -> SubscriptionOut:
    created_on = row.created_at.astimezone(zone).date()
    yearly = _per_year(_to_decimal(row.amount), row.frequency, row.interval)
    return SubscriptionOut(
        id=row.id,
        name=row.description,
        amount=float(_to_decimal(row.amount)),
        currency=row.currency,
        wallet_id=row.wallet_id,
        category=row.category,
        frequency=row.frequency,  # type: ignore[arg-type]
        interval=row.interval,
        next_due_on=row.next_due_date,
        is_active=row.is_active,
        remind_days=row.remind_days,
        last_used_on=row.last_used_on,
        created_on=created_on,
        # The app knows of no use but the one that the user marks.
        needs_look=row.is_active and today - (row.last_used_on or created_on) >= LOOK_AFTER,
        per_month=_rounded(yearly / 12, row.currency),
        payment_count=payment_count,
    )


async def _audit(db: AsyncSession, user_id: str, action: str, target_id: str) -> None:
    await record_audit_log(
        db,
        user_id,
        actor="user",
        action_type=action,
        target_type="subscription",
        target_id=target_id,
        status="success",
        commit=False,
    )


async def list_subscriptions(db: AsyncSession, user_id: str) -> SubscriptionListResponse:
    today, zone = await _today(db, user_id)
    rows = (
        await db.scalars(
            select(Row)
            .where(Row.user_id == user_id, Row.tx_type == "expense")
            .order_by(
                Row.is_active.desc(),
                Row.next_due_date.is_(None),
                Row.next_due_date,
                func.lower(Row.description),
                Row.id,
            )
        )
    ).all()
    sums: dict[str, tuple[Decimal, int]] = {}
    for row in rows:
        if row.is_subscription and row.is_active:
            total, count = sums.get(row.currency, (Decimal(0), 0))
            cost = _per_year(_to_decimal(row.amount), row.frequency, row.interval)
            sums[row.currency] = (total + cost, count + 1)
    counts = await _payment_counts(db, user_id)
    return SubscriptionListResponse(
        today=today,
        items=[
            _to_out(row, today, zone, counts.get(row.id, 0))
            for row in rows
            if row.is_subscription
        ],
        totals=[
            SubscriptionTotals(
                currency=currency,
                per_month=_rounded(total / 12, currency),
                per_year=_rounded(total, currency),
                count=count,
            )
            for currency, (total, count) in sorted(
                sums.items(), key=lambda item: (-item[1][1], item[0])
            )
        ],
        candidates=[
            SubscriptionCandidate(
                id=row.id,
                name=row.description,
                amount=float(_to_decimal(row.amount)),
                currency=row.currency,
                frequency=row.frequency,  # type: ignore[arg-type]
                interval=row.interval,
                next_due_on=row.next_due_date,
            )
            for row in rows
            if not row.is_subscription and row.is_active
        ],
    )


async def subscriptions_out(
    db: AsyncSession, user_id: str, rows: list[Row]
) -> list[SubscriptionOut]:
    today, zone = await _today(db, user_id)
    counts = await _payment_counts(db, user_id)
    return [_to_out(row, today, zone, counts.get(row.id, 0)) for row in rows]


async def _lock(db: AsyncSession, user_id: str, subscription_id: str) -> Row:
    """The subscription, held until the end of the transaction so that two requests take turns."""
    mine = (Row.id == subscription_id, Row.user_id == user_id, Row.is_subscription.is_(True))
    held = await db.execute(update(Row).where(*mine).values(updated_at=utcnow()))
    if not held.rowcount:  # type: ignore[attr-defined]
        raise _not_found()
    return (
        await db.scalars(select(Row).where(*mine).execution_options(populate_existing=True))
    ).one()


async def get_subscription(db: AsyncSession, user_id: str, subscription_id: str) -> SubscriptionOut:
    row = await db.scalar(
        select(Row).where(
            Row.id == subscription_id, Row.user_id == user_id, Row.is_subscription.is_(True)
        )
    )
    if row is None:
        raise _not_found()
    return (await subscriptions_out(db, user_id, [row]))[0]


async def _finish(
    db: AsyncSession, row: Row, action: str, *, record_audit: bool, commit: bool
) -> SubscriptionOut:
    if record_audit:
        await _audit(db, row.user_id, action, row.id)
    await db.flush()
    if commit:
        await db.commit()
        await db.refresh(row)
    return (await subscriptions_out(db, row.user_id, [row]))[0]


async def set_reminder(db: AsyncSession, row: Row) -> None:
    """Make the one reminder of the subscription fit its next date."""
    preference = await get_or_create_preference(db, row.user_id)
    zone = await get_user_zone(db, row.user_id)
    reminder = await db.scalar(
        select(Reminder).where(Reminder.recurring_id == row.id).order_by(Reminder.created_at)
    )
    days = row.remind_days
    moment = None
    if row.is_active and row.next_due_date is not None and days is not None:
        moment = datetime.combine(row.next_due_date - timedelta(days=days), _REMIND_AT, zone)
    if moment is None or moment <= utcnow():
        if reminder is not None:
            await db.delete(reminder)
        return
    name = row.description
    # Without the amount, as notifications can be read by others.
    if preference.language == "id":
        when = {0: "hari ini", 1: "besok"}.get(days or 0, f"{days} hari lagi")
        title = f"{name} ditagih {when}"
    else:
        when = {0: "today", 1: "tomorrow"}.get(days or 0, f"in {days} days")
        title = f"{name} is due {when}"
    if reminder is None:
        reminder = Reminder(user_id=row.user_id, recurring_id=row.id)
        db.add(reminder)
    reminder.title = title
    reminder.remind_at = moment
    reminder.status = "scheduled"


def _check_due(day: date, today: date) -> None:
    if day < today - _OLDEST_DUE:
        raise _error(
            "DUE_DATE_TOO_OLD", "This date is too long ago", status.HTTP_400_BAD_REQUEST
        )


async def create_subscription(
    db: AsyncSession,
    user_id: str,
    req: SubscriptionCreate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> SubscriptionOut:
    if req.id is not None:
        taken = await db.scalar(select(Row).where(Row.id == str(req.id)))
        if taken is not None:
            if taken.user_id != user_id:
                raise _error("ID_IN_USE", "This id is in use")
            return await get_subscription(db, user_id, taken.id)
    today, _ = await _today(db, user_id)
    _check_due(req.next_due_on, today)
    wallet, currency = await resolve_wallet_for_transaction(
        db, user_id, wallet_id=req.wallet_id, currency=None, currency_explicit=False
    )
    row = Row(
        user_id=user_id,
        wallet_id=wallet.id,
        tx_type="expense",
        amount=_to_decimal(req.amount),
        currency=currency,
        category=req.category or "bills",
        description=req.name,
        frequency=req.frequency,
        interval=req.interval,
        start_date=req.next_due_on,
        next_due_date=req.next_due_on,
        is_active=True,
        is_subscription=True,
        remind_days=req.remind_days,
    )
    if req.id is not None:
        row.id = str(req.id)
    db.add(row)
    try:
        await db.flush()
    except IntegrityError:
        # The same request came in between.
        await db.rollback()
        return await get_subscription(db, user_id, str(req.id))
    await set_reminder(db, row)
    return await _finish(
        db, row, "create_subscription", record_audit=record_audit, commit=commit
    )


async def adopt_recurring(
    db: AsyncSession, user_id: str, req: SubscriptionAdopt
) -> SubscriptionOut:
    """Turn a recurring expense into a subscription. From then on the user marks it as paid."""
    row = await db.scalar(
        select(Row).where(Row.id == req.recurring_id, Row.user_id == user_id)
    )
    if row is None:
        raise _error(
            "RECURRING_NOT_FOUND",
            "Recurring transaction rule not found",
            status.HTTP_404_NOT_FOUND,
        )
    if row.is_subscription:
        return await get_subscription(db, user_id, row.id)
    if row.tx_type != "expense":
        raise _error(
            "NOT_AN_EXPENSE", "Only an expense can be a subscription", status.HTTP_400_BAD_REQUEST
        )
    row.is_subscription = True
    row.remind_days = req.remind_days
    await set_reminder(db, row)
    return await _finish(db, row, "create_subscription", record_audit=True, commit=True)


async def _is_recorded(db: AsyncSession, row: Row, day: date) -> bool:
    found = await db.scalar(
        select(FinanceTransaction.id).where(
            FinanceTransaction.recurring_id == row.id,
            FinanceTransaction.recurring_occurrence_date == day,
        )
    )
    return found is not None


async def _reschedule(db: AsyncSession, row: Row, req: SubscriptionUpdate, today: date) -> None:
    due = req.next_due_on or row.next_due_date or today
    frequency = req.frequency or row.frequency
    interval = req.interval or row.interval
    if req.next_due_on is not None:
        _check_due(due, today)
        if await _is_recorded(db, row, due):
            raise _error("SUBSCRIPTION_DAY_PAID", "This date is already paid")
    # A subscription of the 31st stays one of the 31st after a February, unless its date moves.
    fits = (
        first_occurrence_on_or_after(
            row.start_date,
            frequency,  # type: ignore[arg-type]
            interval,
            due,
            None,
        )
        == due
    )
    if req.next_due_on is not None or not fits:
        row.start_date = due
    row.frequency = frequency
    row.interval = interval
    row.next_due_date = due
    row.end_date = None


async def update_subscription(
    db: AsyncSession,
    user_id: str,
    subscription_id: str,
    req: SubscriptionUpdate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> SubscriptionOut:
    row = await _lock(db, user_id, subscription_id)
    today, _ = await _today(db, user_id)
    given = req.model_dump(exclude_unset=True)
    plain: dict[str, Any] = {
        target: given[field]
        for field, target in (
            ("name", "description"),
            ("amount", "amount"),
            ("wallet_id", "wallet_id"),
            ("category", "category"),
            ("is_active", "is_active"),
        )
        if given.get(field) is not None
    }
    if plain:
        # Pausing and going on work as for every recurring transaction.
        await update_recurring_transaction(
            db,
            user_id,
            row.id,
            RecurringUpdate.model_validate(plain),
            record_audit=False,
            commit=False,
        )
    schedule = {field: given.get(field) for field in ("frequency", "interval", "next_due_on")}
    if any(value is not None for value in schedule.values()):
        await _reschedule(db, row, req, today)
    if "remind_days" in given:
        row.remind_days = given["remind_days"]
    await set_reminder(db, row)
    return await _finish(
        db, row, "update_subscription", record_audit=record_audit, commit=commit
    )


async def settle_period(
    db: AsyncSession,
    user_id: str,
    subscription_id: str,
    due_on: date,
    *,
    is_paid: bool,
    record_audit: bool = True,
    commit: bool = True,
) -> SubscriptionOut:
    """Record the payment of one date, or skip it, and go on to the next date."""
    row = await _lock(db, user_id, subscription_id)
    today, zone = await _today(db, user_id)
    due = row.next_due_date
    action = "pay_subscription" if is_paid else "skip_subscription"
    if due is not None and due_on < due:
        # A second tap. The first one has settled this date.
        return await _finish(db, row, action, record_audit=False, commit=commit)
    if not row.is_active:
        raise _error("SUBSCRIPTION_PAUSED", "This subscription is paused")
    if due is None or due_on != due:
        raise _changed()
    if is_paid and not await _is_recorded(db, row, due):
        db.add(
            FinanceTransaction(
                user_id=user_id,
                wallet_id=row.wallet_id,
                recurring_id=row.id,
                recurring_occurrence_date=due,
                tx_type="expense",
                amount=_to_decimal(row.amount),
                currency=row.currency,
                category=row.category,
                description=row.description,
                # Paid on its date, or today when it is paid before.
                occurred_at=moment_of_day(min(due, today), zone),
                notes=row.notes,
            )
        )
    following = next_occurrence_after(
        row.start_date,
        row.frequency,  # type: ignore[arg-type]
        row.interval,
        due,
        row.end_date,
    )
    row.last_run_date = due
    row.next_due_date = following
    row.is_active = following is not None
    await set_reminder(db, row)
    return await _finish(db, row, action, record_audit=record_audit, commit=commit)


async def reopen_period(
    db: AsyncSession,
    user_id: str,
    subscription_id: str,
    due_on: date,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> SubscriptionOut:
    """Take back the last payment, with its transaction, or the last skip."""
    row = await _lock(db, user_id, subscription_id)
    if row.next_due_date == due_on:
        # A second tap.
        return await _finish(db, row, "reopen_subscription", record_audit=False, commit=commit)
    schedule = (row.start_date, row.frequency, row.interval)
    is_date = first_occurrence_on_or_after(*schedule, due_on, row.end_date) == due_on  # type: ignore[arg-type]
    if not is_date or next_occurrence_after(*schedule, due_on, row.end_date) != row.next_due_date:  # type: ignore[arg-type]
        raise _changed()
    await db.execute(
        delete(FinanceTransaction).where(
            FinanceTransaction.recurring_id == row.id,
            FinanceTransaction.recurring_occurrence_date == due_on,
        )
    )
    row.last_run_date = await db.scalar(
        select(func.max(FinanceTransaction.recurring_occurrence_date)).where(
            FinanceTransaction.recurring_id == row.id
        )
    )
    row.next_due_date = due_on
    row.is_active = True
    await set_reminder(db, row)
    return await _finish(
        db, row, "reopen_subscription", record_audit=record_audit, commit=commit
    )


async def mark_used(
    db: AsyncSession,
    user_id: str,
    subscription_id: str,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> SubscriptionOut:
    row = await _lock(db, user_id, subscription_id)
    row.last_used_on = (await _today(db, user_id))[0]
    return await _finish(db, row, "use_subscription", record_audit=record_audit, commit=commit)


async def delete_subscription(
    db: AsyncSession,
    user_id: str,
    subscription_id: str,
    *,
    delete_transactions: bool | None = None,
    record_audit: bool = True,
    commit: bool = True,
) -> None:
    """Its payments stay in the wallets unless `delete_transactions` is true."""
    row = await _lock(db, user_id, subscription_id)
    if delete_transactions:
        await db.execute(
            delete(FinanceTransaction).where(
                FinanceTransaction.user_id == user_id, FinanceTransaction.recurring_id == row.id
            )
        )
    await delete_recurring_transaction(db, user_id, row.id, record_audit=False, commit=False)
    if record_audit:
        await _audit(db, user_id, "delete_subscription", subscription_id)
    if commit:
        await db.commit()
