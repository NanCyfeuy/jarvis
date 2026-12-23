"""add routines and routine_runs tables

Revision ID: 0005
Revises: 0004
Create Date: 2026-12-23

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0005"
down_revision: str | None = "0004"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "routines",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column(
            "user_id",
            sa.String(36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("name", sa.String(120), nullable=False),
        sa.Column("slug", sa.String(64), nullable=True),
        sa.Column("description", sa.Text(), nullable=True),
        sa.Column("trigger_type", sa.String(24), nullable=False),
        sa.Column("schedule_time", sa.String(5), nullable=True),
        sa.Column("schedule_days", sa.JSON(), nullable=True),
        sa.Column("steps_json", sa.JSON(), nullable=False),
        sa.Column("is_enabled", sa.Boolean(), nullable=False),
        sa.Column("is_preset", sa.Boolean(), nullable=False),
        sa.Column("last_run_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.UniqueConstraint("user_id", "slug", name="uq_routines_user_slug"),
    )
    op.create_index("ix_routines_user_id", "routines", ["user_id"])

    op.create_table(
        "routine_runs",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column(
            "routine_id",
            sa.String(36),
            sa.ForeignKey("routines.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column(
            "user_id",
            sa.String(36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("status", sa.String(24), nullable=False),
        sa.Column("summary_text", sa.Text(), nullable=False),
        sa.Column("step_results_json", sa.JSON(), nullable=False),
        sa.Column("proposals_created", sa.Integer(), nullable=False),
        sa.Column("triggered_by", sa.String(24), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index("ix_routine_runs_routine_id", "routine_runs", ["routine_id"])
    op.create_index("ix_routine_runs_user_id", "routine_runs", ["user_id"])
    op.create_index(
        "ix_routine_runs_routine_created",
        "routine_runs",
        ["routine_id", "created_at"],
    )


def downgrade() -> None:
    op.drop_index("ix_routine_runs_routine_created", table_name="routine_runs")
    op.drop_index("ix_routine_runs_user_id", table_name="routine_runs")
    op.drop_index("ix_routine_runs_routine_id", table_name="routine_runs")
    op.drop_table("routine_runs")

    op.drop_index("ix_routines_user_id", table_name="routines")
    op.drop_table("routines")
