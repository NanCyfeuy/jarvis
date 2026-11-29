from fastapi import HTTPException, status
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.conversation import Conversation, Message
from app.schemas.conversation import (
    ConversationCreate,
    ConversationDetailOut,
    ConversationListResponse,
    ConversationOut,
    MessageOut,
)


async def list_conversations(
    db: AsyncSession,
    user_id: str,
    *,
    limit: int = 50,
    offset: int = 0,
) -> ConversationListResponse:
    count_query = (
        select(func.count()).select_from(Conversation).where(Conversation.user_id == user_id)
    )
    total = (await db.execute(count_query)).scalar_one()

    query = (
        select(Conversation)
        .where(Conversation.user_id == user_id)
        .order_by(
            Conversation.last_message_at.desc().nulls_last(),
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
    offset: int = 0,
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

    query = (
        select(Message)
        .where(Message.conversation_id == conversation_id, Message.user_id == user_id)
        .order_by(Message.created_at.asc(), Message.id.asc())
        .offset(offset)
        .limit(limit)
    )
    res = await db.execute(query)
    messages = list(res.scalars().all())

    conv_out = ConversationOut.model_validate(conv)
    return ConversationDetailOut(
        id=conv_out.id,
        user_id=conv_out.user_id,
        title=conv_out.title,
        last_message_at=conv_out.last_message_at,
        created_at=conv_out.created_at,
        updated_at=conv_out.updated_at,
        messages=[MessageOut.model_validate(m) for m in messages],
        total_messages=total_messages,
    )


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
