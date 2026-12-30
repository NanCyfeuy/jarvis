import re
from datetime import datetime
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, StrictInt, field_validator
from pydantic_core import PydanticCustomError

ProactivityLevel = Literal["quiet", "balanced", "proactive"]

_HHMM_RE = re.compile(r"^([01]\d|2[0-3]):[0-5]\d$")

EXTERNAL_WRITE_ACTIONS: frozenset[str] = frozenset(
    {
        "create_calendar_event",
        "update_calendar_event",
        "delete_calendar_event",
        "create_email_draft",
        "send_email",
    }
)

DEFAULT_AUTONOMY_RULES: dict[str, int] = {
    "create_task": 4,
    "update_task": 4,
    "delete_task": 3,
    "propose_task_breakdown": 3,
    "mark_habit": 4,
    "start_focus": 4,
    "set_grade": 3,
    "create_reminder": 4,
    "delete_reminder": 3,
    "create_note": 4,
    "update_note": 4,
    "delete_note": 3,
    "save_memory_explicit": 4,
    "save_memory_implicit": 3,
    "delete_memory": 3,
    "create_calendar_event": 3,
    "update_calendar_event": 3,
    "delete_calendar_event": 3,
    "create_email_draft": 3,
    "send_email": 3,
    "record_transaction": 4,
    "set_budget": 3,
    "update_savings_goal": 3,
    "delete_transaction": 3,
    "create_debt": 4,
    "record_debt_payment": 4,
    "split_bill": 4,
    "delete_debt": 3,
    "create_subscription": 4,
    "mark_subscription": 4,
    "write_journal": 4,
    "log_water": 4,
    "log_sleep": 4,
    "log_weight": 4,
}


class UserPreferenceUpdate(BaseModel):
    timezone: str | None = Field(default=None, max_length=50)
    language: str | None = Field(default=None, max_length=10)
    autonomy_rules: dict[str, StrictInt] | None = None
    quiet_hours: dict[str, Any] | None = None
    proactivity_level: ProactivityLevel | None = None

    @field_validator("timezone", "language")
    @classmethod
    def validate_non_blank_text(cls, v: str | None) -> str | None:
        if v is None:
            return None
        cleaned = v.strip()
        if not cleaned:
            raise ValueError("Value must not be empty or whitespace")
        return cleaned

    @field_validator("quiet_hours")
    @classmethod
    def validate_quiet_hours(cls, v: dict[str, Any] | None) -> dict[str, Any] | None:
        if v is None:
            return None
        if not isinstance(v, dict):
            raise ValueError("quiet_hours must be a dictionary")
        if "enabled" in v and not isinstance(v["enabled"], bool):
            raise ValueError("quiet_hours.enabled must be a boolean")
        for key in ("start", "end"):
            if key in v:
                val = v[key]
                if not isinstance(val, str) or not _HHMM_RE.fullmatch(val):
                    raise ValueError(f"quiet_hours.{key} must match HH:MM (00:00-23:59)")
        if v.get("enabled", True) is True:
            if "start" not in v or "end" not in v:
                raise ValueError("quiet_hours requires both start and end when enabled")
            if v["start"] == v["end"]:
                raise ValueError("quiet_hours start and end must differ")
        return v

    @field_validator("autonomy_rules")
    @classmethod
    def validate_autonomy_rules(cls, v: dict[str, int] | None) -> dict[str, int] | None:
        if v is None:
            return None
        for key, val in v.items():
            if isinstance(val, bool) or not isinstance(val, int) or val < 0 or val > 4:
                raise PydanticCustomError(
                    "value_error",
                    "Autonomy rule level for '{key}' must be an integer between 0 and 4",
                    {"key": key},
                )
            if key in EXTERNAL_WRITE_ACTIONS and val >= 4:
                raise PydanticCustomError(
                    "value_error",
                    "External write action '{key}' cannot exceed autonomy level 3",
                    {"key": key},
                )
        return v


class UserPreferenceOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    timezone: str
    language: str
    autonomy_rules: dict[str, int]
    quiet_hours: dict[str, Any] | None
    proactivity_level: ProactivityLevel
    updated_at: datetime
