from typing import Any, Literal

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
    create_proposals: bool = True


class VisionExtractedItem(BaseModel):
    action_type: VisionActionType
    payload: dict[str, Any]


class VisionAnalyzeResponse(BaseModel):
    mode: VisionMode
    detected_kind: VisionDetectedKind
    summary: str
    extracted_text: str = ""
    extracted_items: list[VisionExtractedItem] = Field(default_factory=list)
    proposals: list[ActionProposalOut] = Field(default_factory=list)
    provider: str = ""
    model_name: str = ""
