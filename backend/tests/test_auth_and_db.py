import os
import sqlite3
import subprocess
import sys
from collections.abc import AsyncGenerator
from pathlib import Path

import pytest
from httpx import ASGITransport, AsyncClient

from app.core.config import Settings
from app.core.database import Base
from app.core.security import (
    create_access_token,
    create_refresh_token,
    decode_token,
    hash_password,
    verify_password,
)
from app.main import create_app
from tests.conftest import copy_migrated_db

BACKEND_DIR = Path(__file__).resolve().parents[1]
ALEMBIC_INI = BACKEND_DIR / "alembic.ini"

EXPECTED_CORE_TABLES = {
    "users",
    "refresh_tokens",
    "llm_configs",
    "user_preferences",
    "conversations",
    "messages",
    "memories",
    "tasks",
    "reminders",
    "action_proposals",
    "audit_logs",
    "habits",
    "habit_checks",
    "classes",
    "semesters",
    "exercises",
    "workouts",
    "workout_exercises",
    "workout_sessions",
    "workout_entries",
    "focus_settings",
    "focus_sessions",
    "course_grades",
    "earlier_semesters",
    "grade_settings",
    "notes",
    "note_photos",
    "bills",
    "debts",
    "debt_payments",
    "journal_entries",
    "sleep_entries",
    "water_days",
    "weight_entries",
    "health_settings",
    "card_settings",
    "card_decks",
    "cards",
    "earned_badges",
    "own_goals",
}


def _run_alembic_upgrade(db_path: Path) -> subprocess.CompletedProcess[str]:
    env = os.environ.copy()
    env["DATABASE_URL"] = f"sqlite+aiosqlite:///{db_path.as_posix()}"
    return subprocess.run(
        [sys.executable, "-m", "alembic", "-c", str(ALEMBIC_INI), "upgrade", "head"],
        cwd=str(BACKEND_DIR),
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )


def _assert_error_envelope(payload: dict) -> None:
    assert "error" in payload
    err = payload["error"]
    assert isinstance(err.get("code"), str) and err["code"]
    assert isinstance(err.get("message"), str) and err["message"]
    assert isinstance(err.get("details"), dict)


async def _make_client(
    db_path: Path,
    *,
    allow_signup: bool = False,
) -> AsyncGenerator[tuple[AsyncClient, Path], None]:
    copy_migrated_db(db_path)

    cfg = Settings(
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="unit-test-signing-material-minimum-32-chars",
        allow_signup=allow_signup,
    )
    application = create_app(settings=cfg)
    try:
        async with AsyncClient(
            transport=ASGITransport(app=application),
            base_url="http://testserver",
        ) as client:
            yield client, db_path
    finally:
        db_engine = getattr(application.state, "db_engine", None)
        if db_engine is not None:
            await db_engine.dispose()


def test_alembic_upgrade_creates_all_core_tables(tmp_path: Path) -> None:
    import app.models  # noqa: F401

    assert EXPECTED_CORE_TABLES.issubset(set(Base.metadata.tables.keys()))

    db_path = tmp_path / "alembic_schema.db"
    result = _run_alembic_upgrade(db_path)
    assert result.returncode == 0, f"alembic upgrade failed:\n{result.stdout}\n{result.stderr}"
    assert db_path.exists()

    with sqlite3.connect(db_path) as conn:
        rows = conn.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()
    tables = {row[0] for row in rows}

    missing = EXPECTED_CORE_TABLES - tables
    assert not missing, f"Missing tables after migration: {sorted(missing)}"
    assert "alembic_version" in tables


def test_password_hashing_and_jwt_helpers() -> None:
    hashed = hash_password("SecurePass123!")
    assert hashed != "SecurePass123!"
    assert hashed.startswith("$argon2")
    assert verify_password("SecurePass123!", hashed) is True
    assert verify_password("WrongPass123!", hashed) is False

    signing_material = "unit-test-signing-material-minimum-32-chars"
    access = create_access_token(
        user_id="user-1",
        role="owner",
        secret=signing_material,
        expire_minutes=15,
    )
    decoded_access = decode_token(access, signing_material, expected_type="access")
    assert decoded_access["sub"] == "user-1"
    assert decoded_access["role"] == "owner"

    with pytest.raises(ValueError):
        decode_token(access, signing_material, expected_type="refresh")

    raw_refresh, token_hash, expires_at = create_refresh_token(
        user_id="user-1",
        secret=signing_material,
        expire_days=7,
    )
    assert raw_refresh != token_hash
    assert len(token_hash) == 64
    assert expires_at.tzinfo is not None
    decoded_refresh = decode_token(raw_refresh, signing_material, expected_type="refresh")
    assert decoded_refresh["sub"] == "user-1"


@pytest.mark.asyncio
async def test_auth_first_run_setup_and_second_setup_conflict(tmp_path: Path) -> None:
    db_path = tmp_path / "setup.db"
    async for client, _ in _make_client(db_path, allow_signup=False):
        status_before = await client.get("/api/v1/auth/status")
        assert status_before.status_code == 200
        assert status_before.json() == {"needs_setup": True, "allow_signup": False}

        setup_resp = await client.post(
            "/api/v1/auth/setup",
            json={
                "email": "Owner@Example.com",
                "username": "jarvis_owner",
                "password": "OwnerPassword123!",
            },
        )
        assert setup_resp.status_code == 201
        body = setup_resp.json()
        assert body["token_type"] == "bearer"
        assert body["access_token"]
        assert body["refresh_token"]
        assert body["user"]["email"] == "owner@example.com"
        assert body["user"]["username"] == "jarvis_owner"
        assert body["user"]["role"] == "owner"
        assert body["user"]["is_active"] is True

        with sqlite3.connect(db_path) as conn:
            user_row = conn.execute(
                "SELECT password_hash FROM users WHERE email = ?",
                ("owner@example.com",),
            ).fetchone()
            pref_count = conn.execute("SELECT COUNT(*) FROM user_preferences").fetchone()[0]
        assert user_row is not None and user_row[0].startswith("$argon2")
        assert pref_count == 1

        status_after = await client.get("/api/v1/auth/status")
        assert status_after.status_code == 200
        assert status_after.json() == {"needs_setup": False, "allow_signup": False}

        second_setup = await client.post(
            "/api/v1/auth/setup",
            json={
                "email": "second@example.com",
                "username": "second_owner",
                "password": "AnotherPassword123!",
            },
        )
        assert second_setup.status_code == 409
        _assert_error_envelope(second_setup.json())


@pytest.mark.asyncio
async def test_auth_register_gate_and_enabled_signup(tmp_path: Path) -> None:
    db_disabled = tmp_path / "signup_disabled.db"
    async for client, _ in _make_client(db_disabled, allow_signup=False):
        resp = await client.post(
            "/api/v1/auth/register",
            json={
                "email": "guest@example.com",
                "username": "guest_user",
                "password": "GuestPassword123!",
            },
        )
        assert resp.status_code == 403
        _assert_error_envelope(resp.json())

    db_enabled = tmp_path / "signup_enabled.db"
    async for client, _ in _make_client(db_enabled, allow_signup=True):
        setup_resp = await client.post(
            "/api/v1/auth/setup",
            json={
                "email": "owner@example.com",
                "username": "owner",
                "password": "OwnerPassword123!",
            },
        )
        assert setup_resp.status_code == 201

        status_resp = await client.get("/api/v1/auth/status")
        assert status_resp.status_code == 200
        assert status_resp.json() == {"needs_setup": False, "allow_signup": True}

        reg_resp = await client.post(
            "/api/v1/auth/register",
            json={
                "email": "member@example.com",
                "username": "member1",
                "password": "MemberPassword123!",
            },
        )
        assert reg_resp.status_code == 201
        reg_body = reg_resp.json()
        assert reg_body["user"]["role"] == "user"
        assert reg_body["access_token"]
        assert reg_body["refresh_token"]

        dup_resp = await client.post(
            "/api/v1/auth/register",
            json={
                "email": "member@example.com",
                "username": "member2",
                "password": "MemberPassword123!",
            },
        )
        assert dup_resp.status_code == 409
        _assert_error_envelope(dup_resp.json())


@pytest.mark.asyncio
async def test_auth_login_me_refresh_rotation_and_logout(tmp_path: Path) -> None:
    db_path = tmp_path / "lifecycle.db"
    async for client, _ in _make_client(db_path, allow_signup=False):
        setup_resp = await client.post(
            "/api/v1/auth/setup",
            json={
                "email": "owner@example.com",
                "username": "owner_u",
                "password": "OwnerPassword123!",
            },
        )
        assert setup_resp.status_code == 201

        login_email = await client.post(
            "/api/v1/auth/login",
            json={"identifier": "owner@example.com", "password": "OwnerPassword123!"},
        )
        assert login_email.status_code == 200

        login_username = await client.post(
            "/api/v1/auth/login",
            json={"identifier": "owner_u", "password": "OwnerPassword123!"},
        )
        assert login_username.status_code == 200
        tokens = login_username.json()
        access_token = tokens["access_token"]
        refresh_token = tokens["refresh_token"]

        bad_login = await client.post(
            "/api/v1/auth/login",
            json={"identifier": "owner_u", "password": "WrongPassword!"},
        )
        assert bad_login.status_code == 401
        _assert_error_envelope(bad_login.json())

        unauth_me = await client.get("/api/v1/auth/me")
        assert unauth_me.status_code == 401
        _assert_error_envelope(unauth_me.json())

        wrong_type_me = await client.get(
            "/api/v1/auth/me",
            headers={"Authorization": f"Bearer {refresh_token}"},
        )
        assert wrong_type_me.status_code == 401

        me_resp = await client.get(
            "/api/v1/auth/me",
            headers={"Authorization": f"Bearer {access_token}"},
        )
        assert me_resp.status_code == 200
        assert me_resp.json()["email"] == "owner@example.com"
        assert me_resp.json()["role"] == "owner"

        wrong_type_refresh = await client.post(
            "/api/v1/auth/refresh",
            json={"refresh_token": access_token},
        )
        assert wrong_type_refresh.status_code == 401

        refresh_resp = await client.post(
            "/api/v1/auth/refresh",
            json={"refresh_token": refresh_token},
        )
        assert refresh_resp.status_code == 200
        rotated = refresh_resp.json()
        new_access = rotated["access_token"]
        new_refresh = rotated["refresh_token"]
        assert new_refresh != refresh_token
        assert new_access != access_token

        replay_resp = await client.post(
            "/api/v1/auth/refresh",
            json={"refresh_token": refresh_token},
        )
        assert replay_resp.status_code == 401
        _assert_error_envelope(replay_resp.json())

        logout_resp = await client.post(
            "/api/v1/auth/logout",
            headers={"Authorization": f"Bearer {new_access}"},
            json={"refresh_token": new_refresh},
        )
        assert logout_resp.status_code == 200

        after_logout = await client.post(
            "/api/v1/auth/refresh",
            json={"refresh_token": new_refresh},
        )
        assert after_logout.status_code == 401
