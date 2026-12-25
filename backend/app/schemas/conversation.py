from datetime import datetime
from typing import Any

from pydantic import BaseModel, ConfigDict, Field, model_validator

from app.schemas.autonomy import ActionProposalOut


class ConversationCreate(BaseModel):
    title: str | None = Field(default=None, max_length=255)


class ConversationOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    user_id: str
    title: str
    last_message_at: datetime | None = None
    created_at: datetime
    updated_at: datetime


class ConversationListResponse(BaseModel):
    items: list[ConversationOut]
    total: int


class MessageOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    conversation_id: str
    user_id: str
    role: str
    content: str
    metadata: dict[str, Any] | None = None
    # What the assistant did or proposed in this message.
    actions: list[ActionProposalOut] = Field(default_factory=list)
    created_at: datetime
    updated_at: datetime

    @model_validator(mode="before")
    @classmethod
    def populate_metadata(cls, data: Any) -> Any:
        if isinstance(data, dict):
            if "metadata" not in data and "metadata_json" in data:
                data["metadata"] = data.get("metadata_json")
            return data
        if hasattr(data, "metadata_json"):
            return {
                "id": data.id,
                "conversation_id": data.conversation_id,
                "user_id": data.user_id,
                "role": data.role,
                "content": data.content,
                "metadata": getattr(data, "metadata_json", None),
                "created_at": data.created_at,
                "updated_at": data.updated_at,
            }
        return data


class ConversationDetailOut(ConversationOut):
    messages: list[MessageOut] = Field(default_factory=list)
    total_messages: int = 0
    has_more: bool = False


class SendMessageRequest(BaseModel):
    content: str = Field(min_length=1, max_length=16000)
