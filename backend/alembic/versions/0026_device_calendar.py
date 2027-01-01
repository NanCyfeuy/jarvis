"""copies of events in the calendar of a phone

Revision ID: 0026
Revises: 0025
Create Date: 2027-01-02

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0026"
down_revision: str | None = "0025"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column("events", sa.Column("device_copy", sa.Text(), nullable=True))
    op.add_column("deleted_events", sa.Column("device_copy", sa.Text(), nullable=True))


def downgrade() -> None:
    with op.batch_alter_table("deleted_events") as batch:
        batch.drop_column("device_copy")
    with op.batch_alter_table("events") as batch:
        batch.drop_column("device_copy")
