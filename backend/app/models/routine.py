from datetime import datetime
from typing import Any

from sqlalchemy import (
    JSON,
    Boolean,
    ForeignKey,
    Index,
    Integer,
    String,
    Text,
    UniqueConstraint,
)
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base
from app.models.base import TimestampMixin, UtcDateTime, generate_uuid, utcnow


class Routine(Base, TimestampMixin):
    __tablename__ = "routines"
    __table_args__ = (UniqueConstraint("user_id", "slug", name="uq_routines_user_slug"),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    name: Mapped[str] = mapped_column(String(120), nullable=False)
    slug: Mapped[str | None] = mapped_column(String(64), nullable=True)
    description: Mapped[str | None] = mapped_column(Text, nullable=True)
    trigger_type: Mapped[str] = mapped_column(String(24), nullable=False, default="manual")
    schedule_time: Mapped[str | None] = mapped_column(String(5), nullable=True)
    schedule_days: Mapped[list[int] | None] = mapped_column(JSON, nullable=True)
    steps_json: Mapped[list[dict[str, Any]]] = mapped_column(JSON, nullable=False)
    is_enabled: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True)
    is_preset: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    last_run_at: Mapped[datetime | None] = mapped_column(UtcDateTime, nullable=True)


class RoutineRun(Base):
    __tablename__ = "routine_runs"
    __table_args__ = (
        Index("ix_routine_runs_routine_created", "routine_id", "created_at"),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    routine_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("routines.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    status: Mapped[str] = mapped_column(String(24), nullable=False)
    summary_text: Mapped[str] = mapped_column(Text, nullable=False)
    step_results_json: Mapped[list[dict[str, Any]]] = mapped_column(JSON, nullable=False)
    proposals_created: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    triggered_by: Mapped[str] = mapped_column(String(24), nullable=False, default="manual")
    created_at: Mapped[datetime] = mapped_column(UtcDateTime, nullable=False, default=utcnow)
