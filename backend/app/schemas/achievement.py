from datetime import date
from typing import Annotated, Literal

from pydantic import BaseModel, Field, StringConstraints, field_validator

PointKind = Literal["tasks", "habit_days", "workouts", "focus_hours", "goals"]
BadgeKind = Literal[
    "tasks", "habit_days", "habit_streak", "workouts", "focus_hours", "goals", "average"
]


class PointsOut(BaseModel):
    """What one kind of thing gave in the present week, and what each of it is worth."""

    kind: PointKind
    each: int
    week_count: int
    week_points: int


class BadgeOut(BaseModel):
    key: str
    kind: BadgeKind
    goal: float
    # What is reached of the goal by now. It may fall below the goal of an earned badge.
    progress: float
    earned_on: date | None


GoalKind = Literal[
    "tasks", "habit_days", "habit_streak", "workouts", "focus_hours", "journal_days"
]
GoalName = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=60)]
GoalTarget = Annotated[int, Field(ge=1, le=9999)]


def _clean_category(value: str | None) -> str | None:
    return (value or "").strip() or None


class OwnGoalCreate(BaseModel):
    name: GoalName
    kind: GoalKind
    target: GoalTarget
    # Only for finished tasks and focus hours.
    category: str | None = Field(default=None, max_length=100)
    # Only for the days and the streak of a habit.
    habit_id: str | None = Field(default=None, max_length=36)
    # Today if neither this nor from_beginning is given.
    start_date: date | None = None
    from_beginning: bool = False
    deadline: date | None = None

    _category = field_validator("category")(_clean_category)


class OwnGoalUpdate(BaseModel):
    """A field that is left out stays. Null or empty takes away a category or a deadline."""

    name: GoalName | None = None
    kind: GoalKind | None = None
    target: GoalTarget | None = None
    category: str | None = Field(default=None, max_length=100)
    habit_id: str | None = Field(default=None, max_length=36)
    start_date: date | None = None
    from_beginning: bool | None = None
    deadline: date | None = None

    _category = field_validator("category")(_clean_category)


class OwnGoalOut(BaseModel):
    id: str
    name: str
    kind: GoalKind
    target: int
    category: str | None
    habit_id: str | None
    habit_name: str | None
    habit_deleted: bool
    # Null counts from the beginning.
    start_date: date | None
    deadline: date | None
    # What is reached by now. It may fall below the target of a reached goal.
    progress: int
    reached_on: date | None


class AchievementsOut(BaseModel):
    today: date
    timezone: str
    points: int
    level: int
    # The points at which the level began, and those at which the next one begins.
    level_points: int
    next_level_points: int
    week_points: int
    points_by_kind: list[PointsOut]
    badges: list[BadgeOut]
    goals: list[OwnGoalOut]
