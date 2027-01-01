from datetime import date, datetime
from typing import Literal

from pydantic import BaseModel, Field, field_validator

FocusKind = Literal["focus", "break"]
FocusPeriod = Literal["week", "month", "semester"]


class FocusLengths(BaseModel):
    """In minutes."""

    focus_minutes: int = Field(default=25, ge=1, le=180)
    break_minutes: int = Field(default=5, ge=1, le=60)
    # The break after the last session of a row.
    long_break_minutes: int = Field(default=15, ge=1, le=60)


class FocusStart(BaseModel):
    kind: FocusKind = "focus"
    task_id: str | None = Field(default=None, max_length=36)
    # The course of the task counts if this is left out.
    course: str | None = Field(default=None, max_length=100)
    # The usual length counts if this is left out.
    minutes: int | None = Field(default=None, ge=1, le=180)
    # What is worked on; the title of a task goes before it.
    title: str | None = Field(default=None, max_length=255)

    @field_validator("course", "title")
    @classmethod
    def clean_course(cls, value: str | None) -> str | None:
        return (value or "").strip() or None


class FocusSessionOut(BaseModel):
    id: str
    kind: FocusKind
    state: Literal["running", "paused", "over"]
    task_id: str | None
    title: str | None
    course: str | None
    round: int
    planned_minutes: int
    # What counts once it is over.
    minutes: int
    started_at: datetime
    # The time left is ends_at minus paused_at, or minus now while it runs.
    ends_at: datetime
    paused_at: datetime | None


class FocusStep(BaseModel):
    kind: FocusKind
    round: int
    minutes: int


class FocusOut(BaseModel):
    # Lets a client with a wrong clock count down correctly.
    now: datetime
    lengths: FocusLengths
    # Sessions in a row before the long break.
    rounds: int
    # The one that is open, or the last one of a row that still goes on.
    session: FocusSessionOut | None
    # What comes after it.
    next: FocusStep


class FocusBucket(BaseModel):
    start: date
    # The last day.
    end: date
    minutes: int


class CourseTime(BaseModel):
    # Null for sessions without a course.
    course: str | None
    minutes: int


class DoneSession(BaseModel):
    id: str
    started_at: datetime
    minutes: int


class FocusWork(BaseModel):
    """What was worked on during a day."""

    day: date
    title: str | None
    course: str | None
    # The latest first.
    sessions: list[DoneSession]
    minutes: int


class FocusStats(BaseModel):
    period: FocusPeriod
    # Null for the semester when no semester has started.
    start: date | None
    end: date | None
    semester: str | None
    minutes: int
    # Days of a week, parts of seven days of a month, or months of a semester.
    buckets: list[FocusBucket]
    # The longest first.
    courses: list[CourseTime]
    # The latest first.
    recent: list[FocusWork]
