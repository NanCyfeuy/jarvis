from datetime import datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field

ReminderStatus = Literal["scheduled", "sent", "dismissed", "completed"]


class ReminderCreate(BaseModel):
    title: str = Field(min_length=1, max_length=255)
    remind_at: datetime
    task_id: str | None = None
    recurrence_rule: str | None = Field(default=None, max_length=255)


class ReminderUpdate(BaseModel):
    title: str | None = Field(default=None, min_length=1, max_length=255)
    remind_at: datetime | None = None
    status: ReminderStatus | None = None
    task_id: str | None = None
    recurrence_rule: str | None = Field(default=None, max_length=255)


class ReminderOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    user_id: str
    task_id: str | None
    title: str
    remind_at: datetime
    status: ReminderStatus
    recurrence_rule: str | None
    created_at: datetime
    updated_at: datetime


class ReminderListResponse(BaseModel):
    items: list[ReminderOut]
    total: int
