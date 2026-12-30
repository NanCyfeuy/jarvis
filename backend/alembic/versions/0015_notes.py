"""add notes with photos, and reminders of a note

Revision ID: 0015
Revises: 0013
Create Date: 2026-12-30

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0015"
down_revision: str | None = "0013"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "notes",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column(
            "user_id",
            sa.String(36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("title", sa.String(255), nullable=False),
        sa.Column("body", sa.Text(), nullable=False),
        sa.Column("course", sa.String(100), nullable=True),
        sa.Column("is_pinned", sa.Boolean(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index("ix_notes_user_id", "notes", ["user_id"])
    op.create_table(
        "note_photos",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column(
            "note_id",
            sa.String(36),
            sa.ForeignKey("notes.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("mime_type", sa.String(32), nullable=False),
        sa.Column("size", sa.Integer(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        # Last, so that SQLite reads the others without the pages of the photo.
        sa.Column("content", sa.LargeBinary(), nullable=False),
    )
    op.create_index("ix_note_photos_note_id", "note_photos", ["note_id"])
    with op.batch_alter_table("reminders") as batch_op:
        batch_op.add_column(sa.Column("note_id", sa.String(36), nullable=True))
        batch_op.create_foreign_key(
            "fk_reminders_note_id", "notes", ["note_id"], ["id"], ondelete="CASCADE"
        )
        batch_op.create_index("ix_reminders_note_id", ["note_id"])


def downgrade() -> None:
    with op.batch_alter_table("reminders") as batch_op:
        batch_op.drop_index("ix_reminders_note_id")
        batch_op.drop_constraint("fk_reminders_note_id", type_="foreignkey")
        batch_op.drop_column("note_id")
    op.drop_index("ix_note_photos_note_id", table_name="note_photos")
    op.drop_table("note_photos")
    op.drop_index("ix_notes_user_id", table_name="notes")
    op.drop_table("notes")
