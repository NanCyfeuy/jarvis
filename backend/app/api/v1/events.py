from fastapi import APIRouter, status

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.event import EventFields, EventOut, EventUpdate
from app.services.events import create_event, delete_event, get_event, update_event

router = APIRouter(prefix="/events", tags=["calendar"])


@router.post("", response_model=EventOut, status_code=status.HTTP_201_CREATED)
async def post_event(req: EventFields, current_user: CurrentUserDep, db: DbSessionDep) -> EventOut:
    event = await create_event(db, current_user.id, req)
    return await get_event(db, current_user.id, event.id)


@router.get("/{event_id}", response_model=EventOut)
async def get_event_by_id(
    event_id: str, current_user: CurrentUserDep, db: DbSessionDep
) -> EventOut:
    return await get_event(db, current_user.id, event_id)


@router.patch("/{event_id}", response_model=EventOut)
async def patch_event(
    event_id: str, req: EventUpdate, current_user: CurrentUserDep, db: DbSessionDep
) -> EventOut:
    await update_event(db, current_user.id, event_id, req)
    return await get_event(db, current_user.id, event_id)


@router.delete("/{event_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_event_by_id(
    event_id: str, current_user: CurrentUserDep, db: DbSessionDep
) -> None:
    await delete_event(db, current_user.id, event_id)
