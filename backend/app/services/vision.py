import base64
import json
import re
from typing import Any

from fastapi import HTTPException, status
from pydantic import ValidationError
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.models.conversation import Conversation, Message
from app.schemas.autonomy import ActionProposalOut
from app.schemas.finance import TransactionCreate
from app.schemas.memory import MemoryCreate
from app.schemas.preference import UserPreferenceOut
from app.schemas.reminder import ReminderCreate
from app.schemas.task import TaskCreate
from app.schemas.vision import (
    VisionAnalyzeRequest,
    VisionAnalyzeResponse,
    VisionDetectedKind,
    VisionExtractedItem,
    VisionMoney,
)
from app.services.autonomy import propose_or_execute_action
from app.services.finance import infer_finance_category
from app.services.image import validate_and_decode_image
from app.services.llm_adapter import LLMError, call_llm
from app.services.llm_config import resolve_llm_slot
from app.services.message_turn import content_of, drop_turn, is_stopped, start_turn
from app.services.persona import introduce, style_sentence
from app.services.preference import get_user_preferences
from app.services.tool_targets import tool_error

_CODE_FENCE_RE = re.compile(r"^```(?:json)?\s*\n?(.*?)\n?```\s*$", re.DOTALL | re.IGNORECASE)
_MAX_EXTRACTED_ITEMS = 5
_VALID_DETECTED_KINDS: frozenset[str] = frozenset({"receipt", "note", "document", "general"})
_ALLOWED_ACTION_TYPES: frozenset[str] = frozenset(
    {"record_transaction", "create_task", "create_reminder", "save_memory"}
)
_VALID_MEMORY_CATEGORIES: frozenset[str] = frozenset({"profile", "persistent", "contextual"})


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


def _parse_money(raw_text: str) -> VisionMoney | None:
    try:
        parsed = json.loads(_strip_json_fence(raw_text))
    except (ValueError, TypeError):
        return None
    money = parsed.get("money") if isinstance(parsed, dict) else None
    if not isinstance(money, dict) or isinstance(money.get("amount"), bool):
        return None
    # A party or a time that cannot be read must not lose the amount.
    for spare in (("party", "occurred_at"), ()):
        try:
            return VisionMoney.model_validate(money)
        except ValidationError:
            money = {key: value for key, value in money.items() if key not in spare}
    return None


def _build_vision_messages(
    req: VisionAnalyzeRequest,
    canonical_b64: str,
    *,
    preferences: UserPreferenceOut,
) -> list[dict[str, Any]]:
    style = style_sentence(preferences)
    system_prompt = (
        f"{introduce(preferences, 'a visual analysis assistant')}\n"
        "Analyze the provided image and return "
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
        'Also add "money" when the image is a receipt or a screenshot of a bank or '
        "e-wallet app that shows one payment, receipt of money, top-up or transfer: "
        '{"direction": "expense"|"income"|"transfer", "amount": number>0, '
        '"currency": "IDR", "party": shop, person or account on the other side, '
        '"occurred_at": date and time as shown, ISO-8601 without time zone}. '
        '"expense" is money paid or sent to somebody else, "income" is money received, '
        '"transfer" is a top-up or transfer between the user\'s own accounts or wallets. '
        'Rupiah amounts use "." for thousands: "Rp50.000" is 50000. Use the total '
        "that moved. For a transfer between own wallets add no record_transaction item. "
        'Leave "money" out when no money moved, such as for a balance or an offer.\n'
        f"User timezone: {preferences.timezone}. Preferred language: {preferences.language}. "
        f"Requested mode: {req.mode}."
        # The other values are read from the image and must stay as they are.
        + (f' For "summary" only: {style}' if style else "")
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

    conv: Conversation | None = None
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
        preferences=pref,
    )

    turn: tuple[Message, Message] | None = None
    if conv is not None:
        content = content_of(req.prompt or "", has_photo=True)
        turn = await start_turn(
            db,
            conv,
            content,
            message_id=req.message_id,
            photos=[(req.mime_type, base64.b64decode(canonical_b64))],
        )
    try:
        llm_resp = await call_llm(llm_cfg, messages, allow_tool_calls=False)
    except LLMError as exc:
        if turn is not None and not await is_stopped(db, turn[1].id):
            await drop_turn(db, *turn)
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

    money = _parse_money(llm_resp.content)
    # Between own wallets nothing is spent or earned.
    if money is not None and money.direction == "transfer":
        extracted_items = [
            item for item in extracted_items if item.action_type != "record_transaction"
        ]

    if turn is not None:
        if await is_stopped(db, turn[1].id):
            raise tool_error("REPLY_STOPPED", "The user stopped this", status.HTTP_409_CONFLICT)
        turn[1].content = summary
        await db.commit()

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
        money=money,
        user_message_id=turn[0].id if turn else None,
        assistant_message_id=turn[1].id if turn else None,
        provider=llm_cfg.provider,
        model_name=llm_cfg.model_name,
    )
