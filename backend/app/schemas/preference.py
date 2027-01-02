import re
from datetime import datetime
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, StrictInt, field_validator
from pydantic_core import PydanticCustomError

from app.core.names import MAX_NAME_LENGTH, clean_name

ProactivityLevel = Literal["quiet", "balanced", "proactive"]
SpeakingStyle = Literal["relaxed", "formal", "short"]

_HHMM_RE = re.compile(r"^([01]\d|2[0-3]):[0-5]\d$")
_LOOK_KEY_RE = re.compile(r"[a-z_]{1,32}")
_MAX_LOOK_ENTRIES = 16
_MAX_LOOK_VALUE = 500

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
    "add_cards": 3,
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
    "record_workout": 4,
    "create_workout": 4,
    "update_workout": 4,
    "delete_workout": 3,
    "set_exercise_load": 4,
    "create_habit": 4,
    "update_habit": 4,
    "delete_habit": 3,
    "add_events": 4,
    "update_event": 4,
    "delete_event": 3,
    "add_classes": 3,
    "update_class": 4,
    "delete_class": 3,
    "update_transaction": 3,
    "control_focus": 4,
    "update_reminder": 4,
    "update_debt": 3,
    "update_subscription": 3,
    "delete_subscription": 3,
    "update_card": 4,
    "delete_card": 3,
    "update_card_deck": 4,
    "delete_card_deck": 3,
    "set_grade_target": 4,
    "delete_grade": 3,
    "delete_journal": 3,
    "delete_sleep": 3,
    "delete_weight": 3,
    "create_own_goal": 4,
    "update_own_goal": 4,
    "delete_own_goal": 3,
}


class UserPreferenceUpdate(BaseModel):
    timezone: str | None = Field(default=None, max_length=50)
    language: str | None = Field(default=None, max_length=10)
    autonomy_rules: dict[str, StrictInt] | None = None
    quiet_hours: dict[str, Any] | None = None
    proactivity_level: ProactivityLevel | None = None
    # An empty name, and null for the style, give the default back.
    assistant_name: str | None = Field(default=None, max_length=200)
    user_address: str | None = Field(default=None, max_length=200)
    speaking_style: SpeakingStyle | None = None
    # How the app looks. The server only keeps it, so that it is in the backup.
    look: dict[str, str] | None = None

    @field_validator("assistant_name", "user_address")
    @classmethod
    def validate_name(cls, v: str | None) -> str | None:
        name = clean_name(v or "")
        if name is not None and len(name) > MAX_NAME_LENGTH:
            raise ValueError(f"A name has at most {MAX_NAME_LENGTH} characters")
        return name

    @field_validator("look")
    @classmethod
    def validate_look(cls, v: dict[str, str] | None) -> dict[str, str] | None:
        if v is None:
            return None
        if len(v) > _MAX_LOOK_ENTRIES:
            raise ValueError(f"look has at most {_MAX_LOOK_ENTRIES} entries")
        for key, value in v.items():
            if not _LOOK_KEY_RE.fullmatch(key) or len(value) > _MAX_LOOK_VALUE:
                raise ValueError("look has an entry that is not allowed")
        return v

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
    assistant_name: str | None = None
    user_address: str | None = None
    speaking_style: SpeakingStyle | None = None
    look: dict[str, str] = {}
    updated_at: datetime
