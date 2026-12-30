from datetime import date

from sqlalchemy import Date, ForeignKey, Integer, String, Text, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base
from app.models.base import TimestampMixin, generate_uuid


class JournalEntry(Base, TimestampMixin):
    """How a day was. A day without a mood and a text has no entry."""

    __tablename__ = "journal_entries"
    __table_args__ = (UniqueConstraint("user_id", "day", name="uq_journal_entries_user_day"),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), nullable=False
    )
    day: Mapped[date] = mapped_column(Date, nullable=False)
    # From 1 (a hard day) to 5 (a happy one).
    mood: Mapped[int | None] = mapped_column(Integer, nullable=True)
    # Private: it reaches an AI provider only when the user asks about the journal.
    text: Mapped[str] = mapped_column(Text, nullable=False, default="", server_default="")
