from fastapi import APIRouter, Query, status

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.memory import (
    MemoryCategory,
    MemoryCreate,
    MemoryListResponse,
    MemoryOut,
    MemorySearchResponse,
    MemoryUpdate,
)
from app.services.memory import (
    create_memory,
    delete_memory,
    list_memories,
    search_memories,
    update_memory,
)

router = APIRouter(prefix="/memories", tags=["memories"])


@router.get("", response_model=MemoryListResponse)
async def get_memories(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    category: MemoryCategory | None = None,
    is_active: bool | None = None,
    q: str | None = None,
    limit: int = Query(default=100, ge=1, le=500),
) -> MemoryListResponse:
    return await list_memories(
        db,
        current_user.id,
        category=category,
        is_active=is_active,
        q=q,
        limit=limit,
    )


@router.post("", response_model=MemoryOut, status_code=status.HTTP_201_CREATED)
async def post_memory(
    req: MemoryCreate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> MemoryOut:
    return await create_memory(db, current_user.id, req)


@router.get("/search", response_model=MemorySearchResponse)
async def search_memories_endpoint(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    q: str = Query(..., min_length=1),
    category: MemoryCategory | None = None,
    limit: int = Query(default=10, ge=1, le=50),
) -> MemorySearchResponse:
    return await search_memories(
        db,
        current_user.id,
        q,
        category=category,
        limit=limit,
    )


@router.patch("/{memory_id}", response_model=MemoryOut)
async def patch_memory(
    memory_id: str,
    req: MemoryUpdate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> MemoryOut:
    return await update_memory(db, current_user.id, memory_id, req)


@router.delete("/{memory_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_memory_by_id(
    memory_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> None:
    await delete_memory(db, current_user.id, memory_id)
