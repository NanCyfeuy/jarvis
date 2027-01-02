import re
from datetime import date

from pydantic import BaseModel, Field, field_validator

from app.core.symbols import HabitColor

_HHMM_RE = re.compile(r"^([01]\d|2[0-3]):[0-5]\d$")
EVERY_DAY = [1, 2, 3, 4, 5, 6, 7]


def _clean_name(value: str) -> str:
    cleaned = value.strip()
    if not cleaned:
        raise ValueError("Name must not be blank")
    return cleaned


def _clean_weekdays(value: list[int]) -> list[int]:
    days = sorted(set(value))
    if not days or days[0] < 1 or days[-1] > 7:
        raise ValueError("weekdays must hold at least one day from 1 (Monday) to 7 (Sunday)")
    return days


def _check_time(value: str | None) -> str | None:
    if value is not None and not _HHMM_RE.fullmatch(value):
        raise ValueError("remind_time must match HH:MM (00:00-23:59)")
    return value


class HabitCreate(BaseModel):
    name: str = Field(min_length=1, max_length=100)
    icon: str = Field(default="check", min_length=1, max_length=32)
    color: HabitColor | None = None
    weekdays: list[int] = Field(default_factory=lambda: list(EVERY_DAY))
    remind_time: str | None = None
    share_with_ai: bool = False

    _name = field_validator("name")(_clean_name)
    _weekdays = field_validator("weekdays")(_clean_weekdays)
    _remind_time = field_validator("remind_time")(_check_time)


class HabitUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=100)
    icon: str | None = Field(default=None, min_length=1, max_length=32)
    color: HabitColor | None = None
    weekdays: list[int] | None = None
    remind_time: str | None = None
    share_with_ai: bool | None = None

    @field_validator("name")
    @classmethod
    def validate_name(cls, value: str | None) -> str | None:
        return None if value is None else _clean_name(value)

    @field_validator("weekdays")
    @classmethod
    def validate_weekdays(cls, value: list[int] | None) -> list[int] | None:
        return None if value is None else _clean_weekdays(value)

    _remind_time = field_validator("remind_time")(_check_time)


class HabitOut(BaseModel):
    id: str
    name: str
    icon: str
    color: str | None
    weekdays: list[int]
    remind_time: str | None
    share_with_ai: bool
    start_date: date
    # Due days done without a gap up to today. A due day that is not over does not end it.
    current_streak: int
    best_streak: int
    # Done days in the requested period, oldest first.
    done_days: list[date]


class HabitListResponse(BaseModel):
    today: date
    # Name of the zone in which days and reminder times are meant.
    timezone: str
    items: list[HabitOut]


class MarkHabitPayload(BaseModel):
    habit_id: str
    day: date | None = None
    done: bool = True
