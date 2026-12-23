from fastapi import APIRouter

from app.api.deps import CurrentUserDep, DbSessionDep, SettingsDep
from app.schemas.vision import VisionAnalyzeRequest, VisionAnalyzeResponse
from app.services.vision import analyze_visual_input

router = APIRouter(prefix="/vision", tags=["vision"])


@router.post("/analyze", response_model=VisionAnalyzeResponse)
async def post_vision_analyze(
    req: VisionAnalyzeRequest,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> VisionAnalyzeResponse:
    return await analyze_visual_input(db, current_user.id, req, settings)
