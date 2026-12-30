from datetime import datetime

from sqlalchemy import ForeignKey, Integer, String
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base
from app.models.base import TimestampMixin, UtcDateTime, generate_uuid


class FocusSettings(Base, TimestampMixin):
    """The lengths that the user chose. Without a row the usual ones count."""

    __tablename__ = "focus_settings"

    user_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), primary_key=True
    )
    focus_minutes: Mapped[int] = mapped_column(Integer, nullable=False)
    break_minutes: Mapped[int] = mapped_column(Integer, nullable=False)
    long_break_minutes: Mapped[int] = mapped_column(Integer, nullable=False)


class FocusSession(Base, TimestampMixin):
    """Time to focus, or the break after it.

    It is over once ends_at has passed, so nothing has to run at that moment.
    """

    __tablename__ = "focus_sessions"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    # "focus" or "break".
    kind: Mapped[str] = mapped_column(String(16), nullable=False)
    task_id: Mapped[str | None] = mapped_column(
        String(36), ForeignKey("tasks.id", ondelete="SET NULL"), nullable=True, index=True
    )
    # The title of the task when the session started. It outlives the task.
    title: Mapped[str | None] = mapped_column(String(255), nullable=True)
    course: Mapped[str | None] = mapped_column(String(100), nullable=True)
    # Place in the row of sessions, from 1. A break has that of the session before it.
    round: Mapped[int] = mapped_column(Integer, nullable=False)
    planned_minutes: Mapped[int] = mapped_column(Integer, nullable=False)
    # What counts once the session is over: fewer than planned when it was stopped early.
    minutes: Mapped[int] = mapped_column(Integer, nullable=False)
    started_at: Mapped[datetime] = mapped_column(UtcDateTime, nullable=False)
    ends_at: Mapped[datetime] = mapped_column(UtcDateTime, nullable=False)
    # Set while the session is paused. ends_at moves when it goes on.
    paused_at: Mapped[datetime | None] = mapped_column(UtcDateTime, nullable=True)
