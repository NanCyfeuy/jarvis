from datetime import datetime
from typing import Any
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from app.schemas.autonomy import ActionProposalOut
from app.schemas.vision import ImageUpload

MAX_MESSAGE_IMAGES = 5


class ConversationCreate(BaseModel):
    title: str | None = Field(default=None, max_length=255)


class ConversationUpdate(BaseModel):
    title: str = Field(max_length=255)

    @field_validator("title")
    @classmethod
    def strip_title(cls, value: str) -> str:
        title = value.strip()
        if not title:
            raise ValueError("title must not be blank")
        return title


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
    # May be empty with photos.
    content: str = Field(default="", max_length=16000)
    # Chosen by the app, so that it can stop the reply at any time.
    message_id: UUID | None = None
    images: list[ImageUpload] = Field(default_factory=list, max_length=MAX_MESSAGE_IMAGES)
    # The last message of the user, whose place this one takes with its reply. Its photos stay.
    replaces: UUID | None = None

    @model_validator(mode="after")
    def check_content(self) -> "SendMessageRequest":
        if not self.content and not self.images and self.replaces is None:
            raise ValueError("content or images are required")
        return self


class StopReplyOut(BaseModel):
    # The message is gone too, unless something was done or proposed already.
    removed: bool
