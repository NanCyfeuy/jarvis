"""load of exercises, results per set and the duration of a training

Revision ID: 0032
Revises: 0031
Create Date: 2027-01-02

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

revision: str = "0032"
down_revision: str | None = "0031"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        "exercises", sa.Column("load", sa.String(16), nullable=False, server_default="body")
    )
    op.add_column("workout_entries", sa.Column("set_results", sa.JSON(), nullable=True))
    op.add_column("workout_sessions", sa.Column("duration_seconds", sa.Integer(), nullable=True))


def downgrade() -> None:
    op.drop_column("workout_sessions", "duration_seconds")
    op.drop_column("workout_entries", "set_results")
    op.drop_column("exercises", "load")
