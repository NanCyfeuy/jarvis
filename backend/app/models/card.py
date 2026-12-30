from datetime import datetime

from sqlalchemy import Boolean, Float, ForeignKey, Integer, String, Text
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base
from app.models.base import TimestampMixin, UtcDateTime, generate_uuid, utcnow


class CardSettings(Base, TimestampMixin):
    """Without a row there is no reminder of cards."""

    __tablename__ = "card_settings"

    user_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), primary_key=True
    )
    # HH:MM in the user's zone.
    remind_time: Mapped[str | None] = mapped_column(String(5), nullable=True)


class CardDeck(Base, TimestampMixin):
    __tablename__ = "card_decks"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    name: Mapped[str] = mapped_column(String(100), nullable=False)
    course: Mapped[str | None] = mapped_column(String(100), nullable=True)


class Card(Base, TimestampMixin):
    """A question with its answer, and what the schedule in services/fsrs.py knows about it."""

    __tablename__ = "cards"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    deck_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("card_decks.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    # The note it was made from.
    note_id: Mapped[str | None] = mapped_column(
        String(36), ForeignKey("notes.id", ondelete="SET NULL"), nullable=True, index=True
    )
    question: Mapped[str] = mapped_column(Text, nullable=False)
    answer: Mapped[str] = mapped_column(Text, nullable=False)
    # When it is asked next. An interval of days ends at midnight in the user's zone.
    due_at: Mapped[datetime] = mapped_column(
        UtcDateTime, default=utcnow, nullable=False, index=True
    )
    # How often it was answered. Zero for a new card.
    reviews: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    reviewed_at: Mapped[datetime | None] = mapped_column(UtcDateTime, nullable=True)
    step: Mapped[int | None] = mapped_column(Integer, nullable=True, default=0)
    stability: Mapped[float | None] = mapped_column(Float, nullable=True)
    difficulty: Mapped[float | None] = mapped_column(Float, nullable=True)
    is_relearning: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
