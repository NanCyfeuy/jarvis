from fastapi import APIRouter

from app.api.v1.auth import router as auth_router
from app.api.v1.llm_configs import router as llm_configs_router

api_v1_router = APIRouter(prefix="/api/v1", tags=["v1"])


@api_v1_router.get("/info")
async def api_info() -> dict[str, str]:
    return {
        "api": "v1",
        "service": "jarvis-backend",
    }


api_v1_router.include_router(auth_router)
api_v1_router.include_router(llm_configs_router)

