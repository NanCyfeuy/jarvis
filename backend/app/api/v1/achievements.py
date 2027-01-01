from fastapi import APIRouter, status

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.achievement import AchievementsOut, OwnGoalCreate, OwnGoalOut, OwnGoalUpdate
from app.services import own_goal as goals
from app.services.achievement import get_achievements

router = APIRouter(prefix="/achievements", tags=["achievements"])


@router.get("", response_model=AchievementsOut)
async def read_achievements(current_user: CurrentUserDep, db: DbSessionDep) -> AchievementsOut:
    return await get_achievements(db, current_user.id)


@router.post("/goals", response_model=OwnGoalOut, status_code=status.HTTP_201_CREATED)
async def create_goal(
    req: OwnGoalCreate, current_user: CurrentUserDep, db: DbSessionDep
) -> OwnGoalOut:
    return await goals.create_goal(db, current_user.id, req)


@router.patch("/goals/{goal_id}", response_model=OwnGoalOut)
async def update_goal(
    goal_id: str, req: OwnGoalUpdate, current_user: CurrentUserDep, db: DbSessionDep
) -> OwnGoalOut:
    return await goals.update_goal(db, current_user.id, goal_id, req)


@router.delete("/goals/{goal_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_goal(goal_id: str, current_user: CurrentUserDep, db: DbSessionDep) -> None:
    await goals.delete_goal(db, current_user.id, goal_id)
