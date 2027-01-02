"""add the warm-up and cool-down of workouts

Revision ID: 0031
Revises: 0030
Create Date: 2027-01-02

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0031"
down_revision: str | None = "0030"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    for name in ("warm_up", "cool_down"):
        op.add_column("workouts", sa.Column(name, sa.JSON(), nullable=True))
        op.add_column(
            "workout_sessions",
            sa.Column(f"{name}_done", sa.Boolean(), nullable=False, server_default=sa.false()),
        )


def downgrade() -> None:
    for name in ("warm_up", "cool_down"):
        op.drop_column("workout_sessions", f"{name}_done")
        op.drop_column("workouts", name)
