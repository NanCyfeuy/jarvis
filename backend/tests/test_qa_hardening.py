import logging
import os
import subprocess
import sys
from collections.abc import AsyncGenerator
from pathlib import Path

import pytest
from cryptography.fernet import Fernet
from httpx import ASGITransport, AsyncClient

from app.core.config import Settings
from app.main import create_app

REPO_ROOT = Path(__file__).resolve().parents[2]
BACKEND_DIR = REPO_ROOT / "backend"
ALEMBIC_INI = BACKEND_DIR / "alembic.ini"


def _run_alembic_upgrade(db_path: Path) -> None:
    env = os.environ.copy()
    env["DATABASE_URL"] = f"sqlite+aiosqlite:///{db_path.as_posix()}"
    result = subprocess.run(
        [sys.executable, "-m", "alembic", "-c", str(ALEMBIC_INI), "upgrade", "head"],
        cwd=str(BACKEND_DIR),
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )
    assert result.returncode == 0, f"alembic upgrade failed:\n{result.stdout}\n{result.stderr}"


async def _make_client(
    db_path: Path,
    *,
    allow_signup: bool = False,
) -> AsyncGenerator[tuple[AsyncClient, Settings], None]:
    _run_alembic_upgrade(db_path)
    cfg = Settings(
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="unit-test-signing-material-minimum-32-chars",
        jarvis_encryption_key=Fernet.generate_key().decode("utf-8"),
        allow_signup=allow_signup,
    )
    application = create_app(settings=cfg)
    try:
        async with AsyncClient(
            transport=ASGITransport(app=application, raise_app_exceptions=False),
            base_url="http://testserver",
        ) as client:
            yield client, cfg
    finally:
        db_engine = getattr(application.state, "db_engine", None)
        if db_engine is not None:
            await db_engine.dispose()


def test_dockerfile_and_readme_include_alembic_migrations() -> None:
    dockerfile_text = (BACKEND_DIR / "Dockerfile").read_text(encoding="utf-8")
    readme_text = (REPO_ROOT / "README.md").read_text(encoding="utf-8")

    assert "uv.lock" in dockerfile_text
    assert "alembic.ini" in dockerfile_text
    assert "alembic" in dockerfile_text
    assert "alembic upgrade head" in dockerfile_text
    assert "alembic upgrade head" in readme_text


def test_production_mode_rejects_default_or_placeholder_secrets(
    caplog: pytest.LogCaptureFixture,
) -> None:
    strong_fernet = Fernet.generate_key().decode("utf-8")
    strong_jwt = "strong-random-production-jwt-secret-value-48chars"

    with pytest.raises(RuntimeError, match="JARVIS_JWT_SECRET"):
        create_app(
            settings=Settings(
                jarvis_env="production",
                database_url="sqlite+aiosqlite:///:memory:",
                jarvis_jwt_secret="dev-only-insecure-jwt-secret-change-in-production",
                jarvis_encryption_key=strong_fernet,
            )
        )

    with pytest.raises(RuntimeError, match="JARVIS_ENCRYPTION_KEY"):
        create_app(
            settings=Settings(
                jarvis_env="production",
                database_url="sqlite+aiosqlite:///:memory:",
                jarvis_jwt_secret=strong_jwt,
                jarvis_encryption_key="change-me-generate-a-fernet-key",
            )
        )

    with pytest.raises(RuntimeError, match="JARVIS_ENCRYPTION_KEY"):
        create_app(
            settings=Settings(
                jarvis_env="production",
                database_url="sqlite+aiosqlite:///:memory:",
                jarvis_jwt_secret=strong_jwt,
                jarvis_encryption_key="",
            )
        )

    prod_app = create_app(
        settings=Settings(
            jarvis_env="production",
            database_url="sqlite+aiosqlite:///:memory:",
            jarvis_jwt_secret=strong_jwt,
            jarvis_encryption_key=strong_fernet,
        )
    )
    assert prod_app is not None

    with caplog.at_level(logging.WARNING):
        dev_app = create_app(
            settings=Settings(
                jarvis_env="development",
                database_url="sqlite+aiosqlite:///:memory:",
                jarvis_jwt_secret="dev-only-insecure-jwt-secret-change-in-production",
                jarvis_encryption_key="",
            )
        )
    assert dev_app is not None
    assert any(
        "JARVIS_JWT_SECRET" in record.message or "JARVIS_ENCRYPTION_KEY" in record.message
        for record in caplog.records
    )


@pytest.mark.asyncio
async def test_preferences_rejects_boolean_autonomy_levels(tmp_path: Path) -> None:
    db_path = tmp_path / "bool_autonomy.db"
    async for client, _ in _make_client(db_path):
        setup_resp = await client.post(
            "/api/v1/auth/setup",
            json={
                "email": "owner@example.com",
                "username": "owner",
                "password": "OwnerPassword123!",
            },
        )
        assert setup_resp.status_code == 201
        headers = {"Authorization": f"Bearer {setup_resp.json()['access_token']}"}

        bool_true = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"autonomy_rules": {"create_task": True}},
        )
        assert bool_true.status_code == 422
        assert bool_true.json()["error"]["code"] == "VALIDATION_ERROR"

        bool_false = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"autonomy_rules": {"delete_task": False}},
        )
        assert bool_false.status_code == 422
        assert bool_false.json()["error"]["code"] == "VALIDATION_ERROR"

        current_pref = await client.get("/api/v1/preferences", headers=headers)
        assert current_pref.status_code == 200
        assert current_pref.json()["autonomy_rules"]["create_task"] == 4


@pytest.mark.asyncio
async def test_schemas_reject_whitespace_only_and_malformed_email(tmp_path: Path) -> None:
    db_path = tmp_path / "validation.db"
    async for client, _ in _make_client(db_path):
        bad_email = await client.post(
            "/api/v1/auth/setup",
            json={
                "email": "not-an-email",
                "username": "owner",
                "password": "OwnerPassword123!",
            },
        )
        assert bad_email.status_code == 422

        blank_username = await client.post(
            "/api/v1/auth/setup",
            json={
                "email": "owner@example.com",
                "username": "   ",
                "password": "OwnerPassword123!",
            },
        )
        assert blank_username.status_code == 422

        good_setup = await client.post(
            "/api/v1/auth/setup",
            json={
                "email": "  owner@example.com  ",
                "username": "  owner  ",
                "password": "OwnerPassword123!",
            },
        )
        assert good_setup.status_code == 201
        assert good_setup.json()["user"]["username"] == "owner"
        headers = {"Authorization": f"Bearer {good_setup.json()['access_token']}"}

        blank_task = await client.post(
            "/api/v1/tasks",
            headers=headers,
            json={"title": "   "},
        )
        assert blank_task.status_code == 422

        blank_reminder = await client.post(
            "/api/v1/reminders",
            headers=headers,
            json={"title": "   ", "remind_at": "2026-12-10T09:00:00Z"},
        )
        assert blank_reminder.status_code == 422

        blank_memory = await client.post(
            "/api/v1/memories",
            headers=headers,
            json={"category": "profile", "content": "   "},
        )
        assert blank_memory.status_code == 422


@pytest.mark.asyncio
async def test_unhandled_exception_returns_uniform_json_envelope() -> None:
    cfg = Settings(
        database_url="sqlite+aiosqlite:///:memory:",
        jarvis_jwt_secret="unit-test-signing-material-minimum-32-chars",
        jarvis_encryption_key=Fernet.generate_key().decode("utf-8"),
    )
    application = create_app(settings=cfg)

    @application.get("/_test_unhandled_error")
    async def _boom() -> dict[str, str]:
        raise RuntimeError("simulated internal failure")

    try:
        async with AsyncClient(
            transport=ASGITransport(app=application, raise_app_exceptions=False),
            base_url="http://testserver",
        ) as client:
            resp = await client.get("/_test_unhandled_error")

        assert resp.status_code == 500
        body = resp.json()
        assert body["error"]["code"] == "INTERNAL_ERROR"
        assert "simulated internal failure" not in body["error"]["message"]
    finally:
        db_engine = getattr(application.state, "db_engine", None)
        if db_engine is not None:
            await db_engine.dispose()
