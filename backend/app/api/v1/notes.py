from fastapi import APIRouter, Query, Response, status

from app.api.deps import CurrentUserDep, DbSessionDep, SettingsDep
from app.schemas.note import (
    NoteAiSummary,
    NoteCreate,
    NoteListResponse,
    NoteOut,
    NotePhotoOut,
    NoteUpdate,
)
from app.schemas.vision import ImageUpload
from app.services.note import (
    add_photo,
    create_note,
    delete_note,
    delete_photo,
    get_note,
    list_notes,
    read_photo,
    summarize_note,
    update_note,
)

router = APIRouter(prefix="/notes", tags=["notes"])


@router.get("", response_model=NoteListResponse)
async def get_notes(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    q: str | None = Query(default=None, max_length=200),
    course: str | None = Query(default=None, max_length=100),
    limit: int = Query(default=100, ge=1, le=500),
    offset: int = Query(default=0, ge=0, le=1_000_000_000),
    # True for the archive, false without it. Left out, only a search looks into it.
    archived: bool | None = None,
) -> NoteListResponse:
    return await list_notes(
        db,
        current_user.id,
        q=q,
        course=course,
        limit=limit,
        offset=offset,
        archive=None if archived is None else "only" if archived else "no",
    )


@router.post("", response_model=NoteOut, status_code=status.HTTP_201_CREATED)
async def post_note(req: NoteCreate, current_user: CurrentUserDep, db: DbSessionDep) -> NoteOut:
    return await create_note(db, current_user.id, req)


@router.get("/{note_id}", response_model=NoteOut)
async def get_note_by_id(note_id: str, current_user: CurrentUserDep, db: DbSessionDep) -> NoteOut:
    return await get_note(db, current_user.id, note_id)


@router.patch("/{note_id}", response_model=NoteOut)
async def patch_note(
    note_id: str, req: NoteUpdate, current_user: CurrentUserDep, db: DbSessionDep
) -> NoteOut:
    return await update_note(db, current_user.id, note_id, req)


@router.delete("/{note_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_note_by_id(note_id: str, current_user: CurrentUserDep, db: DbSessionDep) -> None:
    await delete_note(db, current_user.id, note_id)


@router.post("/{note_id}/summary", response_model=NoteAiSummary)
async def post_note_summary(
    note_id: str, current_user: CurrentUserDep, db: DbSessionDep, settings: SettingsDep
) -> NoteAiSummary:
    return await summarize_note(db, current_user.id, note_id, settings)


@router.post(
    "/{note_id}/photos", response_model=NotePhotoOut, status_code=status.HTTP_201_CREATED
)
async def post_note_photo(
    note_id: str, req: ImageUpload, current_user: CurrentUserDep, db: DbSessionDep
) -> NotePhotoOut:
    return await add_photo(db, current_user.id, note_id, req)


@router.get("/{note_id}/photos/{photo_id}", response_class=Response)
async def get_note_photo(
    note_id: str, photo_id: str, current_user: CurrentUserDep, db: DbSessionDep
) -> Response:
    content, mime_type = await read_photo(db, current_user.id, note_id, photo_id)
    return Response(content, media_type=mime_type)


@router.delete("/{note_id}/photos/{photo_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_note_photo(
    note_id: str, photo_id: str, current_user: CurrentUserDep, db: DbSessionDep
) -> None:
    await delete_photo(db, current_user.id, note_id, photo_id)
