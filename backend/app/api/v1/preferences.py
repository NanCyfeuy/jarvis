from fastapi import APIRouter

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.preference import UserPreferenceOut, UserPreferenceUpdate
from app.services.preference import get_user_preferences, update_user_preferences

router = APIRouter(prefix="/preferences", tags=["preferences"])


@router.get("", response_model=UserPreferenceOut)
async def get_preferences(
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> UserPreferenceOut:
    return await get_user_preferences(db, current_user.id)


@router.patch("", response_model=UserPreferenceOut)
async def patch_preferences(
    req: UserPreferenceUpdate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> UserPreferenceOut:
    return await update_user_preferences(db, current_user.id, req)
