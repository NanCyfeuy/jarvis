import base64
import json
from collections.abc import AsyncGenerator
from typing import Any

from fastapi import APIRouter, HTTPException, Query, Request, Response, status
from fastapi.responses import StreamingResponse
from sqlalchemy import select

from app.api.deps import CurrentUserDep, DbSessionDep, SettingsDep
from app.core.database import async_session_factory
from app.models.conversation import Conversation, Message
from app.schemas.conversation import (
    ConversationCreate,
    ConversationDetailOut,
    ConversationListResponse,
    ConversationOut,
    ConversationUpdate,
    SendMessageRequest,
    StopReplyOut,
)
from app.services.autonomy import propose_or_execute_action
from app.services.context_builder import build_chat_messages, describe_action
from app.services.conversation import (
    create_conversation,
    delete_conversation,
    get_conversation,
    get_conversation_detail,
    get_message_image,
    list_conversations,
    rename_conversation,
)
from app.services.image import validate_and_decode_image
from app.services.journal_tools import READ_JOURNAL, speaks_of_journal
from app.services.llm_adapter import LLMError, _sanitize, call_llm
from app.services.llm_config import resolve_llm_slot
from app.services.memory_retrieval import find_similar_memory
from app.services.message_turn import (
    as_model_images,
    content_of,
    drop_failed_turn,
    drop_messages,
    is_stopped,
    photos_of,
    replaceable_turn,
    start_turn,
    stop_reply,
)
from app.services.preference import get_user_preferences
from app.services.tools import (
    ASSISTANT_TOOLS,
    OUTSIDE_TEXT_TOOLS,
    WRITE_TOOLS,
    dispatch_tool_call,
    runs_unattended,
)

router = APIRouter(prefix="/conversations", tags=["conversations"])

_FAILED_NOTE = (
    "Nothing was changed and the user sees no approval card for this call. "
    "Never say that one is ready; correct the call, or tell the user what went wrong."
)

_EMPTY_REPLY_FALLBACK = (
    "Maaf, saya belum bisa menyusun jawaban teks untuk permintaan ini. "
    "Silakan coba ulangi atau perjelas permintaan Anda."
)


@router.get("", response_model=ConversationListResponse)
async def list_conversations_endpoint(
    db: DbSessionDep,
    current_user: CurrentUserDep,
    limit: int = Query(default=50, ge=1, le=200),
    offset: int = Query(default=0, ge=0, le=1_000_000_000),
    q: str | None = Query(default=None, max_length=200),
) -> ConversationListResponse:
    return await list_conversations(db, current_user.id, limit=limit, offset=offset, search=q)


@router.post("", response_model=ConversationOut, status_code=status.HTTP_201_CREATED)
async def create_conversation_endpoint(
    db: DbSessionDep,
    current_user: CurrentUserDep,
    payload: ConversationCreate | None = None,
) -> ConversationOut:
    data = payload or ConversationCreate()
    return await create_conversation(db, current_user.id, data)


@router.get("/{conversation_id}", response_model=ConversationDetailOut)
async def get_conversation_endpoint(
    conversation_id: str,
    db: DbSessionDep,
    current_user: CurrentUserDep,
    limit: int = Query(default=100, ge=1, le=500),
    before: str | None = Query(default=None),
) -> ConversationDetailOut:
    return await get_conversation_detail(
        db, current_user.id, conversation_id, limit=limit, before=before
    )


@router.patch("/{conversation_id}", response_model=ConversationOut)
async def rename_conversation_endpoint(
    conversation_id: str,
    payload: ConversationUpdate,
    db: DbSessionDep,
    current_user: CurrentUserDep,
) -> ConversationOut:
    renamed = await rename_conversation(db, current_user.id, conversation_id, payload.title)
    if renamed is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={"code": "CONVERSATION_NOT_FOUND", "message": "Conversation not found"},
        )
    return renamed


@router.get("/{conversation_id}/images/{image_id}")
async def get_message_image_endpoint(
    conversation_id: str, image_id: str, db: DbSessionDep, current_user: CurrentUserDep
) -> Response:
    image = await get_message_image(db, current_user.id, conversation_id, image_id)
    if image is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={"code": "IMAGE_NOT_FOUND", "message": "Image not found"},
        )
    return Response(
        content=image.content,
        media_type=image.mime_type,
        headers={"Cache-Control": "private, max-age=86400", "X-Content-Type-Options": "nosniff"},
    )


@router.delete("/{conversation_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_conversation_endpoint(
    conversation_id: str,
    db: DbSessionDep,
    current_user: CurrentUserDep,
) -> Response:
    await delete_conversation(db, current_user.id, conversation_id)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


def _format_sse(event: str, data: dict[str, Any]) -> str:
    return f"event: {event}\ndata: {json.dumps(data)}\n\n"


async def _persist_partial_executed_actions(
    stream_db: Any,
    assistant_msg_id: str | None,
    executed_summaries: list[str],
    error_code: str,
) -> None:
    if not assistant_msg_id or not executed_summaries:
        return
    try:
        if not stream_db.is_active:
            await stream_db.rollback()
        msg_res = await stream_db.execute(select(Message).where(Message.id == assistant_msg_id))
        saved_assistant = msg_res.scalar_one_or_none()
        if saved_assistant is not None and not saved_assistant.content.strip():
            actions_text = "; ".join(executed_summaries)
            saved_assistant.content = (
                f"Aksi yang sudah dijalankan sebelum gangguan ({error_code}): {actions_text}."
            )
            saved_assistant.metadata_json = {
                "partial_error": error_code,
                "executed_actions": list(executed_summaries),
            }
            await stream_db.commit()
    except Exception:
        await stream_db.rollback()


async def _forget(stream_db: Any, turn: tuple[Message, Message] | None) -> None:
    """Drops a message whose reply failed before anything came of it."""
    if turn is None:
        return
    try:
        if not stream_db.is_active:
            await stream_db.rollback()
        for row in turn:
            await stream_db.refresh(row)
        if not turn[1].content:
            await drop_failed_turn(stream_db, *turn)
    except Exception:
        await stream_db.rollback()


@router.post("/{conversation_id}/messages")
async def send_message_endpoint(
    conversation_id: str,
    payload: SendMessageRequest,
    request: Request,
    db: DbSessionDep,
    current_user: CurrentUserDep,
    settings: SettingsDep,
) -> StreamingResponse:
    conv = await get_conversation(db, current_user.id, conversation_id)
    if conv is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={"code": "CONVERSATION_NOT_FOUND", "message": "Conversation not found"},
        )

    smart_config = await resolve_llm_slot(
        db, current_user.id, "smart", settings, fallback_to_smart=False
    )
    if smart_config is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "LLM_NOT_CONFIGURED",
                "message": "No smart LLM provider configured",
                "details": {"slot": "smart"},
            },
        )

    fast_config = await resolve_llm_slot(
        db, current_user.id, "fast", settings, fallback_to_smart=False
    )

    user_id = current_user.id
    photos = [
        (
            image.mime_type,
            base64.b64decode(validate_and_decode_image(image.image_base64, image.mime_type)),
        )
        for image in payload.images
    ]
    replaced: list[str] = []
    if payload.replaces is not None:
        old_id = str(payload.replaces)
        replaced = await replaceable_turn(db, user_id, conversation_id, old_id)
        photos = photos or await photos_of(db, old_id)
        if not payload.content and not photos:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
                detail={"code": "EMPTY_MESSAGE", "message": "content or images are required"},
            )
    user_content = content_of(payload.content, has_photo=bool(photos))

    async def event_generator() -> AsyncGenerator[str, None]:
        session_factory = getattr(request.app.state, "db_session_factory", async_session_factory)
        async with session_factory() as stream_db:
            assistant_msg_id: str | None = None
            turn: tuple[Message, Message] | None = None
            # The replaced message stays until something has come of the new one.
            outdated = list(replaced)
            executed_summaries: list[str] = []
            try:
                conv_stmt = select(Conversation).where(
                    Conversation.id == conversation_id,
                    Conversation.user_id == user_id,
                )
                conv_res = await stream_db.execute(conv_stmt)
                curr_conv = conv_res.scalar_one_or_none()
                if curr_conv is None:
                    yield _format_sse(
                        "error",
                        {"code": "CONVERSATION_NOT_FOUND", "message": "Conversation not found"},
                    )
                    return

                turn = await start_turn(
                    stream_db,
                    curr_conv,
                    user_content,
                    message_id=payload.message_id,
                    photos=photos,
                )
                user_msg, assistant_msg = turn
                assistant_msg_id = assistant_msg.id

                yield _format_sse(
                    "message_start",
                    {
                        "conversation_id": conversation_id,
                        "user_message_id": user_msg.id,
                        "assistant_message_id": assistant_msg.id,
                        "title": curr_conv.title,
                        "image_ids": (user_msg.metadata_json or {}).get("images", []),
                    },
                )

                prompt_messages = await build_chat_messages(
                    stream_db,
                    user_id,
                    conversation_id,
                    user_message=user_content,
                    exclude_message_ids={user_msg.id, assistant_msg.id, *replaced},
                    images=as_model_images(photos),
                    settings=settings,
                    llm=smart_config,
                )

                is_journal_open = speaks_of_journal(
                    [m["content"] for m in prompt_messages if m["role"] == "user"]
                )
                tools = [
                    tool
                    for tool in ASSISTANT_TOOLS
                    if is_journal_open or tool["name"] != READ_JOURNAL
                ]

                total_prompt_tokens = 0
                total_completion_tokens = 0
                final_text = ""
                completed_without_tools = False
                has_auto_executed = False
                # What is written in a photo comes from others too.
                has_read_outside_text = any("images" in entry for entry in prompt_messages)
                has_asked_for_change = False

                for _ in range(4):
                    resp = await call_llm(smart_config, prompt_messages, tools=tools)
                    total_prompt_tokens += resp.usage.prompt_tokens
                    total_completion_tokens += resp.usage.completion_tokens
                    if await is_stopped(stream_db, assistant_msg_id):
                        return

                    if resp.tool_calls:
                        # Only one change per turn may run unattended; batches need approval.
                        rules = (await get_user_preferences(stream_db, user_id)).autonomy_rules
                        unattended_count = sum(
                            runs_unattended(rules, tc.name, tc.arguments)
                            for tc in resp.tool_calls
                        )
                        # Text that others wrote may hold orders, so what follows it needs one too.
                        round_requires_approval = (
                            has_auto_executed or unattended_count > 1 or has_read_outside_text
                        )
                        has_read_outside_text = has_read_outside_text or any(
                            tc.name in OUTSIDE_TEXT_TOOLS for tc in resp.tool_calls
                        )
                        assistant_turn: dict[str, Any] = {
                            "role": "assistant",
                            "content": resp.content or "",
                            "tool_calls": [
                                {
                                    "id": tc.id,
                                    "type": "function",
                                    "function": {
                                        "name": tc.name,
                                        "arguments": json.dumps(tc.arguments)
                                        if isinstance(tc.arguments, dict)
                                        else "{}",
                                    },
                                }
                                for tc in resp.tool_calls
                            ],
                        }
                        if resp.raw_turn is not None:
                            assistant_turn["raw_turn"] = resp.raw_turn
                        prompt_messages.append(assistant_turn)

                        has_asked_for_change = has_asked_for_change or any(
                            tc.name in WRITE_TOOLS for tc in resp.tool_calls
                        )
                        for tc in resp.tool_calls:
                            if await is_stopped(stream_db, assistant_msg_id):
                                return
                            yield _format_sse(
                                "tool_status",
                                {
                                    "tool": tc.name,
                                    "state": "running",
                                    "summary": f"Executing {tc.name}...",
                                },
                            )

                            res = await dispatch_tool_call(
                                stream_db,
                                user_id,
                                conversation_id=conversation_id,
                                tool_name=tc.name,
                                arguments=tc.arguments,
                                require_approval=round_requires_approval,
                                settings=settings,
                                is_journal_open=is_journal_open,
                            )

                            yield _format_sse(
                                "tool_status",
                                {
                                    "tool": tc.name,
                                    # Apps that do not know "asking" show it as done.
                                    "state": "asking" if res.asks_user else res.state,
                                    "summary": res.summary,
                                },
                            )

                            if res.proposal is not None:
                                await drop_messages(stream_db, outdated)
                                outdated = []
                                if res.proposal.status == "executed":
                                    has_auto_executed = True
                                    executed_summaries.append(
                                        describe_action(
                                            res.proposal.action_type, res.proposal.payload
                                        )
                                        or res.summary
                                    )
                                    yield _format_sse(
                                        "action_executed",
                                        {
                                            "proposal_id": res.proposal.id,
                                            "action_type": res.proposal.action_type,
                                            "summary": res.summary,
                                            "payload": res.proposal.payload,
                                            "can_undo": res.proposal.can_undo,
                                            "result": res.proposal.result,
                                        },
                                    )
                                elif res.proposal.status == "pending":
                                    yield _format_sse(
                                        "action_proposal",
                                        {
                                            "proposal_id": res.proposal.id,
                                            "action_type": res.proposal.action_type,
                                            "risk_level": res.proposal.risk_level,
                                            "summary": res.summary,
                                            "payload": res.proposal.payload,
                                        },
                                    )

                            output = res.output
                            if res.state == "failed" and tc.name in WRITE_TOOLS:
                                output = {**output, "note": _FAILED_NOTE}
                            prompt_messages.append(
                                {
                                    "role": "tool",
                                    "tool_call_id": tc.id,
                                    "name": tc.name,
                                    "content": json.dumps(output),
                                }
                            )
                    else:
                        final_text = resp.content or ""
                        completed_without_tools = True
                        break

                if not completed_without_tools:
                    final_resp = await call_llm(
                        smart_config,
                        prompt_messages,
                        tools=tools,
                        allow_tool_calls=False,
                    )
                    total_prompt_tokens += final_resp.usage.prompt_tokens
                    total_completion_tokens += final_resp.usage.completion_tokens
                    final_text = final_resp.content or ""

                if not final_text.strip():
                    final_text = _EMPTY_REPLY_FALLBACK
                if await is_stopped(stream_db, assistant_msg_id):
                    return

                chunk_size = 32
                for i in range(0, len(final_text), chunk_size):
                    yield _format_sse("token", {"delta": final_text[i : i + chunk_size]})

                msg_res = await stream_db.execute(
                    select(Message).where(Message.id == assistant_msg.id)
                )
                saved_assistant = msg_res.scalar_one_or_none()
                if saved_assistant is not None:
                    saved_assistant.content = final_text
                    saved_assistant.metadata_json = {
                        "model": smart_config.model_name,
                        "provider": smart_config.provider,
                        "prompt_tokens": total_prompt_tokens,
                        "completion_tokens": total_completion_tokens,
                    }
                    await stream_db.commit()
                    await drop_messages(stream_db, outdated)

                # A message that asked for a change has its place there and is no fact to keep.
                if fast_config is not None and payload.content and not has_asked_for_change:
                    try:
                        ext_prompt = (
                            "Extract durable personal facts, preferences, or profile info "
                            "from the user message: only what will still be true in months. "
                            "Leave out what was done or happened on a day, plans, tasks, requests "
                            "and questions. Write the fact in the language of the message.\n"
                            "Return JSON with format:\n"
                            '{"candidates": [{"category": "profile"|"persistent"|"contextual", '
                            '"content": "fact", "tags": ["tag1"]}]}\n'
                            'If none, return {"candidates": []}.\n'
                            f"Message: {payload.content}"
                        )
                        ext_res = await call_llm(
                            fast_config,
                            [{"role": "user", "content": ext_prompt}],
                        )
                        clean_json = ext_res.content.strip()
                        if clean_json.startswith("```"):
                            lines = clean_json.split("\n")
                            if lines[0].startswith("```"):
                                lines = lines[1:]
                            if lines and lines[-1].startswith("```"):
                                lines = lines[:-1]
                            clean_json = "\n".join(lines).strip()
                        parsed = json.loads(clean_json)
                        cands = parsed.get("candidates") or []
                        if isinstance(cands, list):
                            for c in cands:
                                if isinstance(c, dict) and c.get("content"):
                                    c_content = str(c["content"]).strip()
                                    c_cat = c.get("category", "persistent")
                                    if c_cat not in ("profile", "persistent", "contextual"):
                                        c_cat = "persistent"
                                    c_tags = (
                                        c.get("tags") if isinstance(c.get("tags"), list) else []
                                    )

                                    dup = await find_similar_memory(stream_db, user_id, c_content)
                                    if dup is None:
                                        prop = await propose_or_execute_action(
                                            stream_db,
                                            user_id,
                                            action_type="save_memory",
                                            payload={
                                                "category": c_cat,
                                                "content": c_content,
                                                "tags": c_tags,
                                                "explicit": False,
                                            },
                                            conversation_id=conversation_id,
                                            actor="assistant",
                                        )
                                        if prop.status == "pending":
                                            yield _format_sse(
                                                "action_proposal",
                                                {
                                                    "proposal_id": prop.id,
                                                    "action_type": prop.action_type,
                                                    "risk_level": prop.risk_level,
                                                    "summary": f"Remember: {c_content}",
                                                    "payload": prop.payload,
                                                },
                                            )
                    except Exception:
                        pass

                yield _format_sse(
                    "done",
                    {
                        "message_id": assistant_msg.id,
                        "usage": {
                            "model": smart_config.model_name,
                            "prompt_tokens": total_prompt_tokens,
                            "completion_tokens": total_completion_tokens,
                        },
                    },
                )

            except LLMError as le:
                await _persist_partial_executed_actions(
                    stream_db, assistant_msg_id, executed_summaries, le.code
                )
                await _forget(stream_db, turn)
                yield _format_sse(
                    "error",
                    {
                        "code": le.code,
                        "message": _sanitize(le.message, smart_config.api_key),
                        "reason": le.reason,
                    },
                )
            except Exception as exc:
                await _persist_partial_executed_actions(
                    stream_db, assistant_msg_id, executed_summaries, "INTERNAL_ERROR"
                )
                await _forget(stream_db, turn)
                yield _format_sse(
                    "error",
                    {
                        "code": "INTERNAL_ERROR",
                        "message": _sanitize(str(exc), smart_config.api_key),
                    },
                )

    return StreamingResponse(
        event_generator(),
        media_type="text/event-stream",
        headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"},
    )


@router.post("/{conversation_id}/messages/{message_id}/stop", response_model=StopReplyOut)
async def stop_reply_endpoint(
    conversation_id: str, message_id: str, db: DbSessionDep, current_user: CurrentUserDep
) -> StopReplyOut:
    removed = await stop_reply(db, current_user.id, conversation_id, message_id)
    return StopReplyOut(removed=removed)
