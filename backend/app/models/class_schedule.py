from datetime import date

from sqlalchemy import Boolean, Date, ForeignKey, Integer, String, Text, false
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base
from app.models.base import TimestampMixin, generate_uuid


class Semester(Base, TimestampMixin):
    """A term. Its classes take place from its first to its last day."""

    __tablename__ = "semesters"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    name: Mapped[str] = mapped_column(String(60), nullable=False)
    start_day: Mapped[date] = mapped_column(Date, nullable=False)
    end_day: Mapped[date] = mapped_column(Date, nullable=False)
    # For the classes that follow the semester; none without it.
    remind_minutes: Mapped[int | None] = mapped_column(Integer, nullable=True)


class WeeklyClass(Base, TimestampMixin):
    """A class that a course holds every week on the same day."""

    __tablename__ = "classes"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    course: Mapped[str] = mapped_column(String(100), nullable=False)
    # 1 (Monday) to 7 (Sunday).
    weekday: Mapped[int] = mapped_column(Integer, nullable=False)
    # Local times "HH:MM".
    start_time: Mapped[str] = mapped_column(String(5), nullable=False)
    end_time: Mapped[str] = mapped_column(String(5), nullable=False)
    place: Mapped[str | None] = mapped_column(String(100), nullable=True)
    note: Mapped[str | None] = mapped_column(Text, nullable=True)
    # The reminder rings this long before the start; none without it.
    remind_minutes: Mapped[int | None] = mapped_column(Integer, nullable=True)
    semester_id: Mapped[str | None] = mapped_column(
        String(36),
        ForeignKey("semesters.id", ondelete="CASCADE", name="fk_classes_semester_id"),
        nullable=True,
        index=True,
    )
    # Whether the reminder of the semester counts instead of its own.
    follows_semester: Mapped[bool] = mapped_column(
        Boolean, nullable=False, default=False, server_default=false()
    )
    # The last day on which it can take place, if it has no semester.
    until: Mapped[date | None] = mapped_column(Date, nullable=True)
