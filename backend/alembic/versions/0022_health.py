"""nights, glasses of water and weights, with the goals of the user

Revision ID: 0022
Revises: 0021
Create Date: 2026-12-30

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0022"
down_revision: str | None = "0021"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def _create_days(name: str, *columns: sa.Column) -> None:
    """A table with one row for a day of a user."""
    op.create_table(
        name,
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column(
            "user_id",
            sa.String(36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("day", sa.Date(), nullable=False),
        *columns,
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.UniqueConstraint("user_id", "day", name=f"uq_{name}_user_day"),
    )


def upgrade() -> None:
    _create_days(
        "sleep_entries",
        sa.Column("start_time", sa.String(5), nullable=False),
        sa.Column("end_time", sa.String(5), nullable=False),
        sa.Column("minutes", sa.Integer(), nullable=False),
    )
    _create_days("water_days", sa.Column("glasses", sa.Integer(), nullable=False))
    _create_days("weight_entries", sa.Column("kg", sa.Numeric(5, 2), nullable=False))
    op.create_table(
        "health_settings",
        sa.Column(
            "user_id",
            sa.String(36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.Column("water_goal", sa.Integer(), nullable=False),
        sa.Column("weight_target", sa.Numeric(5, 2), nullable=True),
    )


def downgrade() -> None:
    for name in ("health_settings", "weight_entries", "water_days", "sleep_entries"):
        op.drop_table(name)
