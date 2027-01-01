from datetime import datetime

from fastapi import HTTPException, status
from sqlalchemy import and_, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.conversation import Conversation, Message, MessageImage
from app.schemas.conversation import (
    ConversationCreate,
    ConversationDetailOut,
    ConversationListResponse,
    ConversationOut,
    MessageOut,
)
from app.services.autonomy import list_conversation_actions


async def list_conversations(
    db: AsyncSession,
    user_id: str,
    *,
    limit: int = 50,
    offset: int = 0,
    search: str | None = None,
) -> ConversationListResponse:
    wanted = [Conversation.user_id == user_id]
    if words := (search or "").strip():
        said = select(Message.conversation_id).where(
            Message.user_id == user_id, Message.content.icontains(words, autoescape=True)
        )
        wanted.append(
            or_(
                Conversation.title.icontains(words, autoescape=True), Conversation.id.in_(said)
            )
        )
    count_query = select(func.count()).select_from(Conversation).where(*wanted)
    total = (await db.execute(count_query)).scalar_one()

    query = (
        select(Conversation)
        .where(*wanted)
        .order_by(
            func.coalesce(Conversation.last_message_at, Conversation.created_at).desc(),
            Conversation.created_at.desc(),
            Conversation.id.desc(),
        )
        .offset(offset)
        .limit(limit)
    )
    res = await db.execute(query)
    rows = list(res.scalars().all())
    return ConversationListResponse(
        items=[ConversationOut.model_validate(c) for c in rows],
        total=total,
    )


async def create_conversation(
    db: AsyncSession,
    user_id: str,
    data: ConversationCreate,
) -> ConversationOut:
    title = data.title.strip() if data.title and data.title.strip() else "New Conversation"
    conv = Conversation(user_id=user_id, title=title)
    db.add(conv)
    await db.commit()
    await db.refresh(conv)
    return ConversationOut.model_validate(conv)


async def rename_conversation(
    db: AsyncSession, user_id: str, conversation_id: str, title: str
) -> ConversationOut | None:
    conv = await get_conversation(db, user_id, conversation_id)
    if conv is None:
        return None
    conv.title = title
    await db.commit()
    await db.refresh(conv)
    return ConversationOut.model_validate(conv)


async def get_message_image(
    db: AsyncSession, user_id: str, conversation_id: str, image_id: str
) -> MessageImage | None:
    return await db.scalar(
        select(MessageImage)
        .join(Message, Message.id == MessageImage.message_id)
        .where(
            MessageImage.id == image_id,
            MessageImage.user_id == user_id,
            Message.conversation_id == conversation_id,
        )
    )


async def get_conversation(
    db: AsyncSession,
    user_id: str,
    conversation_id: str,
) -> Conversation | None:
    res = await db.execute(
        select(Conversation).where(
            Conversation.id == conversation_id,
            Conversation.user_id == user_id,
        )
    )
    return res.scalar_one_or_none()


async def get_conversation_detail(
    db: AsyncSession,
    user_id: str,
    conversation_id: str,
    *,
    limit: int = 100,
    before: str | None = None,
) -> ConversationDetailOut:
    conv = await get_conversation(db, user_id, conversation_id)
    if conv is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={"code": "CONVERSATION_NOT_FOUND", "message": "Conversation not found"},
        )

    count_query = (
        select(func.count())
        .select_from(Message)
        .where(Message.conversation_id == conversation_id, Message.user_id == user_id)
    )
    total_messages = (await db.execute(count_query)).scalar_one()

    query = select(Message).where(
        Message.conversation_id == conversation_id, Message.user_id == user_id
    )
    page_end: datetime | None = None
    if before is not None:
        cursor_res = await db.execute(query.where(Message.id == before))
        cursor = cursor_res.scalar_one_or_none()
        if cursor is None:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={"code": "INVALID_CURSOR", "message": "Message cursor not found"},
            )
        page_end = cursor.created_at
        query = query.where(
            or_(
                Message.created_at < cursor.created_at,
                and_(Message.created_at == cursor.created_at, Message.id < cursor.id),
            )
        )

    # One extra row shows whether earlier messages exist.
    res = await db.execute(
        query.order_by(Message.created_at.desc(), Message.id.desc()).limit(limit + 1)
    )
    rows = list(res.scalars().all())
    has_more = len(rows) > limit
    messages = [MessageOut.model_validate(m) for m in rows[:limit][::-1]]
    await _attach_actions(db, user_id, conversation_id, messages, page_end)

    conv_out = ConversationOut.model_validate(conv)
    return ConversationDetailOut(
        id=conv_out.id,
        user_id=conv_out.user_id,
        title=conv_out.title,
        last_message_at=conv_out.last_message_at,
        created_at=conv_out.created_at,
        updated_at=conv_out.updated_at,
        messages=messages,
        total_messages=total_messages,
        has_more=has_more,
    )


async def _attach_actions(
    db: AsyncSession,
    user_id: str,
    conversation_id: str,
    messages: list[MessageOut],
    page_end: datetime | None,
) -> None:
    """Puts every action on the assistant message it came from.

    The message is stored before its actions, so that is the last one before the action.
    """
    replies = [m for m in messages if m.role == "assistant"]
    if not replies:
        return
    actions = await list_conversation_actions(
        db, user_id, conversation_id, since=replies[0].created_at, until=page_end
    )
    index = 0
    for action in actions:
        while index + 1 < len(replies) and replies[index + 1].created_at <= action.created_at:
            index += 1
        replies[index].actions.append(action)


async def delete_conversation(
    db: AsyncSession,
    user_id: str,
    conversation_id: str,
) -> None:
    conv = await get_conversation(db, user_id, conversation_id)
    if conv is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={"code": "CONVERSATION_NOT_FOUND", "message": "Conversation not found"},
        )
    await db.delete(conv)
    await db.commit()
