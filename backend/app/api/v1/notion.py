from fastapi import APIRouter, Query

from app.api.deps import CurrentUserDep, DbSessionDep, SettingsDep
from app.schemas.knowledge import NotionPageDetailResponse, NotionSearchResponse
from app.services.notion import read_notion_page, search_notion_pages

router = APIRouter(prefix="/notion", tags=["notion"])


@router.get("/pages", response_model=NotionSearchResponse)
async def get_notion_pages(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
    q: str = Query(default="", max_length=500),
    max_results: int = Query(default=10, ge=1, le=50),
) -> NotionSearchResponse:
    return await search_notion_pages(
        db,
        current_user.id,
        settings,
        query=q,
        max_results=max_results,
    )


@router.get("/pages/{page_id}", response_model=NotionPageDetailResponse)
async def get_notion_page_detail(
    page_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> NotionPageDetailResponse:
    return await read_notion_page(db, current_user.id, settings, page_id)
