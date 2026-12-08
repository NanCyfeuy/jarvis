from typing import Any

from sqlalchemy import JSON, ForeignKey, String, Text, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base
from app.models.base import TimestampMixin, generate_uuid


class DailyBriefing(Base, TimestampMixin):
    __tablename__ = "daily_briefings"
    __table_args__ = (
        UniqueConstraint("user_id", "briefing_date", name="uq_daily_briefings_user_date"),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    briefing_date: Mapped[str] = mapped_column(String(10), nullable=False)
    summary_text: Mapped[str] = mapped_column(Text, nullable=False)
    highlights_json: Mapped[list[str]] = mapped_column(JSON, nullable=False, default=list)
    insights_json: Mapped[list[dict[str, Any]]] = mapped_column(JSON, nullable=False, default=list)
    generated_by: Mapped[str] = mapped_column(String(32), nullable=False, default="deterministic")
