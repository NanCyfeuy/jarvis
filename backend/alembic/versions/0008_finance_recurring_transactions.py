"""add finance_recurring_transactions and transaction recurring columns

Revision ID: 0008
Revises: 0007
Create Date: 2026-12-24

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0008"
down_revision: str | None = "0007"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "finance_recurring_transactions",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column(
            "user_id",
            sa.String(36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column(
            "wallet_id",
            sa.String(36),
            sa.ForeignKey("finance_wallets.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("tx_type", sa.String(16), nullable=False),
        sa.Column("amount", sa.Numeric(14, 2), nullable=False),
        sa.Column("currency", sa.String(8), nullable=False),
        sa.Column("category", sa.String(64), nullable=False),
        sa.Column("description", sa.String(500), nullable=False),
        sa.Column("notes", sa.Text(), nullable=True),
        sa.Column("frequency", sa.String(16), nullable=False),
        sa.Column("interval", sa.Integer(), nullable=False),
        sa.Column("start_date", sa.Date(), nullable=False),
        sa.Column("end_date", sa.Date(), nullable=True),
        sa.Column("next_due_date", sa.Date(), nullable=True),
        sa.Column("last_run_date", sa.Date(), nullable=True),
        sa.Column("is_active", sa.Boolean(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index(
        "ix_finance_recurring_transactions_user_id",
        "finance_recurring_transactions",
        ["user_id"],
    )
    op.create_index(
        "ix_finance_recurring_transactions_wallet_id",
        "finance_recurring_transactions",
        ["wallet_id"],
    )
    op.create_index(
        "ix_finance_recurring_transactions_active_due",
        "finance_recurring_transactions",
        ["is_active", "next_due_date"],
    )
    op.create_index(
        "ix_finance_recurring_transactions_user_active_due",
        "finance_recurring_transactions",
        ["user_id", "is_active", "next_due_date"],
    )

    with op.batch_alter_table("finance_transactions") as batch_op:
        batch_op.add_column(sa.Column("recurring_id", sa.String(36), nullable=True))
        batch_op.add_column(
            sa.Column("recurring_occurrence_date", sa.Date(), nullable=True)
        )
        batch_op.create_foreign_key(
            "fk_finance_transactions_recurring_id",
            "finance_recurring_transactions",
            ["recurring_id"],
            ["id"],
            ondelete="SET NULL",
        )
        batch_op.create_index(
            "ix_finance_transactions_recurring_id",
            ["recurring_id"],
        )
        batch_op.create_unique_constraint(
            "uq_finance_transactions_recurring_occurrence",
            ["recurring_id", "recurring_occurrence_date"],
        )


def downgrade() -> None:
    with op.batch_alter_table("finance_transactions") as batch_op:
        batch_op.drop_constraint(
            "uq_finance_transactions_recurring_occurrence", type_="unique"
        )
        batch_op.drop_index("ix_finance_transactions_recurring_id")
        batch_op.drop_constraint(
            "fk_finance_transactions_recurring_id", type_="foreignkey"
        )
        batch_op.drop_column("recurring_occurrence_date")
        batch_op.drop_column("recurring_id")

    op.drop_index(
        "ix_finance_recurring_transactions_user_active_due",
        table_name="finance_recurring_transactions",
    )
    op.drop_index(
        "ix_finance_recurring_transactions_active_due",
        table_name="finance_recurring_transactions",
    )
    op.drop_index(
        "ix_finance_recurring_transactions_wallet_id",
        table_name="finance_recurring_transactions",
    )
    op.drop_index(
        "ix_finance_recurring_transactions_user_id",
        table_name="finance_recurring_transactions",
    )
    op.drop_table("finance_recurring_transactions")
