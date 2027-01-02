from collections.abc import AsyncGenerator
from typing import Any
from urllib.parse import parse_qsl, urlencode, urlsplit, urlunsplit

from sqlalchemy import event
from sqlalchemy.ext.asyncio import (
    AsyncEngine,
    AsyncSession,
    async_sessionmaker,
    create_async_engine,
)
from sqlalchemy.orm import DeclarativeBase

from app.core.config import Settings, get_settings
from app.core.note_lines import without_marks, without_photo_lines


class Base(DeclarativeBase):
    pass


def normalize_async_database_url(url: str) -> tuple[str, dict[str, Any]]:
    raw = url.strip()
    lower = raw.lower()
    if lower.startswith("sqlite"):
        return raw, {"check_same_thread": False}

    normalized = raw
    if lower.startswith("postgres://"):
        normalized = "postgresql+asyncpg://" + raw[len("postgres://") :]
    elif lower.startswith("postgresql://"):
        normalized = "postgresql+asyncpg://" + raw[len("postgresql://") :]

    if normalized.lower().startswith("postgresql+asyncpg://"):
        parts = urlsplit(normalized)
        sslmode: str | None = None
        pgbouncer: str | None = None
        kept_params: list[tuple[str, str]] = []
        for key, value in parse_qsl(parts.query, keep_blank_values=True):
            key_lower = key.lower()
            if key_lower == "sslmode":
                sslmode = value
            elif key_lower == "pgbouncer":
                pgbouncer = value
            elif key_lower == "channel_binding":
                continue
            else:
                kept_params.append((key, value))

        connect_args: dict[str, Any] = {}
        if sslmode is not None and sslmode.strip().lower() != "disable":
            connect_args["ssl"] = "require"
        if pgbouncer is not None and pgbouncer.strip().lower() in ("true", "1", "yes", "on"):
            connect_args["statement_cache_size"] = 0

        clean_query = urlencode(kept_params, doseq=True)
        clean_url = urlunsplit(
            (parts.scheme, parts.netloc, parts.path, clean_query, parts.fragment)
        )
        return clean_url, connect_args

    return normalized, {}


def _lower(value: object) -> object:
    return value.lower() if isinstance(value, str) else value


def build_engine(settings: Settings | None = None, *, create_dir: bool = True) -> AsyncEngine:
    cfg = settings or get_settings()
    if create_dir:
        cfg.ensure_sqlite_dir()
    clean_url, connect_args = normalize_async_database_url(cfg.database_url)
    engine = create_async_engine(
        clean_url,
        echo=False,
        connect_args=connect_args,
        pool_pre_ping=(cfg.db_dialect == "postgresql"),
    )

    if cfg.db_dialect == "sqlite":

        @event.listens_for(engine.sync_engine, "connect")
        def _set_sqlite_pragma(dbapi_connection: object, _connection_record: object) -> None:
            cursor = dbapi_connection.cursor()  # type: ignore[attr-defined]
            cursor.execute("PRAGMA foreign_keys=ON")
            cursor.close()
            # The one of SQLite changes only A to Z, so a search would miss "É" for "é".
            dbapi_connection.create_function(  # type: ignore[attr-defined]
                "lower", 1, _lower, deterministic=True
            )
            dbapi_connection.create_function(  # type: ignore[attr-defined]
                "without_photo_lines", 1, without_photo_lines, deterministic=True
            )
            dbapi_connection.create_function(  # type: ignore[attr-defined]
                "without_marks", 1, without_marks, deterministic=True
            )

    return engine


def build_session_factory(engine: AsyncEngine) -> async_sessionmaker[AsyncSession]:
    return async_sessionmaker(engine, expire_on_commit=False, class_=AsyncSession)


engine = build_engine(create_dir=False)
async_session_factory = build_session_factory(engine)


async def get_db_session() -> AsyncGenerator[AsyncSession, None]:
    async with async_session_factory() as session:
        yield session
