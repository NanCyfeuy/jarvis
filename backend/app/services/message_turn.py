"""A message of the user with the reply to it, which the user can stop."""

import base64
from datetime import UTC, datetime, timedelta
from uuid import UUID

from sqlalchemy import delete, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.autonomy import ActionProposal
from app.models.base import generate_uuid
from app.models.conversation import Conversation, Message, MessageImage
from app.services.preference import get_user_preferences
from app.services.tool_targets import tool_error

_NEW_TITLE = "New Conversation"
_TITLE_CHARS = 40
_PHOTO = "[Foto]"

# The type and the bytes of a photo.
type Photo = tuple[str, bytes]


def content_of(words: str, *, has_photo: bool) -> str:
    """What is stored for a message, which tells of its photo in words too."""
    return f"{_PHOTO} {words.strip()}".strip() if has_photo else words


async def start_turn(
    db: AsyncSession,
    conversation: Conversation,
    content: str,
    *,
    message_id: UUID | None = None,
    has_photo: bool = False,
    photos: list[Photo] | None = None,
) -> tuple[Message, Message]:
    """Stores the message and an empty reply.

    With a `message_id` of its own choice the app can stop the reply before it hears of it.
    """
    now = datetime.now(UTC)
    owner = {"conversation_id": conversation.id, "user_id": conversation.user_id}
    message = Message(**owner, role="user", content=content, created_at=now)
    if message_id is not None:
        if await db.get(Message, str(message_id)) is not None:
            raise tool_error("MESSAGE_EXISTS", "This message was sent already", 409)
        message.id = str(message_id)
    images = [
        MessageImage(
            id=generate_uuid(),
            user_id=conversation.user_id,
            position=position,
            mime_type=mime_type,
            content=data,
        )
        for position, (mime_type, data) in enumerate(photos or [])
    ]
    if images:
        message.metadata_json = {"photo": True, "images": [image.id for image in images]}
    elif has_photo:
        message.metadata_json = {"photo": True}
    db.add(message)
    await db.flush()
    for image in images:
        image.message_id = message.id
        db.add(image)
    reply = Message(
        **owner, role="assistant", content="", created_at=now + timedelta(microseconds=1000)
    )
    db.add(reply)
    conversation.last_message_at = now
    if conversation.title == _NEW_TITLE:
        words = content.removeprefix(_PHOTO).strip() if images or has_photo else content.strip()
        photo_title = "Foto" if images or has_photo else _NEW_TITLE
        conversation.title = words.split("\n")[0][:_TITLE_CHARS] or photo_title
    await db.commit()
    return message, reply


async def photos_of(db: AsyncSession, message_id: str) -> list[Photo]:
    rows = await db.execute(
        select(MessageImage.mime_type, MessageImage.content)
        .where(MessageImage.message_id == message_id)
        .order_by(MessageImage.position)
    )
    return [(mime_type, data) for mime_type, data in rows]


def as_model_images(photos: list[Photo]) -> list[dict[str, str]]:
    return [
        {"mime_type": mime_type, "data_base64": base64.b64encode(data).decode()}
        for mime_type, data in photos
    ]


async def _has_actions(db: AsyncSession, message: Message) -> bool:
    action = await db.scalar(
        select(ActionProposal.id)
        .where(
            ActionProposal.user_id == message.user_id,
            ActionProposal.conversation_id == message.conversation_id,
            ActionProposal.created_at >= message.created_at,
        )
        .limit(1)
    )
    return action is not None


async def replaceable_turn(
    db: AsyncSession, user_id: str, conversation_id: str, message_id: str
) -> list[str]:
    """The IDs of the last message of the user and its reply, which another may replace.

    What was done or proposed must stay to be seen, so such a turn cannot be replaced.
    """
    in_conversation = (Message.conversation_id == conversation_id, Message.user_id == user_id)
    message = await db.scalar(
        select(Message).where(*in_conversation, Message.id == message_id, Message.role == "user")
    )
    if message is None:
        raise tool_error("MESSAGE_NOT_FOUND", "Message not found", 404)
    later = list(
        await db.scalars(
            select(Message).where(*in_conversation, Message.created_at > message.created_at)
        )
    )
    if any(row.role == "user" for row in later) or await _has_actions(db, message):
        raise tool_error("MESSAGE_NOT_REPLACEABLE", "This message can no longer be replaced", 409)
    return [message.id, *(row.id for row in later)]


async def drop_messages(db: AsyncSession, message_ids: list[str]) -> None:
    if message_ids:
        await db.execute(delete(Message).where(Message.id.in_(message_ids)))
        await db.commit()


async def drop_failed_turn(db: AsyncSession, message: Message, reply: Message) -> None:
    """Forgets a message without an answer, which the app hands back to the user."""
    if not await is_stopped(db, reply.id) and not await _has_actions(db, message):
        await drop_turn(db, message, reply)


async def is_stopped(db: AsyncSession, reply_id: str) -> bool:
    """Whether the user stopped the reply while it was being made."""
    row = (await db.execute(select(Message.metadata_json).where(Message.id == reply_id))).first()
    return row is None or bool((row[0] or {}).get("stopped"))


async def drop_turn(db: AsyncSession, message: Message, reply: Message) -> None:
    await db.delete(reply)
    await db.delete(message)
    await db.commit()


async def stop_reply(db: AsyncSession, user_id: str, conversation_id: str, message_id: str) -> bool:
    """Stops the reply to a message. Returns whether the message is gone with it.

    It stays when something was done or proposed already, or when the reply is complete.
    """
    in_conversation = (Message.conversation_id == conversation_id, Message.user_id == user_id)
    message = await db.scalar(
        select(Message).where(*in_conversation, Message.id == message_id, Message.role == "user")
    )
    if message is None:
        raise tool_error("MESSAGE_NOT_FOUND", "Message not found", 404)
    reply = await db.scalar(
        select(Message)
        .where(*in_conversation, Message.created_at > message.created_at)
        .order_by(Message.created_at, Message.id)
        .limit(1)
    )
    if reply is None or reply.role != "assistant" or reply.content:
        return False
    if not await _has_actions(db, message):
        await drop_turn(db, message, reply)
        return True
    language = (await get_user_preferences(db, user_id)).language
    reply.content = "Dihentikan." if language == "id" else "Stopped."
    reply.metadata_json = {"stopped": True}
    await db.commit()
    return False
