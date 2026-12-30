"""add debts, shared bills and payments, and mark transactions that are no spending

Revision ID: 0017
Revises: 0015
Create Date: 2026-12-30

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0017"
down_revision: str | None = "0015"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def _id() -> sa.Column:
    return sa.Column("id", sa.String(36), primary_key=True)


def _link(name: str, target: str, ondelete: str, *, nullable: bool) -> sa.Column:
    return sa.Column(
        name, sa.String(36), sa.ForeignKey(target, ondelete=ondelete), nullable=nullable
    )


def _times() -> list[sa.Column]:
    return [
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
    ]


def upgrade() -> None:
    op.create_table(
        "bills",
        _id(),
        _link("user_id", "users.id", "CASCADE", nullable=False),
        sa.Column("title", sa.String(120), nullable=False),
        sa.Column("total", sa.Numeric(14, 2), nullable=False),
        sa.Column("own_amount", sa.Numeric(14, 2), nullable=False),
        sa.Column("currency", sa.String(8), nullable=False),
        sa.Column("occurred_on", sa.Date(), nullable=False),
        _link("transaction_id", "finance_transactions.id", "SET NULL", nullable=True),
        *_times(),
    )
    op.create_index("ix_bills_user_id", "bills", ["user_id"])
    op.create_table(
        "debts",
        _id(),
        _link("user_id", "users.id", "CASCADE", nullable=False),
        _link("bill_id", "bills.id", "CASCADE", nullable=True),
        sa.Column("person", sa.String(100), nullable=False),
        sa.Column("direction", sa.String(16), nullable=False),
        sa.Column("amount", sa.Numeric(14, 2), nullable=False),
        sa.Column("currency", sa.String(8), nullable=False),
        sa.Column("note", sa.String(500), nullable=True),
        sa.Column("occurred_on", sa.Date(), nullable=False),
        sa.Column("promised_on", sa.Date(), nullable=True),
        _link("transaction_id", "finance_transactions.id", "SET NULL", nullable=True),
        *_times(),
    )
    op.create_index("ix_debts_user_id", "debts", ["user_id"])
    op.create_index("ix_debts_bill_id", "debts", ["bill_id"])
    op.create_table(
        "debt_payments",
        _id(),
        _link("debt_id", "debts.id", "CASCADE", nullable=False),
        sa.Column("amount", sa.Numeric(14, 2), nullable=False),
        sa.Column("paid_on", sa.Date(), nullable=False),
        _link("transaction_id", "finance_transactions.id", "SET NULL", nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index("ix_debt_payments_debt_id", "debt_payments", ["debt_id"])
    with op.batch_alter_table("finance_transactions") as batch_op:
        batch_op.add_column(
            sa.Column("is_loan", sa.Boolean(), nullable=False, server_default=sa.false())
        )
    with op.batch_alter_table("reminders") as batch_op:
        batch_op.add_column(sa.Column("debt_id", sa.String(36), nullable=True))
        batch_op.create_foreign_key(
            "fk_reminders_debt_id", "debts", ["debt_id"], ["id"], ondelete="CASCADE"
        )
        batch_op.create_index("ix_reminders_debt_id", ["debt_id"])


def downgrade() -> None:
    with op.batch_alter_table("reminders") as batch_op:
        batch_op.drop_index("ix_reminders_debt_id")
        batch_op.drop_constraint("fk_reminders_debt_id", type_="foreignkey")
        batch_op.drop_column("debt_id")
    with op.batch_alter_table("finance_transactions") as batch_op:
        batch_op.drop_column("is_loan")
    op.drop_index("ix_debt_payments_debt_id", table_name="debt_payments")
    op.drop_table("debt_payments")
    op.drop_index("ix_debts_bill_id", table_name="debts")
    op.drop_index("ix_debts_user_id", table_name="debts")
    op.drop_table("debts")
    op.drop_index("ix_bills_user_id", table_name="bills")
    op.drop_table("bills")
