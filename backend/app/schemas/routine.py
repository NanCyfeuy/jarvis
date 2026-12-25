import re
from datetime import datetime
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from app.schemas.autonomy import ActionProposalOut

RoutineTriggerType = Literal["manual", "schedule"]
RoutineStepType = Literal[
    "summarize_tasks",
    "check_calendar",
    "summarize_unread_emails",
    "finance_check",
    "daily_briefing",
    "propose_task",
    "propose_reminder",
]
RoutineRunStatus = Literal["completed", "partial", "failed"]
RoutineStepStatus = Literal["completed", "skipped", "failed"]

_SCHEDULE_TIME_RE = re.compile(r"^([01]\d|2[0-3]):[0-5]\d$")


def _validate_name(value: str) -> str:
    cleaned = value.strip()
    if not cleaned:
        raise ValueError("Routine name cannot be empty")
    if len(cleaned) > 120:
        raise ValueError("Routine name must be at most 120 characters")
    return cleaned


def _validate_schedule_time(value: str | None) -> str | None:
    if value is None:
        return None
    if not isinstance(value, str) or not _SCHEDULE_TIME_RE.fullmatch(value):
        raise ValueError("schedule_time must be in HH:MM 24-hour format")
    return value


def _validate_schedule_days(value: Any) -> list[int] | None:
    if value is None:
        return None
    if not isinstance(value, list):
        raise ValueError("schedule_days must be a list of integers between 0 and 6")
    normalized: set[int] = set()
    for item in value:
        if isinstance(item, bool) or not isinstance(item, int):
            raise ValueError("schedule_days entries must be integers (booleans are not allowed)")
        if item < 0 or item > 6:
            raise ValueError("schedule_days entries must be between 0 and 6")
        normalized.add(item)
    return sorted(normalized)


class RoutineStep(BaseModel):
    step_type: RoutineStepType
    config: dict[str, Any] = Field(default_factory=dict)


class RoutineCreate(BaseModel):
    name: str = Field(..., min_length=1, max_length=120)
    description: str | None = Field(default=None, max_length=1000)
    trigger_type: RoutineTriggerType = "manual"
    schedule_time: str | None = None
    schedule_days: list[int] | None = None
    steps: list[RoutineStep] = Field(..., min_length=1, max_length=10)
    is_enabled: bool = True

    @field_validator("name")
    @classmethod
    def check_name(cls, value: str) -> str:
        return _validate_name(value)

    @field_validator("schedule_time")
    @classmethod
    def check_schedule_time(cls, value: str | None) -> str | None:
        return _validate_schedule_time(value)

    @field_validator("schedule_days", mode="before")
    @classmethod
    def check_schedule_days(cls, value: Any) -> list[int] | None:
        return _validate_schedule_days(value)

    @model_validator(mode="after")
    def check_schedule_consistency(self) -> "RoutineCreate":
        if self.trigger_type == "schedule" and not self.schedule_time:
            raise ValueError("schedule_time is required when trigger_type is 'schedule'")
        return self


class RoutineUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=120)
    description: str | None = Field(default=None, max_length=1000)
    trigger_type: RoutineTriggerType | None = None
    schedule_time: str | None = None
    schedule_days: list[int] | None = None
    steps: list[RoutineStep] | None = Field(default=None, min_length=1, max_length=10)
    is_enabled: bool | None = None

    @field_validator("name")
    @classmethod
    def check_name(cls, value: str | None) -> str | None:
        if value is None:
            return None
        return _validate_name(value)

    @field_validator("schedule_time")
    @classmethod
    def check_schedule_time(cls, value: str | None) -> str | None:
        return _validate_schedule_time(value)

    @field_validator("schedule_days", mode="before")
    @classmethod
    def check_schedule_days(cls, value: Any) -> list[int] | None:
        return _validate_schedule_days(value)


class RoutineOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    name: str
    slug: str | None
    description: str | None
    trigger_type: RoutineTriggerType
    schedule_time: str | None
    schedule_days: list[int] | None
    steps: list[RoutineStep]
    is_enabled: bool
    is_preset: bool
    last_run_at: datetime | None
    created_at: datetime
    updated_at: datetime


class RoutineListResponse(BaseModel):
    items: list[RoutineOut]
    total: int


class RoutinePresetOut(BaseModel):
    slug: str
    name: str
    description: str
    trigger_type: RoutineTriggerType
    schedule_time: str | None
    schedule_days: list[int] | None
    steps: list[RoutineStep]


class RoutinePresetListResponse(BaseModel):
    items: list[RoutinePresetOut]


class RoutineExecuteRequest(BaseModel):
    dry_run: bool = False
    conversation_id: str | None = None


class RoutineRunStepResult(BaseModel):
    step_type: RoutineStepType
    status: RoutineStepStatus
    summary: str
    data: dict[str, Any] = Field(default_factory=dict)


class RoutineRunOut(BaseModel):
    id: str
    routine_id: str
    status: RoutineRunStatus
    summary_text: str
    step_results: list[RoutineRunStepResult]
    proposals_created: int
    proposals: list[ActionProposalOut] = Field(default_factory=list)
    triggered_by: str
    created_at: datetime


class DeviceWorkResponse(BaseModel):
    """What the background job of the app did, and when the next one has something to do."""

    routine_runs: int
    transactions_created: int
    next_wake_up_at: datetime


class RoutineRunListResponse(BaseModel):
    items: list[RoutineRunOut]
    total: int
