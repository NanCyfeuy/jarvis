"""add semesters, which give their classes a first and a last day

Revision ID: 0012
Revises: 0011
Create Date: 2026-12-26

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0012"
down_revision: str | None = "0011"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "semesters",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column(
            "user_id",
            sa.String(36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("name", sa.String(60), nullable=False),
        sa.Column("start_day", sa.Date(), nullable=False),
        sa.Column("end_day", sa.Date(), nullable=False),
        sa.Column("remind_minutes", sa.Integer(), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index("ix_semesters_user_id", "semesters", ["user_id"])
    with op.batch_alter_table("classes") as batch_op:
        batch_op.add_column(sa.Column("semester_id", sa.String(36), nullable=True))
        batch_op.add_column(
            sa.Column("follows_semester", sa.Boolean(), nullable=False, server_default=sa.false())
        )
        batch_op.create_foreign_key(
            "fk_classes_semester_id", "semesters", ["semester_id"], ["id"], ondelete="CASCADE"
        )
        batch_op.create_index("ix_classes_semester_id", ["semester_id"])


def downgrade() -> None:
    with op.batch_alter_table("classes") as batch_op:
        batch_op.drop_index("ix_classes_semester_id")
        batch_op.drop_constraint("fk_classes_semester_id", type_="foreignkey")
        batch_op.drop_column("follows_semester")
        batch_op.drop_column("semester_id")
    op.drop_index("ix_semesters_user_id", table_name="semesters")
    op.drop_table("semesters")
