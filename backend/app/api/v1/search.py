from fastapi import APIRouter, Query

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.search import SearchResponse
from app.services.search import search_everything

router = APIRouter(prefix="/search", tags=["search"])


@router.get("", response_model=SearchResponse)
async def get_search(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    q: str = Query(max_length=200),
    limit: int = Query(default=20, ge=1, le=100),
) -> SearchResponse:
    return await search_everything(db, current_user.id, q, limit=limit)
