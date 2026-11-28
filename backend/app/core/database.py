from collections.abc import AsyncGenerator

from sqlalchemy.ext.asyncio import (
    AsyncEngine,
    AsyncSession,
    async_sessionmaker,
    create_async_engine,
)
from sqlalchemy.orm import DeclarativeBase

from app.core.config import Settings, get_settings


class Base(DeclarativeBase):
    pass


def build_engine(settings: Settings | None = None) -> AsyncEngine:
    cfg = settings or get_settings()
    cfg.ensure_sqlite_dir()
    connect_args = {"check_same_thread": False} if cfg.db_dialect == "sqlite" else {}
    return create_async_engine(cfg.database_url, echo=False, connect_args=connect_args)


engine = build_engine()
async_session_factory = async_sessionmaker(engine, expire_on_commit=False, class_=AsyncSession)


async def get_db_session() -> AsyncGenerator[AsyncSession, None]:
    async with async_session_factory() as session:
        yield session
