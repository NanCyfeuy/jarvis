from fastapi import APIRouter

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.dashboard import DashboardSummaryOut
from app.services.dashboard import get_dashboard_summary

router = APIRouter(prefix="/dashboard", tags=["dashboard"])


@router.get("/summary", response_model=DashboardSummaryOut)
async def get_summary(
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> DashboardSummaryOut:
    return await get_dashboard_summary(db, current_user.id)
