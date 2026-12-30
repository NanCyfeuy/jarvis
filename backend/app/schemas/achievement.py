from datetime import date
from typing import Literal

from pydantic import BaseModel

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
