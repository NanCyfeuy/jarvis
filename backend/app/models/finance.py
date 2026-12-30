from datetime import date, datetime
from decimal import Decimal

from sqlalchemy import (
    Boolean,
    Date,
    ForeignKey,
    Index,
    Integer,
    Numeric,
    String,
    Text,
    UniqueConstraint,
    false,
    text,
)
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base
from app.models.base import TimestampMixin, UtcDateTime, generate_uuid, utcnow


class FinanceWallet(Base, TimestampMixin):
    __tablename__ = "finance_wallets"
    __table_args__ = (
        UniqueConstraint(
            "user_id",
            "normalized_name",
            name="uq_finance_wallets_user_normalized_name",
        ),
        Index("ix_finance_wallets_user_order", "user_id", "sort_order", "created_at"),
        Index(
            "uq_finance_wallets_user_default",
            "user_id",
            unique=True,
            sqlite_where=text("is_default = 1"),
            postgresql_where=text("is_default IS TRUE"),
        ),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    name: Mapped[str] = mapped_column(String(60), nullable=False)
    normalized_name: Mapped[str] = mapped_column(String(180), nullable=False)
    wallet_type: Mapped[str] = mapped_column(String(24), nullable=False, default="cash")
    icon: Mapped[str] = mapped_column(String(32), nullable=False, default="wallet")
    color: Mapped[str] = mapped_column(String(7), nullable=False, default="#2563EB")
    currency: Mapped[str] = mapped_column(String(8), nullable=False, default="IDR")
    initial_balance: Mapped[Decimal] = mapped_column(
        Numeric(14, 2),
        nullable=False,
        default=Decimal("0.00"),
    )
    target_amount: Mapped[Decimal | None] = mapped_column(Numeric(14, 2), nullable=True)
    target_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    sort_order: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    is_default: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    is_archived: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)


class FinanceTransfer(Base, TimestampMixin):
    __tablename__ = "finance_transfers"
    __table_args__ = (
        Index("ix_finance_transfers_user_occurred", "user_id", "occurred_at"),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    from_wallet_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("finance_wallets.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    to_wallet_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("finance_wallets.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    amount: Mapped[Decimal] = mapped_column(Numeric(14, 2), nullable=False)
    currency: Mapped[str] = mapped_column(String(8), nullable=False, default="IDR")
    occurred_at: Mapped[datetime] = mapped_column(UtcDateTime, nullable=False, default=utcnow)
    notes: Mapped[str | None] = mapped_column(Text, nullable=True)


class FinanceRecurringTransaction(Base, TimestampMixin):
    __tablename__ = "finance_recurring_transactions"
    __table_args__ = (
        Index(
            "ix_finance_recurring_transactions_active_due",
            "is_active",
            "next_due_date",
        ),
        Index(
            "ix_finance_recurring_transactions_user_active_due",
            "user_id",
            "is_active",
            "next_due_date",
        ),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    wallet_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("finance_wallets.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    tx_type: Mapped[str] = mapped_column(String(16), nullable=False)
    amount: Mapped[Decimal] = mapped_column(Numeric(14, 2), nullable=False)
    currency: Mapped[str] = mapped_column(String(8), nullable=False, default="IDR")
    category: Mapped[str] = mapped_column(String(64), nullable=False)
    description: Mapped[str] = mapped_column(String(500), nullable=False)
    notes: Mapped[str | None] = mapped_column(Text, nullable=True)
    frequency: Mapped[str] = mapped_column(String(16), nullable=False)
    interval: Mapped[int] = mapped_column(Integer, nullable=False, default=1)
    start_date: Mapped[date] = mapped_column(Date, nullable=False)
    end_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    next_due_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    last_run_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    is_active: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True)
    # The user says when one is paid; it is not recorded by itself.
    is_subscription: Mapped[bool] = mapped_column(
        Boolean, nullable=False, default=False, server_default=false()
    )
    # Days before the next date on which a reminder rings. Null for none.
    remind_days: Mapped[int | None] = mapped_column(Integer, nullable=True)
    last_used_on: Mapped[date | None] = mapped_column(Date, nullable=True)


class FinanceTransaction(Base, TimestampMixin):
    __tablename__ = "finance_transactions"
    __table_args__ = (
        Index("ix_finance_transactions_user_occurred", "user_id", "occurred_at"),
        Index("ix_finance_transactions_user_category", "user_id", "category"),
        UniqueConstraint(
            "recurring_id",
            "recurring_occurrence_date",
            name="uq_finance_transactions_recurring_occurrence",
        ),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    wallet_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("finance_wallets.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    recurring_id: Mapped[str | None] = mapped_column(
        String(36),
        ForeignKey(
            "finance_recurring_transactions.id",
            name="fk_finance_transactions_recurring_id",
            ondelete="SET NULL",
        ),
        nullable=True,
        index=True,
    )
    recurring_occurrence_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    tx_type: Mapped[str] = mapped_column(String(16), nullable=False)
    amount: Mapped[Decimal] = mapped_column(Numeric(14, 2), nullable=False)
    currency: Mapped[str] = mapped_column(String(8), nullable=False, default="IDR")
    category: Mapped[str] = mapped_column(String(64), nullable=False)
    description: Mapped[str] = mapped_column(String(500), nullable=False)
    occurred_at: Mapped[datetime] = mapped_column(UtcDateTime, nullable=False, default=utcnow)
    notes: Mapped[str | None] = mapped_column(Text, nullable=True)
    # Money lent, borrowed or paid back. It moves the balance but is no income and no spending.
    is_loan: Mapped[bool] = mapped_column(
        Boolean, nullable=False, default=False, server_default=false()
    )


class FinanceCategory(Base, TimestampMixin):
    __tablename__ = "finance_categories"
    __table_args__ = (
        UniqueConstraint("user_id", "key", name="uq_finance_categories_user_key"),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    key: Mapped[str] = mapped_column(String(64), nullable=False)
    name: Mapped[str] = mapped_column(String(64), nullable=False)
    kind: Mapped[str] = mapped_column(String(16), nullable=False, default="expense")
    icon: Mapped[str] = mapped_column(String(32), nullable=False, default="category")
    color: Mapped[str] = mapped_column(String(7), nullable=False, default="#64748B")


class FinanceBudget(Base, TimestampMixin):
    __tablename__ = "finance_budgets"
    __table_args__ = (
        Index(
            "uq_finance_budgets_category",
            "user_id",
            "category",
            unique=True,
            sqlite_where=text("wallet_id IS NULL"),
            postgresql_where=text("wallet_id IS NULL"),
        ),
        Index(
            "uq_finance_budgets_wallet_category",
            "user_id",
            "wallet_id",
            "category",
            unique=True,
            sqlite_where=text("wallet_id IS NOT NULL"),
            postgresql_where=text("wallet_id IS NOT NULL"),
        ),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    wallet_id: Mapped[str | None] = mapped_column(
        String(36),
        ForeignKey(
            "finance_wallets.id", name="fk_finance_budgets_wallet_id", ondelete="CASCADE"
        ),
        nullable=True,
        index=True,
    )
    category: Mapped[str] = mapped_column(String(64), nullable=False)
    monthly_limit: Mapped[Decimal] = mapped_column(Numeric(14, 2), nullable=False)
    currency: Mapped[str] = mapped_column(String(8), nullable=False, default="IDR")


class FinanceGoal(Base, TimestampMixin):
    __tablename__ = "finance_goals"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    name: Mapped[str] = mapped_column(String(120), nullable=False)
    target_amount: Mapped[Decimal] = mapped_column(Numeric(14, 2), nullable=False)
    current_amount: Mapped[Decimal] = mapped_column(
        Numeric(14, 2),
        nullable=False,
        default=Decimal("0.00"),
    )
    currency: Mapped[str] = mapped_column(String(8), nullable=False, default="IDR")
    target_date: Mapped[datetime | None] = mapped_column(UtcDateTime, nullable=True)
    status: Mapped[str] = mapped_column(String(24), nullable=False, default="active")
