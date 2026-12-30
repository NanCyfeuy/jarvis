from datetime import date

from sqlalchemy import Date, ForeignKey, String
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base


class EarnedBadge(Base):
    """A badge that was reached. It stays, whatever happens to the data that gave it."""

    __tablename__ = "earned_badges"

    user_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), primary_key=True
    )
    # Of an entry in app.services.achievement.BADGES.
    key: Mapped[str] = mapped_column(String(40), primary_key=True)
    day: Mapped[date] = mapped_column(Date, nullable=False)
