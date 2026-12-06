from datetime import datetime
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, StrictInt, field_validator
from pydantic_core import PydanticCustomError

ProactivityLevel = Literal["quiet", "balanced", "proactive"]

DEFAULT_AUTONOMY_RULES: dict[str, int] = {
    "create_task": 4,
    "update_task": 4,
    "delete_task": 3,
    "propose_task_breakdown": 3,
    "create_reminder": 4,
    "delete_reminder": 3,
    "save_memory_explicit": 4,
    "save_memory_implicit": 3,
    "delete_memory": 3,
}


class UserPreferenceUpdate(BaseModel):
    timezone: str | None = Field(default=None, max_length=50)
    language: str | None = Field(default=None, max_length=10)
    autonomy_rules: dict[str, StrictInt] | None = None
    quiet_hours: dict[str, Any] | None = None
    proactivity_level: ProactivityLevel | None = None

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
        return v


class UserPreferenceOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    timezone: str
    language: str
    autonomy_rules: dict[str, int]
    quiet_hours: dict[str, Any] | None
    proactivity_level: ProactivityLevel
    updated_at: datetime
