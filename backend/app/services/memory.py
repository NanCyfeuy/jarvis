from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.memory import Memory
from app.schemas.memory import (
    MemoryCreate,
    MemoryListResponse,
    MemoryOut,
    MemoryUpdate,
)
from app.services.audit import record_audit_log


def _to_memory_out(row: Memory) -> MemoryOut:
    raw_tags = row.tags_json
    tags = [str(t) for t in raw_tags] if isinstance(raw_tags, list) else []
    return MemoryOut(
        id=row.id,
        user_id=row.user_id,
        category=row.category,  # type: ignore[arg-type]
        content=row.content,
        tags=tags,
        is_active=row.is_active,
        source_message_id=row.source_message_id,
        created_at=row.created_at,
        updated_at=row.updated_at,
    )


async def list_memories(
    db: AsyncSession,
    user_id: str,
    *,
    category: str | None = None,
    is_active: bool | None = None,
    q: str | None = None,
    limit: int = 100,
) -> MemoryListResponse:
    query = select(Memory).where(Memory.user_id == user_id)

    if category is not None:
        query = query.where(Memory.category == category)
    if is_active is not None:
        query = query.where(Memory.is_active == is_active)

    query = query.order_by(Memory.updated_at.desc())
    result = await db.execute(query)
    rows = list(result.scalars().all())

    if q is not None and q.strip():
        needle = q.strip().lower()
        filtered: list[Memory] = []
        for row in rows:
            content_match = needle in (row.content or "").lower()
            raw_tags = row.tags_json if isinstance(row.tags_json, list) else []
            tag_match = any(needle in str(t).lower() for t in raw_tags)
            if content_match or tag_match:
                filtered.append(row)
        rows = filtered

    total = len(rows)
    items = [_to_memory_out(row) for row in rows[:limit]]
    return MemoryListResponse(items=items, total=total)


async def create_memory(
    db: AsyncSession,
    user_id: str,
    req: MemoryCreate,
    *,
    record_audit: bool = True,
) -> MemoryOut:
    clean_tags = [t.strip() for t in req.tags if t.strip()]
    memory = Memory(
        user_id=user_id,
        category=req.category,
        content=req.content,
        tags_json=clean_tags,
        is_active=req.is_active,
    )
    db.add(memory)
    await db.flush()
    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="create_memory",
            target_type="memory",
            target_id=memory.id,
            status="success",
            details={"category": memory.category},
            commit=False,
        )
    await db.commit()
    await db.refresh(memory)
    return _to_memory_out(memory)


async def update_memory(
    db: AsyncSession,
    user_id: str,
    memory_id: str,
    req: MemoryUpdate,
    *,
    record_audit: bool = True,
) -> MemoryOut:
    result = await db.execute(
        select(Memory).where(Memory.id == memory_id, Memory.user_id == user_id)
    )
    memory = result.scalar_one_or_none()
    if memory is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "MEMORY_NOT_FOUND",
                "message": "Memory not found",
                "details": {},
            },
        )

    fields_to_set = req.model_fields_set
    if "category" in fields_to_set and req.category is not None:
        memory.category = req.category
    if "content" in fields_to_set and req.content is not None:
        memory.content = req.content
    if "is_active" in fields_to_set and req.is_active is not None:
        memory.is_active = req.is_active
    if "tags" in fields_to_set:
        clean_tags = [t.strip() for t in (req.tags or []) if t.strip()]
        memory.tags_json = clean_tags

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="update_memory",
            target_type="memory",
            target_id=memory_id,
            status="success",
            details={"updated_fields": list(fields_to_set)},
            commit=False,
        )

    await db.commit()
    await db.refresh(memory)
    return _to_memory_out(memory)


async def delete_memory(
    db: AsyncSession,
    user_id: str,
    memory_id: str,
    *,
    record_audit: bool = True,
) -> None:
    result = await db.execute(
        select(Memory).where(Memory.id == memory_id, Memory.user_id == user_id)
    )
    memory = result.scalar_one_or_none()
    if memory is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "MEMORY_NOT_FOUND",
                "message": "Memory not found",
                "details": {},
            },
        )

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="delete_memory",
            target_type="memory",
            target_id=memory_id,
            status="success",
            details={"deleted_memory_id": memory_id},
            commit=False,
        )

    await db.delete(memory)
    await db.commit()
