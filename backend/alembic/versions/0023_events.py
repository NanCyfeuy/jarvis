"""activities of the user, which can be copied to Google Calendar, with their reminders

Revision ID: 0023
Revises: 0022
Create Date: 2026-12-31

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0023"
down_revision: str | None = "0022"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def _user_id() -> sa.Column:
    return sa.Column(
        "user_id", sa.String(36), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False
    )


def _timestamps() -> tuple[sa.Column, sa.Column]:
    return (
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
    )


def upgrade() -> None:
    op.create_table(
        "events",
        sa.Column("id", sa.String(36), primary_key=True),
        _user_id(),
        sa.Column("title", sa.String(300), nullable=False),
        sa.Column("day", sa.Date(), nullable=False),
        sa.Column("end_day", sa.Date(), nullable=False),
        sa.Column("start_time", sa.String(5), nullable=True),
        sa.Column("end_time", sa.String(5), nullable=True),
        sa.Column("place", sa.String(1000), nullable=True),
        sa.Column("note", sa.Text(), nullable=True),
        sa.Column("remind_minutes", sa.Integer(), nullable=True),
        sa.Column("repeat", sa.String(10), nullable=True),
        sa.Column("repeat_every", sa.Integer(), nullable=False),
        sa.Column("repeat_until", sa.Date(), nullable=True),
        sa.Column("needs_push", sa.Boolean(), nullable=False, server_default=sa.true()),
        sa.Column("google_updated", sa.String(40), nullable=True),
        sa.Column("sync_error", sa.Text(), nullable=True),
        *_timestamps(),
    )
    op.create_index("ix_events_user_id", "events", ["user_id"])
    op.create_index("ix_events_day", "events", ["day"])
    op.create_table(
        "deleted_events",
        sa.Column("id", sa.String(36), primary_key=True),
        _user_id(),
        *_timestamps(),
    )
    op.create_index("ix_deleted_events_user_id", "deleted_events", ["user_id"])
    with op.batch_alter_table("reminders") as batch_op:
        batch_op.add_column(sa.Column("event_id", sa.String(36), nullable=True))
        batch_op.add_column(sa.Column("lead_minutes", sa.Integer(), nullable=True))
        batch_op.add_column(sa.Column("repeat_until", sa.Date(), nullable=True))
        batch_op.create_foreign_key(
            "fk_reminders_event_id", "events", ["event_id"], ["id"], ondelete="CASCADE"
        )
        batch_op.create_index("ix_reminders_event_id", ["event_id"])


def downgrade() -> None:
    # Without its event nothing would keep or explain such a reminder.
    op.execute("DELETE FROM reminders WHERE event_id IS NOT NULL")
    with op.batch_alter_table("reminders") as batch_op:
        batch_op.drop_index("ix_reminders_event_id")
        batch_op.drop_constraint("fk_reminders_event_id", type_="foreignkey")
        batch_op.drop_column("repeat_until")
        batch_op.drop_column("lead_minutes")
        batch_op.drop_column("event_id")
    op.drop_table("deleted_events")
    op.drop_table("events")
