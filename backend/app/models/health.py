from datetime import date
from decimal import Decimal

from sqlalchemy import Date, ForeignKey, Integer, Numeric, String, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base
from app.models.base import TimestampMixin, generate_uuid

DEFAULT_WATER_GOAL = 8


def _user_link() -> Mapped[str]:
    return mapped_column(String(36), ForeignKey("users.id", ondelete="CASCADE"), nullable=False)


class SleepEntry(Base, TimestampMixin):
    """A night. It belongs to the day on which the user woke up."""

    __tablename__ = "sleep_entries"
    __table_args__ = (UniqueConstraint("user_id", "day", name="uq_sleep_entries_user_day"),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = _user_link()
    day: Mapped[date] = mapped_column(Date, nullable=False)
    # Local times "HH:MM". The start is on the day before when it is later than the end.
    start_time: Mapped[str] = mapped_column(String(5), nullable=False)
    end_time: Mapped[str] = mapped_column(String(5), nullable=False)
    # Counted when it is written, as the clock may change during the night.
    minutes: Mapped[int] = mapped_column(Integer, nullable=False)


class WaterDay(Base, TimestampMixin):
    __tablename__ = "water_days"
    __table_args__ = (UniqueConstraint("user_id", "day", name="uq_water_days_user_day"),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = _user_link()
    day: Mapped[date] = mapped_column(Date, nullable=False)
    glasses: Mapped[int] = mapped_column(Integer, nullable=False, default=0)


class WeightEntry(Base, TimestampMixin):
    __tablename__ = "weight_entries"
    __table_args__ = (UniqueConstraint("user_id", "day", name="uq_weight_entries_user_day"),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = _user_link()
    day: Mapped[date] = mapped_column(Date, nullable=False)
    kg: Mapped[Decimal] = mapped_column(Numeric(5, 2), nullable=False)


class HealthSettings(Base):
    """What the user aims for. There is no row while nothing was chosen."""

    __tablename__ = "health_settings"

    user_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), primary_key=True
    )
    water_goal: Mapped[int] = mapped_column(Integer, nullable=False, default=DEFAULT_WATER_GOAL)
    # Only what the user enters. The app never proposes one.
    weight_target: Mapped[Decimal | None] = mapped_column(Numeric(5, 2), nullable=True)
