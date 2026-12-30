from datetime import date, datetime
from decimal import Decimal

from sqlalchemy import Date, ForeignKey, Numeric, String
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base
from app.models.base import TimestampMixin, UtcDateTime, generate_uuid, utcnow


def _transaction_link() -> Mapped[str | None]:
    # Null when no money moved in a wallet, or when that transaction was deleted.
    return mapped_column(
        String(36), ForeignKey("finance_transactions.id", ondelete="SET NULL"), nullable=True
    )


class Bill(Base, TimestampMixin):
    """A bill that the user paid for several people. The part of each other person is a debt."""

    __tablename__ = "bills"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    title: Mapped[str] = mapped_column(String(120), nullable=False)
    total: Mapped[Decimal] = mapped_column(Numeric(14, 2), nullable=False)
    own_amount: Mapped[Decimal] = mapped_column(Numeric(14, 2), nullable=False)
    currency: Mapped[str] = mapped_column(String(8), nullable=False)
    occurred_on: Mapped[date] = mapped_column(Date, nullable=False)
    # The own part, which is ordinary spending.
    transaction_id: Mapped[str | None] = _transaction_link()


class Debt(Base, TimestampMixin):
    __tablename__ = "debts"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    bill_id: Mapped[str | None] = mapped_column(
        String(36), ForeignKey("bills.id", ondelete="CASCADE"), nullable=True, index=True
    )
    person: Mapped[str] = mapped_column(String(100), nullable=False)
    # "lent": the person owes the user. "borrowed": the user owes the person.
    direction: Mapped[str] = mapped_column(String(16), nullable=False)
    amount: Mapped[Decimal] = mapped_column(Numeric(14, 2), nullable=False)
    currency: Mapped[str] = mapped_column(String(8), nullable=False)
    note: Mapped[str | None] = mapped_column(String(500), nullable=True)
    occurred_on: Mapped[date] = mapped_column(Date, nullable=False)
    promised_on: Mapped[date | None] = mapped_column(Date, nullable=True)
    transaction_id: Mapped[str | None] = _transaction_link()


class DebtPayment(Base):
    __tablename__ = "debt_payments"

    # The app chooses the id, so that a payment that is sent twice counts once.
    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    debt_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("debts.id", ondelete="CASCADE"), nullable=False, index=True
    )
    amount: Mapped[Decimal] = mapped_column(Numeric(14, 2), nullable=False)
    paid_on: Mapped[date] = mapped_column(Date, nullable=False)
    transaction_id: Mapped[str | None] = _transaction_link()
    created_at: Mapped[datetime] = mapped_column(UtcDateTime, default=utcnow, nullable=False)
