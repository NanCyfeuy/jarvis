from datetime import date

from sqlalchemy import (
    JSON,
    Boolean,
    Date,
    ForeignKey,
    Integer,
    String,
    UniqueConstraint,
    false,
)
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base
from app.models.base import TimestampMixin, generate_uuid


class Exercise(Base, TimestampMixin):
    """A movement in the library, which any number of workouts can use."""

    __tablename__ = "exercises"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    name: Mapped[str] = mapped_column(String(100), nullable=False)
    muscles: Mapped[list[str]] = mapped_column(JSON, nullable=False)
    # What target_min, target_max and the amount of an entry count: "reps" or "seconds".
    unit: Mapped[str] = mapped_column(String(16), nullable=False)
    # What is lifted: "body" (no weight), "weight", or "added" to the weight of the body.
    load: Mapped[str] = mapped_column(
        String(16), nullable=False, default="body", server_default="body"
    )
    # Whether the amount is meant for each leg or arm.
    per_side: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    target_sets: Mapped[int] = mapped_column(Integer, nullable=False)
    target_min: Mapped[int] = mapped_column(Integer, nullable=False)
    target_max: Mapped[int | None] = mapped_column(Integer, nullable=True)
    note: Mapped[str | None] = mapped_column(String(1000), nullable=True)
    # Seconds of rest after a set, 0 for none. Null for the usual rest of the app.
    rest_seconds: Mapped[int | None] = mapped_column(Integer, nullable=True)


class Workout(Base, TimestampMixin):
    """A kind of training day."""

    __tablename__ = "workouts"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    name: Mapped[str] = mapped_column(String(60), nullable=False)
    # Days of the week on which it is planned, 1 (Monday) to 7 (Sunday). May be empty.
    weekdays: Mapped[list[int]] = mapped_column(JSON, nullable=False)
    # Local time "HH:MM" of the reminder on those days.
    remind_time: Mapped[str | None] = mapped_column(String(5), nullable=True)
    position: Mapped[int] = mapped_column(Integer, nullable=False)
    # Timed moves before and after the training, as {name, seconds, per_side, note}.
    warm_up: Mapped[list[dict] | None] = mapped_column(JSON(none_as_null=True), nullable=True)
    cool_down: Mapped[list[dict] | None] = mapped_column(JSON(none_as_null=True), nullable=True)


class WorkoutExercise(Base):
    """An exercise in a workout. Its own target replaces the one of the exercise as a whole."""

    __tablename__ = "workout_exercises"

    workout_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("workouts.id", ondelete="CASCADE"), primary_key=True
    )
    exercise_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("exercises.id", ondelete="CASCADE"), primary_key=True, index=True
    )
    position: Mapped[int] = mapped_column(Integer, nullable=False)
    # Without target_sets the target of the exercise counts.
    target_sets: Mapped[int | None] = mapped_column(Integer, nullable=True)
    target_min: Mapped[int | None] = mapped_column(Integer, nullable=True)
    target_max: Mapped[int | None] = mapped_column(Integer, nullable=True)


class WorkoutSession(Base, TimestampMixin):
    """A workout that was done on a day. It outlives the workout."""

    __tablename__ = "workout_sessions"
    __table_args__ = (UniqueConstraint("workout_id", "day", name="uq_workout_sessions_day"),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    workout_id: Mapped[str | None] = mapped_column(
        String(36), ForeignKey("workouts.id", ondelete="SET NULL"), nullable=True
    )
    workout_name: Mapped[str] = mapped_column(String(60), nullable=False)
    day: Mapped[date] = mapped_column(Date, nullable=False)
    note: Mapped[str | None] = mapped_column(String(1000), nullable=True)
    warm_up_done: Mapped[bool] = mapped_column(
        Boolean, nullable=False, default=False, server_default=false()
    )
    cool_down_done: Mapped[bool] = mapped_column(
        Boolean, nullable=False, default=False, server_default=false()
    )
    duration_seconds: Mapped[int | None] = mapped_column(Integer, nullable=True)


class WorkoutEntry(Base):
    """What was done of one exercise in a session. It outlives the exercise."""

    __tablename__ = "workout_entries"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    session_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("workout_sessions.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    exercise_id: Mapped[str | None] = mapped_column(
        String(36), ForeignKey("exercises.id", ondelete="SET NULL"), nullable=True, index=True
    )
    name: Mapped[str] = mapped_column(String(100), nullable=False)
    unit: Mapped[str] = mapped_column(String(16), nullable=False)
    per_side: Mapped[bool] = mapped_column(Boolean, nullable=False)
    position: Mapped[int] = mapped_column(Integer, nullable=False)
    sets: Mapped[int] = mapped_column(Integer, nullable=False)
    amount: Mapped[int] = mapped_column(Integer, nullable=False)
    # Each set as {"amount", "load_g"}. Null when all sets are alike and without load; `sets`
    # counts them and `amount` is the smallest either way.
    set_results: Mapped[list[dict[str, int | None]] | None] = mapped_column(
        JSON(none_as_null=True), nullable=True
    )
    note: Mapped[str | None] = mapped_column(String(500), nullable=True)
