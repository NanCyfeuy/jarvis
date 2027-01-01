import re
from datetime import date, datetime, time, timedelta
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

_HHMM_RE = re.compile(r"^([01]\d|2[0-3]):[0-5]\d$")
_MOST_DAYS = 60
_USUAL_LENGTH = timedelta(hours=1)

Repeat = Literal["daily", "weekly", "monthly"]
# In JARVIS alone, waiting for Google, also in Google, or refused by Google.
SyncState = Literal["local", "waiting", "synced", "refused"]


def _check_time(value: str | None) -> str | None:
    if value is not None and not _HHMM_RE.fullmatch(value):
        raise ValueError("Times must match HH:MM (00:00-23:59)")
    return value


class _Fields(BaseModel):
    start_time: str | None = None
    end_time: str | None = None
    place: str | None = Field(default=None, max_length=1000)
    note: str | None = Field(default=None, max_length=8000)
    # Up to a week before. One that lasts all day counts from 08:00.
    remind_minutes: int | None = Field(default=None, ge=0, le=10_080)
    repeat: Repeat | None = None
    repeat_until: date | None = None

    _times = field_validator("start_time", "end_time")(_check_time)

    @field_validator("place", "note")
    @classmethod
    def clean_text(cls, value: str | None) -> str | None:
        return (value or "").strip() or None


class EventFields(_Fields):
    """A whole event."""

    title: str = Field(min_length=1, max_length=300)
    day: date
    end_day: date | None = None
    repeat_every: int = Field(default=1, ge=1, le=99)

    @field_validator("title")
    @classmethod
    def clean_title(cls, value: str) -> str:
        cleaned = value.strip()
        if not cleaned:
            raise ValueError("Title must not be blank")
        return cleaned

    @model_validator(mode="after")
    def complete(self) -> "EventFields":
        if self.start_time is None and self.end_time is not None:
            raise ValueError("An end time needs a start time")
        if self.start_time is not None and self.end_time is None:
            usual = datetime.combine(self.day, time.fromisoformat(self.start_time)) + _USUAL_LENGTH
            self.end_time = f"{usual:%H:%M}"
            self.end_day = max(self.end_day or usual.date(), usual.date())
        if self.end_day is None:
            is_past_midnight = (self.end_time or "") < (self.start_time or "")
            self.end_day = self.day + timedelta(days=int(is_past_midnight))
        start, end = (self.day, self.start_time or ""), (self.end_day, self.end_time or "")
        if end < start or (end == start and self.start_time is not None):
            raise ValueError("The event must end after it starts")
        if (self.end_day - self.day).days > _MOST_DAYS:
            raise ValueError(f"An event can last {_MOST_DAYS} days at most")
        if self.repeat is None:
            self.repeat_every, self.repeat_until = 1, None
        if self.repeat_until is not None and self.repeat_until < self.day:
            raise ValueError("The repetition must not end before the event starts")
        return self


class EventUpdate(_Fields):
    title: str | None = Field(default=None, max_length=300)
    day: date | None = None
    end_day: date | None = None
    repeat_every: int | None = Field(default=None, ge=1, le=99)


class EventOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    title: str
    day: date
    end_day: date
    start_time: str | None
    end_time: str | None
    place: str | None
    note: str | None
    remind_minutes: int | None
    repeat: Repeat | None
    repeat_every: int
    repeat_until: date | None
    sync: SyncState
    sync_error: str | None
