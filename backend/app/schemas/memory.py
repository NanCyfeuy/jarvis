from datetime import datetime
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

MemoryCategory = Literal["profile", "persistent", "contextual"]


class MemoryCreate(BaseModel):
    category: MemoryCategory
    content: str = Field(min_length=1)
    tags: list[str] = Field(default_factory=list)
    is_active: bool = True

    @field_validator("content")
    @classmethod
    def validate_content(cls, v: str) -> str:
        cleaned = v.strip()
        if not cleaned:
            raise ValueError("Content must not be blank")
        return cleaned


class MemoryUpdate(BaseModel):
    category: MemoryCategory | None = None
    content: str | None = Field(default=None, min_length=1)
    tags: list[str] | None = None
    is_active: bool | None = None

    @field_validator("content")
    @classmethod
    def validate_content(cls, v: str | None) -> str | None:
        if v is None:
            return None
        cleaned = v.strip()
        if not cleaned:
            raise ValueError("Content must not be blank")
        return cleaned


class MemoryOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    user_id: str
    category: MemoryCategory
    content: str
    tags: list[str] = Field(default_factory=list)
    is_active: bool
    source_message_id: str | None = None
    created_at: datetime
    updated_at: datetime

    @model_validator(mode="before")
    @classmethod
    def populate_tags(cls, data: Any) -> Any:
        if isinstance(data, dict):
            if "tags" not in data and "tags_json" in data:
                val = data.get("tags_json")
                data["tags"] = val if isinstance(val, list) else []
            return data
        if hasattr(data, "tags_json") and not hasattr(data, "tags"):
            val = getattr(data, "tags_json", None)
            tags = val if isinstance(val, list) else []
            return {
                "id": data.id,
                "user_id": data.user_id,
                "category": data.category,
                "content": data.content,
                "tags": tags,
                "is_active": data.is_active,
                "source_message_id": data.source_message_id,
                "created_at": data.created_at,
                "updated_at": data.updated_at,
            }
        return data


class MemoryListResponse(BaseModel):
    items: list[MemoryOut]
    total: int


class MemorySearchItem(MemoryOut):
    score: float


class MemorySearchResponse(BaseModel):
    items: list[MemorySearchItem]
    total: int
