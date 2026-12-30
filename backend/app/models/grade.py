from decimal import Decimal
from typing import Any

from sqlalchemy import JSON, ForeignKey, Integer, Numeric, String, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base
from app.models.base import TimestampMixin, generate_uuid


class CourseGrade(Base, TimestampMixin):
    """A course that counts for the average once it has a letter."""

    __tablename__ = "course_grades"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    # The grade outlives the semester.
    semester_id: Mapped[str | None] = mapped_column(
        String(36), ForeignKey("semesters.id", ondelete="SET NULL"), nullable=True, index=True
    )
    course: Mapped[str] = mapped_column(String(100), nullable=False)
    credits: Mapped[int] = mapped_column(Integer, nullable=False)
    letter: Mapped[str | None] = mapped_column(String(3), nullable=True)
    # The letter that the user wants to reach.
    target_letter: Mapped[str | None] = mapped_column(String(3), nullable=True)
    # Parts of the grade as {"name", "weight", "score"}. The score is null while it is unknown.
    components: Mapped[list[dict[str, Any]]] = mapped_column(JSON, nullable=False)


class EarlierSemester(Base, TimestampMixin):
    """A semester of which only the average is known."""

    __tablename__ = "earlier_semesters"
    __table_args__ = (UniqueConstraint("user_id", "number", name="uq_earlier_semesters_number"),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    # Such as 4 for the fourth semester.
    number: Mapped[int] = mapped_column(Integer, nullable=False)
    average: Mapped[Decimal] = mapped_column(Numeric(3, 2), nullable=False)
    credits: Mapped[int] = mapped_column(Integer, nullable=False)


class GradeSettings(Base, TimestampMixin):
    """The scale of letters and the average that the user wants to reach."""

    __tablename__ = "grade_settings"

    user_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), primary_key=True
    )
    # The best letter first, as {"letter", "points", "min_score"}. Null for the usual scale.
    scale: Mapped[list[dict[str, Any]] | None] = mapped_column(JSON, nullable=True)
    target_average: Mapped[Decimal | None] = mapped_column(Numeric(3, 2), nullable=True)
    # In how many coming credits. Null means the courses that have no letter yet.
    target_credits: Mapped[int | None] = mapped_column(Integer, nullable=True)
