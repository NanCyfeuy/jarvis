"""let a recurring transaction be a subscription, with a reminder and a mark of use

Revision ID: 0020
Revises: 0019
Create Date: 2026-12-30

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0020"
down_revision: str | None = "0019"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    with op.batch_alter_table("finance_recurring_transactions") as batch_op:
        batch_op.add_column(
            sa.Column("is_subscription", sa.Boolean(), nullable=False, server_default=sa.false())
        )
        batch_op.add_column(sa.Column("remind_days", sa.Integer(), nullable=True))
        batch_op.add_column(sa.Column("last_used_on", sa.Date(), nullable=True))
    with op.batch_alter_table("reminders") as batch_op:
        batch_op.add_column(sa.Column("recurring_id", sa.String(36), nullable=True))
        batch_op.create_foreign_key(
            "fk_reminders_recurring_id",
            "finance_recurring_transactions",
            ["recurring_id"],
            ["id"],
            ondelete="CASCADE",
        )
        batch_op.create_index("ix_reminders_recurring_id", ["recurring_id"])


def downgrade() -> None:
    with op.batch_alter_table("reminders") as batch_op:
        batch_op.drop_index("ix_reminders_recurring_id")
        batch_op.drop_constraint("fk_reminders_recurring_id", type_="foreignkey")
        batch_op.drop_column("recurring_id")
    with op.batch_alter_table("finance_recurring_transactions") as batch_op:
        batch_op.drop_column("last_used_on")
        batch_op.drop_column("remind_days")
        batch_op.drop_column("is_subscription")
