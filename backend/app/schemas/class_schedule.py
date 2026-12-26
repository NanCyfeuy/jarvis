import re
from datetime import date

from pydantic import BaseModel, ConfigDict, Field, field_validator

_HHMM_RE = re.compile(r"^([01]\d|2[0-3]):[0-5]\d$")


def _clean_course(value: str) -> str:
    cleaned = value.strip()
    if not cleaned:
        raise ValueError("Course must not be blank")
    return cleaned


def _check_time(value: str) -> str:
    if not _HHMM_RE.fullmatch(value):
        raise ValueError("Times must match HH:MM (00:00-23:59)")
    return value


class _OptionalFields(BaseModel):
    place: str | None = Field(default=None, max_length=100)
    note: str | None = Field(default=None, max_length=1000)
    remind_minutes: int | None = Field(default=None, ge=0, le=180)
    until: date | None = None

    @field_validator("place", "note")
    @classmethod
    def clean_text(cls, value: str | None) -> str | None:
        return (value or "").strip() or None


class ClassCreate(_OptionalFields):
    course: str = Field(min_length=1, max_length=100)
    # One class is stored for each day.
    weekdays: list[int] = Field(min_length=1, max_length=7)
    start_time: str
    end_time: str

    _course = field_validator("course")(_clean_course)
    _times = field_validator("start_time", "end_time")(_check_time)

    @field_validator("weekdays")
    @classmethod
    def clean_weekdays(cls, value: list[int]) -> list[int]:
        days = sorted(set(value))
        if days[0] < 1 or days[-1] > 7:
            raise ValueError("weekdays must be from 1 (Monday) to 7 (Sunday)")
        return days


class ClassUpdate(_OptionalFields):
    course: str | None = Field(default=None, min_length=1, max_length=100)
    weekday: int | None = Field(default=None, ge=1, le=7)
    start_time: str | None = None
    end_time: str | None = None

    @field_validator("course")
    @classmethod
    def validate_course(cls, value: str | None) -> str | None:
        return None if value is None else _clean_course(value)

    @field_validator("start_time", "end_time")
    @classmethod
    def validate_times(cls, value: str | None) -> str | None:
        return None if value is None else _check_time(value)


class ClassOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    course: str
    weekday: int
    start_time: str
    end_time: str
    place: str | None
    note: str | None
    remind_minutes: int | None
    until: date | None


class ClassListResponse(BaseModel):
    # Name of the zone in which days and times are meant.
    timezone: str
    items: list[ClassOut]
