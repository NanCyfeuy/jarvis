import atexit
import os
import shutil
import subprocess
import sys
import tempfile
import threading
from pathlib import Path

# Settings also reads the developer's .env. Blank provider/OAuth keys keep the suite from calling
# real external services; they must be set before any test module builds Settings.
for _name in (
    "JARVIS_LLM_SMART_API_KEY",
    "JARVIS_LLM_FAST_API_KEY",
    "GOOGLE_OAUTH_CLIENT_ID",
    "GOOGLE_OAUTH_CLIENT_SECRET",
    "GOOGLE_OAUTH_REDIRECT_URI",
    "NOTION_OAUTH_CLIENT_ID",
    "NOTION_OAUTH_CLIENT_SECRET",
    "NOTION_OAUTH_REDIRECT_URI",
):
    os.environ[_name] = ""

# A PostgreSQL server for the suite, such as postgresql+asyncpg://user:pass@localhost:5432/postgres.
# The user must be allowed to create databases. Without it the suite runs on SQLite.
TEST_POSTGRES_URL = os.environ.get("TEST_POSTGRES_URL", "").strip()

_BACKEND_DIR = Path(__file__).resolve().parents[1]
_ALEMBIC_INI = _BACKEND_DIR / "alembic.ini"
_TEMPLATE_LOCK = threading.Lock()
_TEMPLATE_DB: Path | None = None


def _ensure_template_db() -> Path:
    global _TEMPLATE_DB
    if _TEMPLATE_DB is not None and _TEMPLATE_DB.exists():
        return _TEMPLATE_DB
    with _TEMPLATE_LOCK:
        if _TEMPLATE_DB is not None and _TEMPLATE_DB.exists():
            return _TEMPLATE_DB
        tmp_dir = Path(tempfile.mkdtemp(prefix="jarvis_alembic_template_"))
        atexit.register(shutil.rmtree, tmp_dir, True)
        template_path = tmp_dir / "template.db"
        env = os.environ.copy()
        env["DATABASE_URL"] = f"sqlite+aiosqlite:///{template_path.as_posix()}"
        result = subprocess.run(
            [sys.executable, "-m", "alembic", "-c", str(_ALEMBIC_INI), "upgrade", "head"],
            cwd=str(_BACKEND_DIR),
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
        assert result.returncode == 0, (
            f"alembic template upgrade failed:\n{result.stdout}\n{result.stderr}"
        )
        _TEMPLATE_DB = template_path
        return template_path


def copy_migrated_db(db_path: Path) -> None:
    if TEST_POSTGRES_URL:
        db_path.touch()  # Tests copy the file. The database is made when Settings names it.
    template = _ensure_template_db()
    db_path.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(template, db_path)


if TEST_POSTGRES_URL:
    # The tests name a SQLite file. Here that file name stands for a PostgreSQL database of its
    # own, copied from a migrated template and dropped after the test.
    import asyncio
    import hashlib
    import sqlite3
    from concurrent.futures import ThreadPoolExecutor
    from urllib.parse import urlsplit, urlunsplit

    import asyncpg
    import pytest

    from app.core.config import Settings

    _PG_TEMPLATE = f"jarvis_test_template_{os.getpid()}"
    _pg_databases: set[str] = set()

    def _pg_url(database: str) -> str:
        parts = urlsplit(TEST_POSTGRES_URL)
        return urlunsplit((parts.scheme, parts.netloc, f"/{database}", parts.query, ""))

    def _pg_execute(*statements: str) -> None:
        async def run() -> None:
            admin = await asyncpg.connect(TEST_POSTGRES_URL.replace("+asyncpg", "", 1))
            try:
                for statement in statements:
                    await admin.execute(statement)
            finally:
                await admin.close()

        # The caller may be inside a running event loop.
        with ThreadPoolExecutor(1) as pool:
            pool.submit(asyncio.run, run()).result()

    def _pg_database_for(sqlite_url: str) -> str:
        name = f"jarvis_test_{os.getpid()}_{hashlib.sha1(sqlite_url.encode()).hexdigest()[:16]}"
        if name not in _pg_databases:
            _pg_execute(f'CREATE DATABASE "{name}" TEMPLATE "{_PG_TEMPLATE}"')
            _pg_databases.add(name)
        return _pg_url(name)

    _settings_init = Settings.__init__

    def _init_on_postgres(self: Settings, **values: object) -> None:
        url = values.get("database_url")
        if isinstance(url, str) and url.startswith("sqlite") and ":memory:" not in url:
            values["database_url"] = _pg_database_for(url)
        _settings_init(self, **values)

    def _no_sqlite_file(*_args: object, **_kwargs: object) -> None:
        pytest.skip("reads the SQLite file directly")

    @pytest.fixture(scope="session", autouse=True)
    def _postgres_template():
        _pg_execute(f'CREATE DATABASE "{_PG_TEMPLATE}"')
        try:
            subprocess.run(
                [sys.executable, "-m", "alembic", "-c", str(_ALEMBIC_INI), "upgrade", "head"],
                cwd=str(_BACKEND_DIR),
                env={**os.environ, "DATABASE_URL": _pg_url(_PG_TEMPLATE)},
                check=True,
            )
            yield
        finally:
            _pg_execute(f'DROP DATABASE IF EXISTS "{_PG_TEMPLATE}" WITH (FORCE)')

    @pytest.fixture(autouse=True)
    def _postgres_databases(_postgres_template, monkeypatch):
        monkeypatch.setattr(Settings, "__init__", _init_on_postgres)
        monkeypatch.setattr(sqlite3, "connect", _no_sqlite_file)
        yield
        if _pg_databases:
            _pg_execute(*(f'DROP DATABASE "{name}" WITH (FORCE)' for name in _pg_databases))
            _pg_databases.clear()
