from fastapi import APIRouter

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.achievement import AchievementsOut
from app.services.achievement import get_achievements

router = APIRouter(prefix="/achievements", tags=["achievements"])


@router.get("", response_model=AchievementsOut)
async def read_achievements(current_user: CurrentUserDep, db: DbSessionDep) -> AchievementsOut:
    return await get_achievements(db, current_user.id)
