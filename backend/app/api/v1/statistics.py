from fastapi import APIRouter

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.statistics import StatisticsOut, StatisticsPeriod
from app.services.statistics import get_statistics

router = APIRouter(prefix="/statistics", tags=["statistics"])


@router.get("", response_model=StatisticsOut)
async def read_statistics(
    current_user: CurrentUserDep, db: DbSessionDep, period: StatisticsPeriod = "month"
) -> StatisticsOut:
    return await get_statistics(db, current_user.id, period)
