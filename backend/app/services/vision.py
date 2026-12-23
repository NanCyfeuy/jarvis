import base64
import binascii
import json
import re
from typing import Any

from fastapi import HTTPException, status
from pydantic import ValidationError
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.models.conversation import Conversation
from app.schemas.autonomy import ActionProposalOut
from app.schemas.finance import TransactionCreate
from app.schemas.memory import MemoryCreate
from app.schemas.reminder import ReminderCreate
from app.schemas.task import TaskCreate
from app.schemas.vision import (
    MAX_IMAGE_BYTES,
    VisionAnalyzeRequest,
    VisionAnalyzeResponse,
    VisionDetectedKind,
    VisionExtractedItem,
)
from app.services.autonomy import propose_or_execute_action
from app.services.finance import infer_finance_category
from app.services.llm_adapter import LLMError, call_llm
from app.services.llm_config import resolve_llm_slot
from app.services.preference import get_user_preferences

_DATA_URI_RE = re.compile(r"^data:([^;,]+);base64,(.*)$", re.DOTALL | re.IGNORECASE)
_CODE_FENCE_RE = re.compile(r"^```(?:json)?\s*\n?(.*?)\n?```\s*$", re.DOTALL | re.IGNORECASE)
_MAX_BASE64_LENGTH = ((MAX_IMAGE_BYTES * 4) // 3) + 16
_MAX_EXTRACTED_ITEMS = 5
_VALID_DETECTED_KINDS: frozenset[str] = frozenset({"receipt", "note", "document", "general"})
_ALLOWED_ACTION_TYPES: frozenset[str] = frozenset(
    {"record_transaction", "create_task", "create_reminder", "save_memory"}
)
_VALID_MEMORY_CATEGORIES: frozenset[str] = frozenset({"profile", "persistent", "contextual"})


def _matches_magic_bytes(raw_bytes: bytes, mime_type: str) -> bool:
    if mime_type == "image/jpeg":
        return raw_bytes.startswith(b"\xff\xd8\xff")
    if mime_type == "image/png":
        return raw_bytes.startswith(b"\x89PNG\r\n\x1a\n")
    if mime_type == "image/webp":
        return len(raw_bytes) >= 12 and raw_bytes[:4] == b"RIFF" and raw_bytes[8:12] == b"WEBP"
    return False


def validate_and_decode_image(image_base64: str, mime_type: str) -> str:
    raw = image_base64.strip()
    if raw.lower().startswith("data:"):
        match = _DATA_URI_RE.match(raw)
        if match is None:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "INVALID_IMAGE_FORMAT",
                    "message": "Invalid data URI format for image_base64",
                    "details": {},
                },
            )
        uri_mime = match.group(1).strip().lower()
        if uri_mime != mime_type:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "INVALID_IMAGE_FORMAT",
                    "message": "Data URI MIME type does not match declared mime_type",
                    "details": {"uri_mime_type": uri_mime, "mime_type": mime_type},
                },
            )
        raw = match.group(2)

    cleaned = re.sub(r"\s+", "", raw)
    if not cleaned:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "EMPTY_IMAGE",
                "message": "Image data is empty",
                "details": {},
            },
        )

    if len(cleaned) > _MAX_BASE64_LENGTH:
        raise HTTPException(
            status_code=status.HTTP_413_CONTENT_TOO_LARGE,
            detail={
                "code": "IMAGE_TOO_LARGE",
                "message": f"Image exceeds maximum allowed size of {MAX_IMAGE_BYTES} bytes",
                "details": {"max_bytes": MAX_IMAGE_BYTES},
            },
        )

    try:
        raw_bytes = base64.b64decode(cleaned, validate=True)
    except (ValueError, binascii.Error) as exc:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "INVALID_IMAGE_BASE64",
                "message": "Invalid base64 image payload",
                "details": {},
            },
        ) from exc

    if len(raw_bytes) == 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "EMPTY_IMAGE",
                "message": "Decoded image is empty",
                "details": {},
            },
        )

    if len(raw_bytes) > MAX_IMAGE_BYTES:
        raise HTTPException(
            status_code=status.HTTP_413_CONTENT_TOO_LARGE,
            detail={
                "code": "IMAGE_TOO_LARGE",
                "message": f"Image exceeds maximum allowed size of {MAX_IMAGE_BYTES} bytes",
                "details": {"max_bytes": MAX_IMAGE_BYTES, "actual_bytes": len(raw_bytes)},
            },
        )

    if not _matches_magic_bytes(raw_bytes, mime_type):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "INVALID_IMAGE_CONTENT",
                "message": "Image bytes do not match declared MIME type",
                "details": {"mime_type": mime_type},
            },
        )

    return base64.b64encode(raw_bytes).decode("ascii")


def _strip_json_fence(raw_text: str) -> str:
    stripped = raw_text.strip()
    match = _CODE_FENCE_RE.match(stripped)
    if match is not None:
        return match.group(1).strip()
    return stripped


def _normalize_memory_category(raw_category: Any) -> str:
    if isinstance(raw_category, str):
        lowered = raw_category.strip().lower()
        if lowered in _VALID_MEMORY_CATEGORIES:
            return lowered
        if lowered in ("preference", "bio", "identity"):
            return "profile"
        if lowered in ("context", "temporary", "session"):
            return "contextual"
    return "persistent"


def _validate_extracted_item(
    action_type: str, raw_payload: dict[str, Any]
) -> VisionExtractedItem | None:
    if action_type not in _ALLOWED_ACTION_TYPES:
        return None

    payload_copy = {k: v for k, v in raw_payload.items() if k != "user_id"}

    try:
        if action_type == "record_transaction":
            tx = TransactionCreate.model_validate(payload_copy)
            clean = tx.model_dump(mode="json", exclude_none=True)
            if not clean.get("category"):
                clean["category"] = infer_finance_category(tx.description, tx.tx_type)
            return VisionExtractedItem(action_type="record_transaction", payload=clean)

        if action_type == "create_task":
            task = TaskCreate.model_validate(payload_copy)
            clean = task.model_dump(mode="json", exclude_none=True)
            return VisionExtractedItem(action_type="create_task", payload=clean)

        if action_type == "create_reminder":
            reminder = ReminderCreate.model_validate(payload_copy)
            clean = reminder.model_dump(mode="json", exclude_none=True)
            return VisionExtractedItem(action_type="create_reminder", payload=clean)

        if action_type == "save_memory":
            mem_input = {k: v for k, v in payload_copy.items() if k != "explicit"}
            mem_input["category"] = _normalize_memory_category(mem_input.get("category"))
            memory = MemoryCreate.model_validate(mem_input)
            clean = memory.model_dump(mode="json", exclude_none=True)
            clean["explicit"] = False
            return VisionExtractedItem(action_type="save_memory", payload=clean)
    except (ValidationError, TypeError, ValueError):
        return None

    return None


def _parse_llm_vision_output(
    raw_text: str,
) -> tuple[VisionDetectedKind, str, str, list[VisionExtractedItem]]:
    cleaned = _strip_json_fence(raw_text)
    try:
        parsed = json.loads(cleaned)
    except (ValueError, TypeError):
        parsed = None

    if not isinstance(parsed, dict):
        fallback_summary = raw_text.strip() or "Image analyzed."
        return "general", fallback_summary, "", []

    raw_kind = parsed.get("detected_kind")
    detected_kind: VisionDetectedKind = (
        raw_kind if isinstance(raw_kind, str) and raw_kind in _VALID_DETECTED_KINDS else "general"
    )  # type: ignore[assignment]

    raw_summary = parsed.get("summary")
    summary = (
        raw_summary.strip()
        if isinstance(raw_summary, str) and raw_summary.strip()
        else "Image analyzed."
    )

    raw_extracted_text = parsed.get("extracted_text")
    extracted_text = raw_extracted_text if isinstance(raw_extracted_text, str) else ""

    extracted_items: list[VisionExtractedItem] = []
    raw_items = parsed.get("items")
    if isinstance(raw_items, list):
        for entry in raw_items:
            if len(extracted_items) >= _MAX_EXTRACTED_ITEMS:
                break
            if not isinstance(entry, dict):
                continue
            action_type = entry.get("action_type")
            payload = entry.get("payload")
            if not isinstance(action_type, str) or not isinstance(payload, dict):
                continue
            validated = _validate_extracted_item(action_type, payload)
            if validated is not None:
                extracted_items.append(validated)

    return detected_kind, summary, extracted_text, extracted_items


def _build_vision_messages(
    req: VisionAnalyzeRequest,
    canonical_b64: str,
    *,
    timezone: str,
    language: str,
) -> list[dict[str, Any]]:
    system_prompt = (
        "You are JARVIS visual analysis assistant. Analyze the provided image and return "
        "STRICT JSON only (no extra prose outside JSON) with keys:\n"
        '- "detected_kind": one of "receipt", "note", "document", "general"\n'
        '- "summary": concise human-readable summary\n'
        '- "extracted_text": verbatim or structured text read from the image\n'
        '- "items": array of up to 5 actionable items, '
        'each {"action_type": ..., "payload": {...}}.\n'
        "Allowed action_type values ONLY:\n"
        '1. "record_transaction": {"tx_type": "expense"|"income", "amount": number>0, '
        '"currency": "IDR", "category": optional string, "description": string, '
        '"occurred_at": optional ISO-8601 datetime, "notes": optional string}\n'
        '2. "create_task": {"title": string, "description": optional string, '
        '"priority": "low"|"medium"|"high"|"urgent", "due_at": optional ISO-8601 datetime, '
        '"project_tag": optional string}\n'
        '3. "create_reminder": {"title": string, "remind_at": ISO-8601 datetime}\n'
        '4. "save_memory": {"category": "profile"|"persistent"|"contextual", '
        '"content": string, "tags": optional list of strings}\n'
        f"User timezone: {timezone}. Preferred language: {language}. Requested mode: {req.mode}."
    )

    user_text = f"Analyze this image in '{req.mode}' mode and extract structured JSON."
    if req.prompt and req.prompt.strip():
        user_text = f"{user_text}\nUser instruction: {req.prompt.strip()}"

    return [
        {"role": "system", "content": system_prompt},
        {
            "role": "user",
            "content": user_text,
            "images": [{"mime_type": req.mime_type, "data_base64": canonical_b64}],
        },
    ]


async def analyze_visual_input(
    db: AsyncSession,
    user_id: str,
    req: VisionAnalyzeRequest,
    settings: Settings,
) -> VisionAnalyzeResponse:
    canonical_b64 = validate_and_decode_image(req.image_base64, req.mime_type)

    if req.conversation_id is not None:
        conv = (
            await db.execute(
                select(Conversation).where(
                    Conversation.id == req.conversation_id,
                    Conversation.user_id == user_id,
                )
            )
        ).scalar_one_or_none()
        if conv is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={
                    "code": "CONVERSATION_NOT_FOUND",
                    "message": "Conversation not found",
                    "details": {},
                },
            )

    llm_cfg = await resolve_llm_slot(db, user_id, "smart", settings)
    if llm_cfg is None:
        llm_cfg = await resolve_llm_slot(db, user_id, "fast", settings)
    if llm_cfg is None:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "code": "LLM_NOT_CONFIGURED",
                "message": "Configure an AI model slot before analyzing images.",
                "details": {},
            },
        )

    pref = await get_user_preferences(db, user_id)
    messages = _build_vision_messages(
        req,
        canonical_b64,
        timezone=pref.timezone,
        language=pref.language,
    )

    try:
        llm_resp = await call_llm(llm_cfg, messages, allow_tool_calls=False)
    except LLMError as exc:
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail={
                "code": exc.code,
                "message": exc.message,
                "details": {},
            },
        ) from exc

    detected_kind, summary, extracted_text, extracted_items = _parse_llm_vision_output(
        llm_resp.content
    )

    proposals: list[ActionProposalOut] = []
    if req.create_proposals:
        for item in extracted_items:
            try:
                proposal = await propose_or_execute_action(
                    db,
                    user_id,
                    action_type=item.action_type,
                    payload=item.payload,
                    conversation_id=req.conversation_id,
                    actor="assistant",
                    require_approval=True,
                )
                proposals.append(proposal)
            except HTTPException as exc:
                if exc.status_code in (status.HTTP_400_BAD_REQUEST, status.HTTP_403_FORBIDDEN):
                    continue
                raise

    return VisionAnalyzeResponse(
        mode=req.mode,
        detected_kind=detected_kind,
        summary=summary,
        extracted_text=extracted_text,
        extracted_items=extracted_items,
        proposals=proposals,
        provider=llm_cfg.provider,
        model_name=llm_cfg.model_name,
    )
