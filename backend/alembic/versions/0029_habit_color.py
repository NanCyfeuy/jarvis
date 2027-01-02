"""add the colour of a habit

Revision ID: 0029
Revises: 0028
Create Date: 2027-01-02

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0029"
down_revision: str | None = "0028"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column("habits", sa.Column("color", sa.String(16), nullable=True))


def downgrade() -> None:
    op.drop_column("habits", "color")
