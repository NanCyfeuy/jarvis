import asyncio
import logging
from collections.abc import AsyncGenerator
from contextlib import asynccontextmanager, suppress

from fastapi import FastAPI, HTTPException, Request
from fastapi.encoders import jsonable_encoder
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from sqlalchemy.exc import StatementError

from app.api.v1.router import api_v1_router
from app.core.app_key import AppKeyMiddleware
from app.core.config import Settings, get_settings
from app.core.database import build_engine, build_session_factory
from app.core.input_guard import DateOutOfRangeError
from app.core.rate_limit import SlidingWindowRateLimiter
from app.services.routine_scheduler import routine_scheduler_loop

logger = logging.getLogger(__name__)


def create_app(settings: Settings | None = None) -> FastAPI:
    cfg = settings or get_settings()
    cfg.validate_runtime_security()

    db_engine = build_engine(cfg, create_dir=settings is not None)
    db_session_factory = build_session_factory(db_engine)

    @asynccontextmanager
    async def lifespan(_app: FastAPI) -> AsyncGenerator[None, None]:
        cfg.ensure_sqlite_dir()
        stop_event = asyncio.Event()
        scheduler_task: asyncio.Task[None] | None = None
        if cfg.jarvis_routine_scheduler_enabled and cfg.jarvis_env != "test":
            scheduler_task = asyncio.create_task(
                routine_scheduler_loop(
                    db_session_factory,
                    cfg,
                    stop_event,
                    tick_lock=application.state.routine_tick_lock,
                )
            )
        application.state.routine_scheduler_task = scheduler_task
        try:
            yield
        finally:
            stop_event.set()
            if scheduler_task is not None:
                try:
                    await asyncio.wait_for(scheduler_task, timeout=5.0)
                except TimeoutError:
                    scheduler_task.cancel()
                    with suppress(asyncio.CancelledError):
                        await scheduler_task
            await db_engine.dispose()

    application = FastAPI(
        title=cfg.jarvis_app_name,
        version=cfg.jarvis_version,
        lifespan=lifespan,
    )

    application.state.settings = cfg
    application.state.db_engine = db_engine
    application.state.db_session_factory = db_session_factory
    application.state.routine_tick_lock = asyncio.Lock()
    application.state.vision_rate_limiter = SlidingWindowRateLimiter()

    if cfg.jarvis_on_device:
        application.add_middleware(AppKeyMiddleware, app_key=cfg.jarvis_app_key)
    else:
        application.add_middleware(
            CORSMiddleware,
            allow_origins=cfg.cors_origins_list,
            allow_credentials=True,
            allow_methods=["*"],
            allow_headers=["*"],
        )

    @application.exception_handler(HTTPException)
    async def http_exception_handler(_request: Request, exc: HTTPException) -> JSONResponse:
        if isinstance(exc.detail, dict):
            code = str(exc.detail.get("code") or f"HTTP_{exc.status_code}")
            message = str(exc.detail.get("message") or "")
            details = (
                exc.detail.get("details") if isinstance(exc.detail.get("details"), dict) else {}
            )
        else:
            code = f"HTTP_{exc.status_code}"
            message = str(exc.detail)
            details = {}
        return JSONResponse(
            status_code=exc.status_code,
            content={
                "error": {
                    "code": code,
                    "message": message,
                    "details": details,
                }
            },
            headers=exc.headers,
        )

    @application.exception_handler(RequestValidationError)
    async def validation_exception_handler(
        _request: Request, exc: RequestValidationError
    ) -> JSONResponse:
        # Bodies can carry passwords, tokens, and API keys, so input is not echoed back.
        errors = [{k: v for k, v in item.items() if k != "input"} for item in exc.errors()]
        return JSONResponse(
            status_code=422,
            content={
                "error": {
                    "code": "VALIDATION_ERROR",
                    "message": "Invalid request payload",
                    "details": {
                        "errors": jsonable_encoder(errors, custom_encoder={Exception: str})
                    },
                }
            },
        )

    @application.exception_handler(DateOutOfRangeError)
    async def date_range_exception_handler(_request: Request, _exc: Exception) -> JSONResponse:
        return JSONResponse(
            status_code=422,
            content={
                "error": {
                    "code": "DATE_OUT_OF_RANGE",
                    "message": "The date is out of range",
                    "details": {},
                }
            },
        )

    @application.exception_handler(StatementError)
    async def statement_exception_handler(request: Request, exc: StatementError) -> JSONResponse:
        # SQLAlchemy wraps what a column type raises while it converts a value.
        if isinstance(exc.orig, DateOutOfRangeError):
            return await date_range_exception_handler(request, exc.orig)
        return await unhandled_exception_handler(request, exc)

    @application.exception_handler(Exception)
    async def unhandled_exception_handler(_request: Request, exc: Exception) -> JSONResponse:
        logger.exception("Unhandled server error", exc_info=exc)
        return JSONResponse(
            status_code=500,
            content={
                "error": {
                    "code": "INTERNAL_ERROR",
                    "message": "Internal server error",
                    "details": {},
                }
            },
        )

    @application.get("/health", tags=["system"])
    async def health_check() -> dict[str, str]:
        return {
            "status": "ok",
            "version": cfg.jarvis_version,
            "db": cfg.db_dialect,
        }

    application.include_router(api_v1_router)
    return application


app = create_app()
