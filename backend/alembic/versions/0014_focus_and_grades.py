"""add focus sessions and grades

Revision ID: 0014
Revises: 0013
Create Date: 2026-12-30

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0014"
down_revision: str | None = "0013"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def _user_id(*, primary_key: bool = False) -> sa.Column[str]:
    return sa.Column(
        "user_id",
        sa.String(36),
        sa.ForeignKey("users.id", ondelete="CASCADE"),
        primary_key=primary_key,
        nullable=False,
    )


def _timestamps() -> list[sa.Column]:
    return [
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
    ]


def upgrade() -> None:
    op.create_table(
        "focus_settings",
        _user_id(primary_key=True),
        sa.Column("focus_minutes", sa.Integer(), nullable=False),
        sa.Column("break_minutes", sa.Integer(), nullable=False),
        sa.Column("long_break_minutes", sa.Integer(), nullable=False),
        *_timestamps(),
    )
    op.create_table(
        "focus_sessions",
        sa.Column("id", sa.String(36), primary_key=True),
        _user_id(),
        sa.Column("kind", sa.String(16), nullable=False),
        sa.Column(
            "task_id", sa.String(36), sa.ForeignKey("tasks.id", ondelete="SET NULL"), nullable=True
        ),
        sa.Column("title", sa.String(255), nullable=True),
        sa.Column("course", sa.String(100), nullable=True),
        sa.Column("round", sa.Integer(), nullable=False),
        sa.Column("planned_minutes", sa.Integer(), nullable=False),
        sa.Column("minutes", sa.Integer(), nullable=False),
        sa.Column("started_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("ends_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("paused_at", sa.DateTime(timezone=True), nullable=True),
        *_timestamps(),
    )
    op.create_index("ix_focus_sessions_user_id", "focus_sessions", ["user_id"])
    op.create_index("ix_focus_sessions_task_id", "focus_sessions", ["task_id"])
    op.create_table(
        "course_grades",
        sa.Column("id", sa.String(36), primary_key=True),
        _user_id(),
        sa.Column(
            "semester_id",
            sa.String(36),
            sa.ForeignKey("semesters.id", ondelete="SET NULL"),
            nullable=True,
        ),
        sa.Column("course", sa.String(100), nullable=False),
        sa.Column("credits", sa.Integer(), nullable=False),
        sa.Column("letter", sa.String(2), nullable=True),
        sa.Column("target_letter", sa.String(2), nullable=True),
        sa.Column("components", sa.JSON(), nullable=False),
        *_timestamps(),
    )
    op.create_index("ix_course_grades_user_id", "course_grades", ["user_id"])
    op.create_index("ix_course_grades_semester_id", "course_grades", ["semester_id"])
    op.create_table(
        "earlier_semesters",
        sa.Column("id", sa.String(36), primary_key=True),
        _user_id(),
        sa.Column("number", sa.Integer(), nullable=False),
        sa.Column("average", sa.Numeric(3, 2), nullable=False),
        sa.Column("credits", sa.Integer(), nullable=False),
        *_timestamps(),
        sa.UniqueConstraint("user_id", "number", name="uq_earlier_semesters_number"),
    )
    op.create_index("ix_earlier_semesters_user_id", "earlier_semesters", ["user_id"])
    op.create_table(
        "grade_settings",
        _user_id(primary_key=True),
        sa.Column("limits", sa.JSON(), nullable=True),
        sa.Column("target_average", sa.Numeric(3, 2), nullable=True),
        sa.Column("target_credits", sa.Integer(), nullable=True),
        *_timestamps(),
    )


def downgrade() -> None:
    op.drop_table("grade_settings")
    op.drop_index("ix_earlier_semesters_user_id", table_name="earlier_semesters")
    op.drop_table("earlier_semesters")
    op.drop_index("ix_course_grades_semester_id", table_name="course_grades")
    op.drop_index("ix_course_grades_user_id", table_name="course_grades")
    op.drop_table("course_grades")
    op.drop_index("ix_focus_sessions_task_id", table_name="focus_sessions")
    op.drop_index("ix_focus_sessions_user_id", table_name="focus_sessions")
    op.drop_table("focus_sessions")
    op.drop_table("focus_settings")
