from datetime import date

from sqlalchemy import Date, ForeignKey, Integer, String
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base
from app.models.base import TimestampMixin, generate_uuid


class EarnedBadge(Base):
    """A badge that was reached. It stays, whatever happens to the data that gave it."""

    __tablename__ = "earned_badges"

    user_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), primary_key=True
    )
    # Of an entry in app.services.achievement.BADGES.
    key: Mapped[str] = mapped_column(String(40), primary_key=True)
    day: Mapped[date] = mapped_column(Date, nullable=False)


class OwnGoal(Base, TimestampMixin):
    """A goal that the user made. It gives no points."""

    __tablename__ = "own_goals"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    name: Mapped[str] = mapped_column(String(60), nullable=False)
    # A GoalKind of app.schemas.achievement.
    kind: Mapped[str] = mapped_column(String(16), nullable=False)
    category: Mapped[str | None] = mapped_column(String(100), nullable=True)
    # No foreign key: a habit that is deleted and brought back is the habit of the goal again.
    habit_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    # The last name of the habit, which outlives it.
    habit_name: Mapped[str | None] = mapped_column(String(100), nullable=True)
    target: Mapped[int] = mapped_column(Integer, nullable=False)
    # Null counts from the beginning.
    start_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    deadline: Mapped[date | None] = mapped_column(Date, nullable=True)
    # Once set, the goal stays reached, whatever happens to the data that gave it.
    reached_on: Mapped[date | None] = mapped_column(Date, nullable=True)
