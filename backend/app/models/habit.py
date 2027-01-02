from datetime import date

from sqlalchemy import JSON, Boolean, Date, ForeignKey, String, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base
from app.models.base import TimestampMixin, generate_uuid


class Habit(Base, TimestampMixin):
    __tablename__ = "habits"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    name: Mapped[str] = mapped_column(String(100), nullable=False)
    icon: Mapped[str] = mapped_column(String(32), nullable=False, default="check")
    # Name of a hue of the app; without one the colour of the icon applies.
    color: Mapped[str | None] = mapped_column(String(16), nullable=True)
    # Days of the week on which it is due, 1 (Monday) to 7 (Sunday).
    weekdays: Mapped[list[int]] = mapped_column(JSON, nullable=False)
    # Local time "HH:MM" of the daily reminder.
    remind_time: Mapped[str | None] = mapped_column(String(5), nullable=True)
    # Without this the habit never becomes part of a request to an AI provider.
    share_with_ai: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    start_date: Mapped[date] = mapped_column(Date, nullable=False)


class HabitCheck(Base):
    """A day on which a habit was done."""

    __tablename__ = "habit_checks"
    __table_args__ = (UniqueConstraint("habit_id", "day", name="uq_habit_checks_habit_day"),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    habit_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("habits.id", ondelete="CASCADE"), nullable=False
    )
    day: Mapped[date] = mapped_column(Date, nullable=False)
