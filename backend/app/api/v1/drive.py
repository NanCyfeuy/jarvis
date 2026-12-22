from fastapi import APIRouter, Query

from app.api.deps import CurrentUserDep, DbSessionDep, SettingsDep
from app.schemas.knowledge import DriveFileContentResponse, DriveFileListResponse
from app.services.drive import read_drive_file_text, search_drive_files

router = APIRouter(prefix="/drive", tags=["drive"])


@router.get("/files", response_model=DriveFileListResponse)
async def get_drive_files(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
    q: str = Query(default="", max_length=500),
    max_results: int = Query(default=10, ge=1, le=50),
    mime_type: str | None = Query(default=None, max_length=200),
) -> DriveFileListResponse:
    return await search_drive_files(
        db,
        current_user.id,
        settings,
        query=q,
        max_results=max_results,
        mime_type=mime_type,
    )


@router.get("/files/{file_id}", response_model=DriveFileContentResponse)
async def get_drive_file_detail(
    file_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> DriveFileContentResponse:
    return await read_drive_file_text(db, current_user.id, settings, file_id)
