"""let a budget belong to a wallet, and give wallets a target

Revision ID: 0013
Revises: 0012
Create Date: 2026-12-30

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0013"
down_revision: str | None = "0012"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    with op.batch_alter_table("finance_wallets") as batch_op:
        batch_op.add_column(sa.Column("target_amount", sa.Numeric(14, 2), nullable=True))
        batch_op.add_column(sa.Column("target_date", sa.Date(), nullable=True))
    with op.batch_alter_table("finance_budgets") as batch_op:
        batch_op.add_column(sa.Column("wallet_id", sa.String(36), nullable=True))
        batch_op.create_foreign_key(
            "fk_finance_budgets_wallet_id",
            "finance_wallets",
            ["wallet_id"],
            ["id"],
            ondelete="CASCADE",
        )
        batch_op.drop_constraint("uq_finance_budgets_user_category", type_="unique")
    op.create_index("ix_finance_budgets_wallet_id", "finance_budgets", ["wallet_id"])
    op.create_index(
        "uq_finance_budgets_category",
        "finance_budgets",
        ["user_id", "category"],
        unique=True,
        sqlite_where=sa.text("wallet_id IS NULL"),
        postgresql_where=sa.text("wallet_id IS NULL"),
    )
    op.create_index(
        "uq_finance_budgets_wallet_category",
        "finance_budgets",
        ["user_id", "wallet_id", "category"],
        unique=True,
        sqlite_where=sa.text("wallet_id IS NOT NULL"),
        postgresql_where=sa.text("wallet_id IS NOT NULL"),
    )


def downgrade() -> None:
    op.drop_index("uq_finance_budgets_wallet_category", table_name="finance_budgets")
    op.drop_index("uq_finance_budgets_category", table_name="finance_budgets")
    op.drop_index("ix_finance_budgets_wallet_id", table_name="finance_budgets")
    # Without a wallet these would become budgets for all spending.
    op.execute("DELETE FROM finance_budgets WHERE wallet_id IS NOT NULL")
    with op.batch_alter_table("finance_budgets") as batch_op:
        batch_op.drop_constraint("fk_finance_budgets_wallet_id", type_="foreignkey")
        batch_op.drop_column("wallet_id")
        batch_op.create_unique_constraint(
            "uq_finance_budgets_user_category", ["user_id", "category"]
        )
    with op.batch_alter_table("finance_wallets") as batch_op:
        batch_op.drop_column("target_date")
        batch_op.drop_column("target_amount")
