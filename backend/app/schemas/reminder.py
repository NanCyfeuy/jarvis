from datetime import datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

from app.services.reminder_recurrence import parse_rule

ReminderStatus = Literal["scheduled", "sent", "dismissed", "completed"]


def _canonical_rule(v: str | None) -> str | None:
    parsed = parse_rule(v)
    return None if parsed is None else parsed.format()


class ReminderCreate(BaseModel):
    title: str = Field(min_length=1, max_length=255)
    remind_at: datetime
    task_id: str | None = None
    note_id: str | None = None
    debt_id: str | None = None
    recurrence_rule: str | None = Field(default=None, max_length=255)

    @field_validator("title")
    @classmethod
    def validate_title(cls, v: str) -> str:
        cleaned = v.strip()
        if not cleaned:
            raise ValueError("Title must not be blank")
        return cleaned

    @field_validator("recurrence_rule")
    @classmethod
    def validate_recurrence_rule(cls, v: str | None) -> str | None:
        return _canonical_rule(v)


class ReminderUpdate(BaseModel):
    title: str | None = Field(default=None, min_length=1, max_length=255)
    remind_at: datetime | None = None
    status: ReminderStatus | None = None
    task_id: str | None = None
    note_id: str | None = None
    debt_id: str | None = None
    recurrence_rule: str | None = Field(default=None, max_length=255)

    @field_validator("title")
    @classmethod
    def validate_title(cls, v: str | None) -> str | None:
        if v is None:
            return None
        cleaned = v.strip()
        if not cleaned:
            raise ValueError("Title must not be blank")
        return cleaned

    @field_validator("recurrence_rule")
    @classmethod
    def validate_recurrence_rule(cls, v: str | None) -> str | None:
        return _canonical_rule(v)


class ReminderOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    user_id: str
    task_id: str | None
    note_id: str | None
    debt_id: str | None
    # The subscription whose next date it tells. The server keeps it.
    recurring_id: str | None
    # The event that it tells. The server keeps it, too.
    event_id: str | None
    title: str
    remind_at: datetime
    status: ReminderStatus
    recurrence_rule: str | None
    created_at: datetime
    updated_at: datetime
    next_occurrences: list[datetime] = Field(default_factory=list)


class ReminderListResponse(BaseModel):
    items: list[ReminderOut]
    total: int
