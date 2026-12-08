"""add daily_briefings table

Revision ID: 0002
Revises: 0001
Create Date: 2026-12-08

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0002"
down_revision: str | None = "0001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "daily_briefings",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column(
            "user_id",
            sa.String(36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("briefing_date", sa.String(10), nullable=False),
        sa.Column("summary_text", sa.Text(), nullable=False),
        sa.Column("highlights_json", sa.JSON(), nullable=False),
        sa.Column("insights_json", sa.JSON(), nullable=False),
        sa.Column("generated_by", sa.String(32), nullable=False, server_default="deterministic"),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.UniqueConstraint("user_id", "briefing_date", name="uq_daily_briefings_user_date"),
    )
    op.create_index("ix_daily_briefings_user_id", "daily_briefings", ["user_id"])


def downgrade() -> None:
    op.drop_index("ix_daily_briefings_user_id", table_name="daily_briefings")
    op.drop_table("daily_briefings")
