"""let the user name the assistant, and keep how the app looks

Revision ID: 0016
Revises: 0015
Create Date: 2026-12-30

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0016"
down_revision: str | None = "0015"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    with op.batch_alter_table("user_preferences") as batch_op:
        batch_op.add_column(sa.Column("assistant_name", sa.String(24), nullable=True))
        batch_op.add_column(sa.Column("user_address", sa.String(24), nullable=True))
        batch_op.add_column(sa.Column("speaking_style", sa.String(20), nullable=True))
        batch_op.add_column(sa.Column("look_json", sa.JSON(), nullable=True))


def downgrade() -> None:
    with op.batch_alter_table("user_preferences") as batch_op:
        batch_op.drop_column("look_json")
        batch_op.drop_column("speaking_style")
        batch_op.drop_column("user_address")
        batch_op.drop_column("assistant_name")
