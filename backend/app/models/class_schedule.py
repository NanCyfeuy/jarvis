from datetime import date

from sqlalchemy import Date, ForeignKey, Integer, String, Text
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base
from app.models.base import TimestampMixin, generate_uuid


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
    # The last day on which it can take place.
    until: Mapped[date | None] = mapped_column(Date, nullable=True)
