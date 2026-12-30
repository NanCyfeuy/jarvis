from datetime import date

from fastapi import APIRouter

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.weekly_summary import WeeklySummaryOut
from app.services.weekly_summary import get_weekly_summary

router = APIRouter(prefix="/weekly-summary", tags=["weekly-summary"])


@router.get("", response_model=WeeklySummaryOut)
async def get_summary(
    current_user: CurrentUserDep, db: DbSessionDep, week: date | None = None
) -> WeeklySummaryOut:
    return await get_weekly_summary(db, current_user.id, week)
