from typing import Literal

from pydantic import BaseModel, Field

LLMSlot = Literal["smart", "fast"]
LLMProvider = Literal["gemini", "openai", "anthropic", "openrouter", "ollama"]
LLMConfigSource = Literal["db", "env", "unconfigured"]
LLMFailureReason = Literal["key", "refused", "quota", "network", "model", "busy", "other"]


class LLMConfigUpsertRequest(BaseModel):
    provider: LLMProvider
    model_name: str = Field(min_length=1, max_length=100)
    base_url: str | None = Field(default=None, max_length=255)
    api_key: str | None = None
    is_active: bool = True


class LLMConfigSlotStatus(BaseModel):
    slot: LLMSlot
    provider: str
    model_name: str
    base_url: str | None = None
    masked_api_key: str
    has_api_key: bool
    source: LLMConfigSource
    is_active: bool


class LLMConfigListResponse(BaseModel):
    items: list[LLMConfigSlotStatus]


class LLMConfigTestResponse(BaseModel):
    ok: bool
    slot: LLMSlot
    provider: str
    model_name: str
    source: LLMConfigSource
    latency_ms: int
    message: str
    reason: LLMFailureReason | None = None
