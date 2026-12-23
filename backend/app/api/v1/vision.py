from fastapi import APIRouter, HTTPException, Request, status

from app.api.deps import CurrentUserDep, DbSessionDep, SettingsDep
from app.core.rate_limit import SlidingWindowRateLimiter
from app.schemas.vision import VisionAnalyzeRequest, VisionAnalyzeResponse
from app.services.vision import analyze_visual_input

router = APIRouter(prefix="/vision", tags=["vision"])


@router.post("/analyze", response_model=VisionAnalyzeResponse)
async def post_vision_analyze(
    request: Request,
    req: VisionAnalyzeRequest,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> VisionAnalyzeResponse:
    limiter: SlidingWindowRateLimiter | None = getattr(
        request.app.state, "vision_rate_limiter", None
    )
    if limiter is not None and settings.jarvis_vision_rate_limit_per_minute > 0:
        allowed, retry_after = limiter.check_and_record(
            current_user.id,
            limit=settings.jarvis_vision_rate_limit_per_minute,
            window_seconds=60.0,
        )
        if not allowed:
            raise HTTPException(
                status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                detail={
                    "code": "RATE_LIMIT_EXCEEDED",
                    "message": "Vision analysis rate limit exceeded. Please try again later.",
                    "details": {"retry_after": retry_after},
                },
                headers={"Retry-After": str(retry_after)},
            )

    return await analyze_visual_input(db, current_user.id, req, settings)
