from datetime import date
from typing import Literal

from pydantic import BaseModel

StatisticsPeriod = Literal["month", "semester", "year"]
# What is counted for a day.
Measure = Literal["tasks", "mood", "spending", "sleep", "habits", "focus"]
# What divides the days into two kinds.
Split = Literal["sleep", "workout", "weekend"]


class DaysOut(BaseModel):
    """The days of one kind."""

    days: int
    # Null while there are too few days of either kind.
    value: float | None


class ComparisonOut(BaseModel):
    measure: Measure
    split: Split
    # Days after a night of seven hours or more, with a workout, or of a weekend.
    first: DaysOut
    # The other days.
    second: DaysOut
    # Whether the difference is larger than what chance often makes. It says nothing about a cause.
    is_clear: bool


class StatisticsOut(BaseModel):
    today: date
    timezone: str
    period: StatisticsPeriod
    # Null for the semester when no semester has started. The present day is not over, so the
    # period ends before it.
    start: date | None
    end: date | None
    semester: str | None
    # The least number of days of each kind.
    least_days: int
    # That of the money.
    currency: str
    # The clearest first, and those with too few days last.
    comparisons: list[ComparisonOut]
