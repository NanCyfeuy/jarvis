from datetime import date
from typing import Annotated

from pydantic import BaseModel, BeforeValidator, Field
from pydantic.functional_validators import AfterValidator

from app.schemas.finance import _reject_bool_input, _validate_calendar_date

MAX_TEXT_LENGTH = 10_000

Mood = Annotated[int, BeforeValidator(_reject_bool_input), Field(ge=1, le=5)]
Day = Annotated[date, AfterValidator(lambda v: _validate_calendar_date(v, "Day"))]


class JournalUpdate(BaseModel):
    """Only what is given changes. A day that has nothing left has no entry."""

    mood: Mood | None = None
    text: str | None = Field(default=None, max_length=MAX_TEXT_LENGTH)


class JournalDay(BaseModel):
    day: date
    mood: int | None
    text: str
    # What the user has done that day.
    habits_done: int
    tasks_done: int


class JournalMark(BaseModel):
    day: date
    mood: int | None
    has_text: bool


class JournalMonth(BaseModel):
    today: date
    # The first day of the month.
    month: date
    # The days that have an entry.
    days: list[JournalMark]
    good_days: int
    # Whether days with a workout ended well more often, as far as that can be told.
    workouts_help: bool


class JournalHit(BaseModel):
    day: date
    mood: int | None
    excerpt: str


class WriteJournalPayload(BaseModel):
    day: Day | None = None
    mood: Mood | None = None
    text: str | None = Field(default=None, max_length=MAX_TEXT_LENGTH)
