from fastapi import APIRouter

from app.api.deps import CurrentUserDep, DbSessionDep, SettingsDep
from app.schemas.briefing import DailyBriefingOut, ProactiveInsightsResponse
from app.services.briefing import compute_proactive_insights, get_or_generate_today_briefing

router = APIRouter(prefix="/briefings", tags=["briefings"])


@router.get("/today", response_model=DailyBriefingOut)
async def get_today_briefing(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> DailyBriefingOut:
    return await get_or_generate_today_briefing(
        db,
        current_user.id,
        settings,
        force_refresh=False,
    )


@router.post("/today/refresh", response_model=DailyBriefingOut)
async def refresh_today_briefing(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> DailyBriefingOut:
    return await get_or_generate_today_briefing(
        db,
        current_user.id,
        settings,
        force_refresh=True,
    )


@router.get("/insights", response_model=ProactiveInsightsResponse)
async def get_proactive_insights(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> ProactiveInsightsResponse:
    return await compute_proactive_insights(db, current_user.id, settings=settings)
