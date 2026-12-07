import inspect
import os
import subprocess
import sys
from pathlib import Path

import asyncpg
from sqlalchemy.dialects.postgresql.asyncpg import PGDialect_asyncpg
from sqlalchemy.engine.url import make_url

from app.core.config import Settings
from app.core.database import normalize_async_database_url

REPO_ROOT = Path(__file__).resolve().parents[2]
BACKEND_DIR = REPO_ROOT / "backend"


def test_normalize_async_database_url_converts_neon_and_supabase_postgres_urls() -> None:
    neon_url = (
        "postgresql://user:pass@ep-cool-forest-123.us-east-2.aws.neon.tech/neondb"
        "?sslmode=require&channel_binding=require"
    )
    normalized, connect_args = normalize_async_database_url(neon_url)
    assert normalized.startswith("postgresql+asyncpg://user:pass@ep-cool-forest-123.")
    assert "sslmode=" not in normalized
    assert "channel_binding=" not in normalized
    assert connect_args.get("ssl") in ("require", True)

    legacy_url = (
        "postgres://user:pass@db.example.com:5432/jarvis?sslmode=disable&application_name=jarvis"
    )
    normalized_legacy, legacy_args = normalize_async_database_url(legacy_url)
    assert normalized_legacy.startswith("postgresql+asyncpg://user:pass@db.example.com:5432/jarvis")
    assert "sslmode=" not in normalized_legacy
    assert "application_name=jarvis" in normalized_legacy
    assert "ssl" not in legacy_args

    sqlite_url = "sqlite+aiosqlite:///./data/jarvis.db"
    normalized_sqlite, sqlite_args = normalize_async_database_url(sqlite_url)
    assert normalized_sqlite == sqlite_url
    assert sqlite_args == {"check_same_thread": False}


def test_normalize_async_database_url_handles_supabase_pgbouncer_pooler() -> None:
    pooler_url = (
        "postgresql://user:pass@aws-0-ap-southeast-1.pooler.supabase.com:6543/postgres"
        "?pgbouncer=true&sslmode=require"
    )
    normalized, connect_args = normalize_async_database_url(pooler_url)
    assert "pgbouncer=" not in normalized
    assert connect_args.get("ssl") in ("require", True)
    assert connect_args.get("statement_cache_size") == 0

    dialect = PGDialect_asyncpg()
    _, ckwargs = dialect.create_connect_args(make_url(normalized))
    sig = inspect.signature(asyncpg.connect)
    unexpected = [k for k in ckwargs if k not in sig.parameters and k != "dsn"]
    assert unexpected == []


def test_alembic_offline_sql_supports_postgres_scheme() -> None:
    env = os.environ.copy()
    env["DATABASE_URL"] = "postgres://user:pass@ep-test.aws.neon.tech/neondb?sslmode=require"
    result = subprocess.run(
        [
            sys.executable,
            "-m",
            "alembic",
            "-c",
            str(BACKEND_DIR / "alembic.ini"),
            "upgrade",
            "head",
            "--sql",
        ],
        cwd=str(BACKEND_DIR),
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )
    assert result.returncode == 0, f"alembic offline failed:\n{result.stdout}\n{result.stderr}"
    assert "CREATE TABLE users" in result.stdout


def test_settings_db_dialect_recognizes_postgres_scheme() -> None:
    cfg = Settings(database_url="postgres://user:pass@localhost:5432/jarvis")
    assert cfg.db_dialect == "postgresql"


def test_dockerfile_render_blueprint_and_free_deploy_docs_exist() -> None:
    dockerfile_text = (BACKEND_DIR / "Dockerfile").read_text(encoding="utf-8")
    assert "${PORT:-8000}" in dockerfile_text

    render_yaml = REPO_ROOT / "render.yaml"
    assert render_yaml.is_file()
    render_text = render_yaml.read_text(encoding="utf-8")
    assert "backend/Dockerfile" in render_text
    assert "healthCheckPath: /health" in render_text
    assert "JARVIS_JWT_SECRET" in render_text
    assert "JARVIS_ENCRYPTION_KEY" in render_text
    assert "DATABASE_URL" in render_text
    assert "JARVIS_LLM_SMART_API_KEY" in render_text

    deploy_doc = REPO_ROOT / "docs" / "DEPLOY_FREE.md"
    assert deploy_doc.is_file()
    doc_text = deploy_doc.read_text(encoding="utf-8")
    assert "Neon" in doc_text
    assert "Render" in doc_text
    assert "JARVIS_DEFAULT_SERVER_URL" in doc_text
    assert "Advanced Settings -> AI Models" in doc_text
    assert "Profile -> LLM Configs" not in doc_text

    readme_text = (REPO_ROOT / "README.md").read_text(encoding="utf-8")
    assert "DEPLOY_FREE.md" in readme_text
