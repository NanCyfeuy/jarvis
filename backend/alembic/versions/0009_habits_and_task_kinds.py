"""add habits, habit_checks and the kind, given date and completion time of a task

Revision ID: 0009
Revises: 0008
Create Date: 2026-12-26

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0009"
down_revision: str | None = "0008"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "habits",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column(
            "user_id",
            sa.String(36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("name", sa.String(100), nullable=False),
        sa.Column("icon", sa.String(32), nullable=False),
        sa.Column("weekdays", sa.JSON(), nullable=False),
        sa.Column("remind_time", sa.String(5), nullable=True),
        sa.Column("share_with_ai", sa.Boolean(), nullable=False),
        sa.Column("start_date", sa.Date(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index("ix_habits_user_id", "habits", ["user_id"])

    op.create_table(
        "habit_checks",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column(
            "habit_id",
            sa.String(36),
            sa.ForeignKey("habits.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("day", sa.Date(), nullable=False),
        sa.UniqueConstraint("habit_id", "day", name="uq_habit_checks_habit_day"),
    )

    with op.batch_alter_table("tasks") as batch_op:
        batch_op.add_column(
            sa.Column("kind", sa.String(16), nullable=False, server_default="task")
        )
        batch_op.add_column(sa.Column("given_on", sa.Date(), nullable=True))
        batch_op.add_column(sa.Column("completed_at", sa.DateTime(timezone=True), nullable=True))
    # The last change of a finished task is the best known time of its completion.
    op.execute("UPDATE tasks SET completed_at = updated_at WHERE status = 'done'")


def downgrade() -> None:
    with op.batch_alter_table("tasks") as batch_op:
        batch_op.drop_column("completed_at")
        batch_op.drop_column("given_on")
        batch_op.drop_column("kind")
    op.drop_table("habit_checks")
    op.drop_index("ix_habits_user_id", table_name="habits")
    op.drop_table("habits")
