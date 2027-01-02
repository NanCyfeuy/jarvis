"""add the rest of an exercise

Revision ID: 0030
Revises: 0029
Create Date: 2027-01-02

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0030"
down_revision: str | None = "0029"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column("exercises", sa.Column("rest_seconds", sa.Integer(), nullable=True))


def downgrade() -> None:
    op.drop_column("exercises", "rest_seconds")
