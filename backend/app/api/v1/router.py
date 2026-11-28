from fastapi import APIRouter

api_v1_router = APIRouter(prefix="/api/v1", tags=["v1"])


@api_v1_router.get("/info")
async def api_info() -> dict[str, str]:
    return {
        "api": "v1",
        "service": "jarvis-backend",
    }
