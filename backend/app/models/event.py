from datetime import date

from sqlalchemy import Boolean, Date, ForeignKey, Integer, String, Text, true
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base
from app.models.base import TimestampMixin, generate_uuid


class Event(Base, TimestampMixin):
    """An activity of the user. A connected Google Calendar holds a copy of it."""

    __tablename__ = "events"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    title: Mapped[str] = mapped_column(String(300), nullable=False)
    # The first and the last local day.
    day: Mapped[date] = mapped_column(Date, nullable=False, index=True)
    end_day: Mapped[date] = mapped_column(Date, nullable=False)
    # Local times "HH:MM". Both are missing when it lasts all day.
    start_time: Mapped[str | None] = mapped_column(String(5), nullable=True)
    end_time: Mapped[str | None] = mapped_column(String(5), nullable=True)
    place: Mapped[str | None] = mapped_column(String(1000), nullable=True)
    note: Mapped[str | None] = mapped_column(Text, nullable=True)
    # The reminder rings this long before the start; none without it.
    remind_minutes: Mapped[int | None] = mapped_column(Integer, nullable=True)
    # "daily", "weekly" or "monthly", on each repeat_every-th one, up to repeat_until.
    repeat: Mapped[str | None] = mapped_column(String(10), nullable=True)
    repeat_every: Mapped[int] = mapped_column(Integer, nullable=False, default=1)
    repeat_until: Mapped[date | None] = mapped_column(Date, nullable=True)
    # Whether Google Calendar does not have the present state yet.
    needs_push: Mapped[bool] = mapped_column(
        Boolean, nullable=False, default=True, server_default=true()
    )
    # The mark of the last state that both sides had; none before the first copy.
    google_updated: Mapped[str | None] = mapped_column(String(40), nullable=True)
    # Why Google refused it.
    sync_error: Mapped[str | None] = mapped_column(Text, nullable=True)
    # Where its copy is in the calendar of a phone, as JSON.
    device_copy: Mapped[str | None] = mapped_column(Text, nullable=True)


class DeletedEvent(Base, TimestampMixin):
    """An event that is gone here, and still has to go from Google Calendar."""

    __tablename__ = "deleted_events"

    # The ID that the event had.
    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    device_copy: Mapped[str | None] = mapped_column(Text, nullable=True)
