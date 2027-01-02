from datetime import datetime
from typing import Any, Literal
from uuid import UUID

from pydantic import BaseModel, Field, field_validator

from app.schemas.autonomy import ActionProposalOut

ALLOWED_IMAGE_MIME_TYPES: frozenset[str] = frozenset({"image/jpeg", "image/png", "image/webp"})
MAX_IMAGE_BYTES: int = 5 * 1024 * 1024

VisionMode = Literal["auto", "receipt", "note", "document"]
VisionDetectedKind = Literal["receipt", "note", "document", "general"]
VisionActionType = Literal[
    "record_transaction",
    "create_task",
    "create_reminder",
    "save_memory",
]


class ImageUpload(BaseModel):
    image_base64: str = Field(..., min_length=1)
    mime_type: str = Field(..., min_length=1, max_length=64)

    @field_validator("mime_type")
    @classmethod
    def validate_mime_type(cls, value: str) -> str:
        normalized = value.strip().lower()
        if normalized not in ALLOWED_IMAGE_MIME_TYPES:
            allowed = ", ".join(sorted(ALLOWED_IMAGE_MIME_TYPES))
            raise ValueError(f"Unsupported mime_type '{normalized}'. Allowed: {allowed}")
        return normalized


class VisionAnalyzeRequest(ImageUpload):
    mode: VisionMode = "auto"
    prompt: str | None = Field(default=None, max_length=1000)
    conversation_id: str | None = Field(default=None, max_length=64)
    # Chosen by the app, so that it can stop the reply at any time.
    message_id: UUID | None = None
    create_proposals: bool = True


class VisionExtractedItem(BaseModel):
    action_type: VisionActionType
    payload: dict[str, Any]


class VisionMoney(BaseModel):
    """Money that a picture shows. A transfer stays between the user's own wallets."""

    direction: Literal["expense", "income", "transfer"]
    amount: float = Field(gt=0, allow_inf_nan=False)
    currency: str = Field(default="IDR", max_length=8)
    party: str | None = Field(default=None, max_length=200)
    # Date and time as the picture says them, without a time zone.
    occurred_at: datetime | None = None


class VisionAnalyzeResponse(BaseModel):
    mode: VisionMode
    detected_kind: VisionDetectedKind
    summary: str
    extracted_text: str = ""
    extracted_items: list[VisionExtractedItem] = Field(default_factory=list)
    proposals: list[ActionProposalOut] = Field(default_factory=list)
    money: VisionMoney | None = None
    # The photo and its answer in the conversation. The photo itself is not stored.
    user_message_id: str | None = None
    assistant_message_id: str | None = None
    provider: str = ""
    model_name: str = ""
