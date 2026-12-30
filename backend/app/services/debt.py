from collections.abc import Sequence
from datetime import UTC, date, datetime, time, timedelta
from decimal import ROUND_DOWN, Decimal
from typing import Any
from uuid import UUID

from fastapi import HTTPException, status
from sqlalchemy import select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.base import utcnow
from app.models.debt import Bill, Debt, DebtPayment
from app.models.finance import FinanceTransaction
from app.models.productivity import Reminder
from app.schemas.debt import (
    BillCreate,
    BillOut,
    BillWithShares,
    DebtCreate,
    DebtListResponse,
    DebtOut,
    DebtTotals,
    DebtUpdate,
    PaymentCreate,
    PaymentOut,
)
from app.schemas.finance import TransactionCreate, TransactionType
from app.services.audit import record_audit_log
from app.services.finance import create_transaction
from app.services.finance_wallets import _to_decimal, resolve_wallet_for_transaction
from app.services.reminder import get_user_zone

_ZERO = Decimal("0.00")
# Currencies without small change in daily use. Others are split to the cent.
_WHOLE_CURRENCIES = {"IDR", "JPY", "KRW", "VND"}


def _error(code: str, message: str, status_code: int, **details: object) -> HTTPException:
    return HTTPException(
        status_code=status_code, detail={"code": code, "message": message, "details": details}
    )


def split_evenly(total: Decimal, people: int, currency: str) -> tuple[Decimal, Decimal]:
    """The part of the user and that of each other person, for people with the user among them.

    The others pay equal parts, rounded down. The user, who paid the bill, carries what is left
    over, so that nobody is asked for more than an equal part and the parts add up to the bill.
    """
    unit = Decimal(1) if currency in _WHOLE_CURRENCIES else Decimal("0.01")
    each = (total / people).quantize(unit, rounding=ROUND_DOWN)
    return total - each * (people - 1), each.quantize(_ZERO)


async def _today(db: AsyncSession, user_id: str) -> date:
    return datetime.now(await get_user_zone(db, user_id)).date()


async def _day_or_today(db: AsyncSession, user_id: str, day: date | None) -> date:
    today = await _today(db, user_id)
    if day is not None and day > today:
        raise _error(
            "DATE_IN_FUTURE", "This day is still to come", status.HTTP_400_BAD_REQUEST
        )
    return day or today


async def _move_money(
    db: AsyncSession,
    user_id: str,
    *,
    wallet_id: str,
    tx_type: TransactionType,
    amount: Decimal,
    currency: str,
    description: str,
    day: date,
    is_loan: bool = True,
) -> str:
    """Record that money moved in a wallet. Returns the id of the transaction."""
    zone = await get_user_zone(db, user_id)
    now = datetime.now(zone)
    # An earlier day has no known time. Its noon stays on that day in the zones around.
    moment = now if day == now.date() else datetime.combine(day, time(12), zone)
    out = await create_transaction(
        db,
        user_id,
        TransactionCreate(
            tx_type=tx_type,
            amount=float(amount),
            currency=currency,
            wallet_id=wallet_id,
            description=description,
            category="other" if is_loan else None,
            occurred_at=moment.astimezone(UTC),
        ),
        record_audit=False,
        commit=False,
    )
    if is_loan:
        await db.execute(
            update(FinanceTransaction)
            .where(FinanceTransaction.id == out.id)
            .values(is_loan=True)
        )
    return out.id


async def _delete_transactions(db: AsyncSession, user_id: str, ids: Sequence[str | None]) -> None:
    for transaction_id in ids:
        row = await db.scalar(
            select(FinanceTransaction).where(
                FinanceTransaction.id == transaction_id, FinanceTransaction.user_id == user_id
            )
        )
        if row is not None:
            await db.delete(row)
    await db.flush()


def _outgoing(direction: str) -> bool:
    """Whether money leaves the user when such a debt begins."""
    return direction == "lent"


def _describe(debt: Debt) -> str:
    return f"{debt.person} · {debt.note}" if debt.note else debt.person


async def _payments(db: AsyncSession, debt_ids: list[str]) -> dict[str, list[DebtPayment]]:
    found: dict[str, list[DebtPayment]] = {debt_id: [] for debt_id in debt_ids}
    rows = await db.scalars(
        select(DebtPayment)
        .where(DebtPayment.debt_id.in_(debt_ids))
        .order_by(DebtPayment.paid_on, DebtPayment.created_at, DebtPayment.id)
    )
    for payment in rows:
        found[payment.debt_id].append(payment)
    return found


def _paid(payments: list[DebtPayment]) -> Decimal:
    return sum((_to_decimal(payment.amount) for payment in payments), _ZERO)


def _to_out(debt: Debt, payments: list[DebtPayment]) -> DebtOut:
    amount, paid = _to_decimal(debt.amount), _paid(payments)
    return DebtOut(
        id=debt.id,
        person=debt.person,
        direction=debt.direction,  # type: ignore[arg-type]
        amount=float(amount),
        paid=float(paid),
        remaining=float(amount - paid),
        currency=debt.currency,
        note=debt.note,
        occurred_on=debt.occurred_on,
        promised_on=debt.promised_on,
        bill_id=debt.bill_id,
        transaction_id=debt.transaction_id,
        payments=[
            PaymentOut(
                id=payment.id,
                amount=float(payment.amount),
                paid_on=payment.paid_on,
                transaction_id=payment.transaction_id,
            )
            for payment in payments
        ],
        created_at=debt.created_at,
    )


async def find_debt(db: AsyncSession, user_id: str, debt_id: str) -> Debt:
    debt = await db.scalar(select(Debt).where(Debt.id == debt_id, Debt.user_id == user_id))
    if debt is None:
        raise _error("DEBT_NOT_FOUND", "Debt not found", status.HTTP_404_NOT_FOUND)
    return debt


async def _lock_debt(db: AsyncSession, user_id: str, debt_id: str) -> Debt:
    """Writing first makes a second request wait, so that it reads what the first one stored."""
    await db.execute(
        update(Debt)
        .where(Debt.id == debt_id, Debt.user_id == user_id)
        .values(updated_at=utcnow())
        .execution_options(synchronize_session=False)
    )
    debt = await find_debt(db, user_id, debt_id)
    await db.refresh(debt)
    return debt


async def get_debt(db: AsyncSession, user_id: str, debt_id: str) -> DebtOut:
    debt = await find_debt(db, user_id, debt_id)
    return _to_out(debt, (await _payments(db, [debt.id]))[debt.id])


async def debts_out(db: AsyncSession, debts: Sequence[Debt]) -> list[DebtOut]:
    payments = await _payments(db, [debt.id for debt in debts])
    return [_to_out(debt, payments[debt.id]) for debt in debts]


def _bill_out(bill: Bill) -> BillOut:
    return BillOut(
        id=bill.id,
        title=bill.title,
        total=float(bill.total),
        own_amount=float(bill.own_amount),
        currency=bill.currency,
        occurred_on=bill.occurred_on,
        transaction_id=bill.transaction_id,
        created_at=bill.created_at,
    )


def _order(debt: DebtOut) -> tuple[Any, ...]:
    is_settled = debt.remaining <= 0
    last = max((payment.paid_on for payment in debt.payments), default=debt.occurred_on)
    return (
        is_settled,
        0 if is_settled else (debt.promised_on or date.max).toordinal(),
        -(last if is_settled else debt.occurred_on).toordinal(),
        -debt.created_at.timestamp(),
    )


async def list_debts(db: AsyncSession, user_id: str) -> DebtListResponse:
    debts = (await db.scalars(select(Debt).where(Debt.user_id == user_id))).all()
    items = sorted(await debts_out(db, debts), key=_order)
    bills = await db.scalars(
        select(Bill)
        .where(Bill.user_id == user_id)
        .order_by(Bill.occurred_on.desc(), Bill.created_at.desc())
    )
    # Added up as decimals, because many floats together lose a cent.
    sums: dict[str, dict[str, Decimal]] = {}
    counts: dict[str, int] = {}
    for debt in items:
        if debt.remaining > 0:
            of_currency = sums.setdefault(debt.currency, {"lent": _ZERO, "borrowed": _ZERO})
            of_currency[debt.direction] += _to_decimal(debt.remaining)
            counts[debt.currency] = counts.get(debt.currency, 0) + 1
    return DebtListResponse(
        today=await _today(db, user_id),
        items=items,
        bills=[_bill_out(bill) for bill in bills],
        totals=[
            DebtTotals(
                currency=currency,
                lent=float(sums[currency]["lent"]),
                borrowed=float(sums[currency]["borrowed"]),
            )
            for currency in sorted(sums, key=lambda c: (-counts[c], c))
        ],
    )


def _check_promise(occurred_on: date, promised_on: date | None) -> None:
    if promised_on is not None and promised_on < occurred_on:
        raise _error(
            "PROMISE_BEFORE_DEBT",
            "The promised day is before the day of the debt",
            status.HTTP_400_BAD_REQUEST,
        )


async def _audit(db: AsyncSession, user_id: str, action: str, target: str, target_id: str) -> None:
    await record_audit_log(
        db,
        user_id,
        actor="user",
        action_type=action,
        target_type=target,
        target_id=target_id,
        status="success",
        commit=False,
    )


async def _exists[T: (Debt, Bill)](
    db: AsyncSession, model: type[T], user_id: str, wanted: UUID | None
) -> bool:
    """Whether the request was carried out before. The id of another user is taken as well."""
    if wanted is None:
        return False
    owner = await db.scalar(select(model.user_id).where(model.id == str(wanted)))
    if owner is not None and owner != user_id:
        raise _error("ID_IN_USE", "This id is in use", status.HTTP_409_CONFLICT)
    return owner is not None


async def create_debt(
    db: AsyncSession,
    user_id: str,
    req: DebtCreate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> DebtOut:
    if await _exists(db, Debt, user_id, req.id):
        return await get_debt(db, user_id, str(req.id))
    day = await _day_or_today(db, user_id, req.occurred_on)
    _check_promise(day, req.promised_on)
    wallet, currency = await resolve_wallet_for_transaction(
        db, user_id, wallet_id=req.wallet_id, currency=None, currency_explicit=False
    )
    debt = Debt(
        user_id=user_id,
        person=req.person,
        direction=req.direction,
        amount=_to_decimal(req.amount),
        currency=currency,
        note=req.note or None,
        occurred_on=day,
        promised_on=req.promised_on,
    )
    if req.id is not None:
        debt.id = str(req.id)
    db.add(debt)
    try:
        await db.flush()
    except IntegrityError:
        # The same request came in between.
        await db.rollback()
        return await get_debt(db, user_id, str(req.id))
    if req.wallet_id is not None:
        debt.transaction_id = await _move_money(
            db,
            user_id,
            wallet_id=wallet.id,
            tx_type="expense" if _outgoing(debt.direction) else "income",
            amount=debt.amount,
            currency=currency,
            description=_describe(debt),
            day=day,
        )
    if record_audit:
        await _audit(db, user_id, "create_debt", "debt", debt.id)
    if commit:
        await db.commit()
    else:
        await db.flush()
    return _to_out(debt, [])


async def update_debt(
    db: AsyncSession, user_id: str, debt_id: str, req: DebtUpdate
) -> DebtOut:
    debt = await _lock_debt(db, user_id, debt_id)
    payments = (await _payments(db, [debt.id]))[debt.id]
    fields = req.model_dump(exclude_unset=True)
    for field in ("person", "amount", "occurred_on"):
        if fields.get(field, "") is None:
            del fields[field]
    if "amount" in fields:
        amount = _to_decimal(fields["amount"])
        fields["amount"] = amount
        if debt.bill_id is not None and amount != _to_decimal(debt.amount):
            raise _error(
                "PART_OF_BILL",
                "The parts of a bill must add up to it",
                status.HTTP_409_CONFLICT,
            )
        if amount < _paid(payments):
            raise _error(
                "DEBT_BELOW_PAID",
                "The amount is smaller than what was already paid",
                status.HTTP_400_BAD_REQUEST,
                paid=float(_paid(payments)),
            )
    if "occurred_on" in fields:
        await _day_or_today(db, user_id, fields["occurred_on"])
    if "note" in fields:
        fields["note"] = fields["note"] or None
    _check_promise(
        fields.get("occurred_on", debt.occurred_on),
        fields.get("promised_on", debt.promised_on),
    )
    moved = fields.get("occurred_on", debt.occurred_on) - debt.occurred_on
    for field, value in fields.items():
        setattr(debt, field, value)
    await db.flush()
    if debt.transaction_id is not None:
        transaction = await db.get(FinanceTransaction, debt.transaction_id)
        if transaction is not None:
            transaction.amount = debt.amount
            transaction.description = _describe(debt)
            transaction.occurred_at += timedelta(days=moved.days)
    await _close_reminders(db, debt, is_settled=_paid(payments) >= _to_decimal(debt.amount))
    await _audit(db, user_id, "update_debt", "debt", debt.id)
    await db.commit()
    return _to_out(debt, payments)


async def _close_reminders(db: AsyncSession, debt: Debt, *, is_settled: bool) -> None:
    """A debt that was paid no longer rings."""
    if is_settled:
        await db.execute(
            update(Reminder)
            .where(Reminder.debt_id == debt.id, Reminder.status == "scheduled")
            .values(status="completed", updated_at=utcnow())
        )


async def add_payment(
    db: AsyncSession,
    user_id: str,
    debt_id: str,
    req: PaymentCreate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> tuple[DebtOut, str]:
    """Record a payment. Returns the debt and the id of the payment."""
    day = await _day_or_today(db, user_id, req.paid_on)
    debt = await _lock_debt(db, user_id, debt_id)
    payments = (await _payments(db, [debt.id]))[debt.id]
    payment_id = str(req.id) if req.id else None
    if payment_id is not None and any(payment.id == payment_id for payment in payments):
        out = _to_out(debt, payments)
        if commit:
            await db.commit()
        return out, payment_id
    remaining = _to_decimal(debt.amount) - _paid(payments)
    amount = remaining if req.amount is None else _to_decimal(req.amount)
    if remaining <= 0:
        raise _error("DEBT_SETTLED", "This debt is already paid", status.HTTP_409_CONFLICT)
    if amount > remaining:
        raise _error(
            "PAYMENT_TOO_HIGH",
            "The payment is higher than what is left",
            status.HTTP_400_BAD_REQUEST,
            remaining=float(remaining),
        )
    payment = DebtPayment(debt_id=debt.id, amount=amount, paid_on=day)
    if payment_id is not None:
        payment.id = payment_id
    db.add(payment)
    try:
        await db.flush()
    except IntegrityError as exc:
        await db.rollback()
        raise _error("ID_IN_USE", "This id is in use", status.HTTP_409_CONFLICT) from exc
    if req.wallet_id is not None:
        payment.transaction_id = await _move_money(
            db,
            user_id,
            wallet_id=req.wallet_id,
            tx_type="income" if _outgoing(debt.direction) else "expense",
            amount=amount,
            currency=debt.currency,
            description=_describe(debt),
            day=day,
        )
    await _close_reminders(db, debt, is_settled=amount == remaining)
    if record_audit:
        await _audit(db, user_id, "record_debt_payment", "debt", debt.id)
    if commit:
        await db.commit()
    else:
        await db.flush()
    return _to_out(debt, [*payments, payment]), payment.id


async def delete_payment(
    db: AsyncSession,
    user_id: str,
    debt_id: str,
    payment_id: str,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> DebtOut:
    """A payment that was no payment goes with its transaction."""
    debt = await _lock_debt(db, user_id, debt_id)
    payment = await db.scalar(
        select(DebtPayment).where(DebtPayment.id == payment_id, DebtPayment.debt_id == debt.id)
    )
    if payment is None:
        raise _error("PAYMENT_NOT_FOUND", "Payment not found", status.HTTP_404_NOT_FOUND)
    transaction_id = payment.transaction_id
    await db.delete(payment)
    await db.flush()
    await _delete_transactions(db, user_id, [transaction_id])
    if record_audit:
        await _audit(db, user_id, "delete_debt_payment", "debt", debt.id)
    if commit:
        await db.commit()
    return _to_out(debt, (await _payments(db, [debt.id]))[debt.id])


def choice_needed(count: int) -> HTTPException:
    return _error(
        "DEBT_HAS_TRANSACTIONS",
        "Say whether the transactions in the wallets are deleted as well",
        status.HTTP_409_CONFLICT,
        count=count,
    )


def _check_choice(ids: list[str], delete_transactions: bool | None) -> None:
    if ids and delete_transactions is None:
        raise choice_needed(len(ids))


def reject_undo_after_payment(created: Sequence[DebtOut]) -> None:
    if any(debt.payments for debt in created):
        raise _error(
            "DEBT_HAS_PAYMENTS",
            "Something was already paid back, so this can only be deleted on its page",
            status.HTTP_409_CONFLICT,
        )


async def linked_transactions(db: AsyncSession, debts: Sequence[Debt]) -> list[str]:
    payments = await _payments(db, [debt.id for debt in debts])
    links = [debt.transaction_id for debt in debts]
    links += [payment.transaction_id for debt in debts for payment in payments[debt.id]]
    return [link for link in links if link is not None]


async def delete_debt(
    db: AsyncSession,
    user_id: str,
    debt_id: str,
    *,
    delete_transactions: bool | None = None,
    record_audit: bool = True,
    commit: bool = True,
) -> None:
    debt = await _lock_debt(db, user_id, debt_id)
    if debt.bill_id is not None:
        raise _error(
            "PART_OF_BILL", "Delete the bill with all its parts", status.HTTP_409_CONFLICT
        )
    ids = await linked_transactions(db, [debt])
    _check_choice(ids, delete_transactions)
    await db.delete(debt)
    await db.flush()
    if delete_transactions:
        await _delete_transactions(db, user_id, ids)
    if record_audit:
        await _audit(db, user_id, "delete_debt", "debt", debt_id)
    if commit:
        await db.commit()


async def _find_bill(db: AsyncSession, user_id: str, bill_id: str) -> Bill:
    bill = await db.scalar(select(Bill).where(Bill.id == bill_id, Bill.user_id == user_id))
    if bill is None:
        raise _error("BILL_NOT_FOUND", "Bill not found", status.HTTP_404_NOT_FOUND)
    return bill


async def _shares(db: AsyncSession, bill_id: str) -> Sequence[Debt]:
    rows = await db.scalars(
        select(Debt).where(Debt.bill_id == bill_id).order_by(Debt.person, Debt.id)
    )
    return rows.all()


async def get_bill(db: AsyncSession, user_id: str, bill_id: str) -> BillWithShares:
    bill = await _find_bill(db, user_id, bill_id)
    shares = await debts_out(db, await _shares(db, bill.id))
    return BillWithShares(**_bill_out(bill).model_dump(), shares=shares)


def _parts(req: BillCreate, currency: str) -> tuple[Decimal, list[Decimal]]:
    total = _to_decimal(req.total)
    if req.own_amount is None:
        own, each = split_evenly(total, len(req.shares) + 1, currency)
        if each <= 0:
            raise _error(
                "BILL_TOO_SMALL",
                "The bill is too small for so many people",
                status.HTTP_400_BAD_REQUEST,
            )
        return own, [each] * len(req.shares)
    own = _to_decimal(req.own_amount)
    others = [_to_decimal(share.amount) for share in req.shares]
    missing = total - own - sum(others, _ZERO)
    if missing:
        raise _error(
            "BILL_PARTS_DIFFER",
            "The parts do not add up to the bill",
            status.HTTP_400_BAD_REQUEST,
            missing=float(missing),
        )
    return own, others


async def create_bill(
    db: AsyncSession,
    user_id: str,
    req: BillCreate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> BillWithShares:
    if await _exists(db, Bill, user_id, req.id):
        return await get_bill(db, user_id, str(req.id))
    day = await _day_or_today(db, user_id, req.occurred_on)
    wallet, currency = await resolve_wallet_for_transaction(
        db, user_id, wallet_id=req.wallet_id, currency=None, currency_explicit=False
    )
    own, others = _parts(req, currency)
    bill = Bill(
        user_id=user_id,
        title=req.title,
        total=_to_decimal(req.total),
        own_amount=own,
        currency=currency,
        occurred_on=day,
    )
    if req.id is not None:
        bill.id = str(req.id)
    db.add(bill)
    try:
        await db.flush()
    except IntegrityError:
        await db.rollback()
        return await get_bill(db, user_id, str(req.id))
    if req.wallet_id is not None and own > 0:
        # What the user ate is spending. Only the parts of the others are lent.
        bill.transaction_id = await _move_money(
            db,
            user_id,
            wallet_id=wallet.id,
            tx_type="expense",
            amount=own,
            currency=currency,
            description=req.title,
            day=day,
            is_loan=False,
        )
    for share, amount in zip(req.shares, others, strict=True):
        debt = Debt(
            user_id=user_id,
            bill_id=bill.id,
            person=share.person,
            direction="lent",
            amount=amount,
            currency=currency,
            note=req.title,
            occurred_on=day,
        )
        if req.wallet_id is not None:
            debt.transaction_id = await _move_money(
                db,
                user_id,
                wallet_id=wallet.id,
                tx_type="expense",
                amount=amount,
                currency=currency,
                description=_describe(debt),
                day=day,
            )
        db.add(debt)
    await db.flush()
    if record_audit:
        await _audit(db, user_id, "split_bill", "bill", bill.id)
    if commit:
        await db.commit()
    return await get_bill(db, user_id, bill.id)


async def delete_bill(
    db: AsyncSession,
    user_id: str,
    bill_id: str,
    *,
    delete_transactions: bool | None = None,
    record_audit: bool = True,
    commit: bool = True,
) -> None:
    bill = await _find_bill(db, user_id, bill_id)
    ids = await linked_transactions(db, await _shares(db, bill.id))
    if bill.transaction_id is not None:
        ids.append(bill.transaction_id)
    _check_choice(ids, delete_transactions)
    await db.delete(bill)
    await db.flush()
    if delete_transactions:
        await _delete_transactions(db, user_id, ids)
    if record_audit:
        await _audit(db, user_id, "delete_bill", "bill", bill_id)
    if commit:
        await db.commit()
