from datetime import date

from pydantic import BaseModel

from app.schemas.finance import StatsCategoryItem


class WeekTasks(BaseModel):
    # Tasks finished in the week. Steps and to-dos do not count.
    done: int
    # Open tasks with a deadline in the week after. None once that week is over.
    due_next: int | None


class WeekWorkouts(BaseModel):
    # Trainings that were planned for the week, also those done on another day of it.
    done: int
    planned: int
    # Trainings beyond the plan.
    extra: int
    # Names of the workouts whose day has passed without a training.
    missed: list[str]


class WeekHabits(BaseModel):
    # Share of the days on which a habit was due and done.
    percent: int
    # The habit with the highest share, when at least one was done.
    best: str | None


class WeekExpenses(BaseModel):
    currency: str
    total: float
    # From Monday to Sunday.
    days: list[float]
    top_category: StatsCategoryItem


class WeekDeadline(BaseModel):
    task_id: str
    title: str
    # The local day of the deadline.
    day: date


class WeeklySummaryOut(BaseModel):
    """A week from Monday to Sunday. A part without data is None."""

    today: date
    # Name of the zone in which the days are meant.
    timezone: str
    start: date
    end: date
    tasks: WeekTasks | None
    workouts: WeekWorkouts | None
    habits: WeekHabits | None
    expenses: WeekExpenses | None
    next_week: list[WeekDeadline]
