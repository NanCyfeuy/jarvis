"""add the colour of a note and the archive

Revision ID: 0028
Revises: 0027
Create Date: 2027-01-02

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0028"
down_revision: str | None = "0027"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column("notes", sa.Column("color", sa.String(16), nullable=True))
    # Every note that is there stays out of the archive.
    op.add_column(
        "notes",
        sa.Column("is_archived", sa.Boolean(), nullable=False, server_default=sa.false()),
    )


def downgrade() -> None:
    op.drop_column("notes", "is_archived")
    op.drop_column("notes", "color")
