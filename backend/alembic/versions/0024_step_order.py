"""place of a step among the steps of its main task

Revision ID: 0024
Revises: 0023
Create Date: 2027-01-01

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0024"
down_revision: str | None = "0023"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column("tasks", sa.Column("step_order", sa.Integer(), nullable=True))


def downgrade() -> None:
    op.drop_column("tasks", "step_order")
