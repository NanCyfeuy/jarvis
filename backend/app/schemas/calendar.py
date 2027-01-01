from datetime import datetime
from typing import Literal

from pydantic import BaseModel, Field, model_validator

from app.schemas.event import EventOut


class CalendarEventOut(BaseModel):
    id: str
    summary: str
    description: str | None = None
    location: str | None = None
    start: datetime
    end: datetime
    all_day: bool = False
    html_link: str | None = None
    source: Literal["google_calendar", "jarvis", "phone"] = "google_calendar"
    # The whole event, if it is one of JARVIS. The rest is this one of its times.
    event: EventOut | None = None


class CalendarEventListResponse(BaseModel):
    connected: bool
    auth_type: str | None = None
    items: list[CalendarEventOut] = Field(default_factory=list)
    total: int = 0
    # Why the events of the connected calendar are missing.
    warning: str | None = None
    warning_code: str | None = None


class CalendarConflictItem(BaseModel):
    event_a: CalendarEventOut
    event_b: CalendarEventOut | None = None
    overlap_start: datetime
    overlap_end: datetime
    overlap_minutes: int


class CalendarConflictsResponse(BaseModel):
    connected: bool
    has_conflicts: bool
    conflicts: list[CalendarConflictItem] = Field(default_factory=list)
    total: int = 0


class CalendarEventCreatePayload(BaseModel):
    summary: str = Field(min_length=1, max_length=500)
    start: datetime
    end: datetime
    description: str | None = None
    location: str | None = None
    all_day: bool = False

    @model_validator(mode="after")
    def _validate_range(self) -> "CalendarEventCreatePayload":
        if self.end <= self.start:
            raise ValueError("end must be after start")
        return self


class CalendarEventUpdatePayload(BaseModel):
    event_id: str = Field(min_length=1, max_length=255)
    summary: str | None = Field(default=None, min_length=1, max_length=500)
    start: datetime | None = None
    end: datetime | None = None
    description: str | None = None
    location: str | None = None
    all_day: bool | None = None

    @model_validator(mode="after")
    def _validate_range(self) -> "CalendarEventUpdatePayload":
        if self.start is not None and self.end is not None and self.end <= self.start:
            raise ValueError("end must be after start")
        return self


class CalendarEventDeletePayload(BaseModel):
    event_id: str = Field(min_length=1, max_length=255)
