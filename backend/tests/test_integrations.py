import json
import os
import sqlite3
import subprocess
import sys
from collections.abc import AsyncGenerator
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any
from urllib.parse import parse_qs, urlparse

import httpx
import pytest
from cryptography.fernet import Fernet
from httpx import ASGITransport, AsyncClient
from sqlalchemy import select

from app.core.config import Settings
from app.core.security import decrypt_secret
from app.main import create_app
from app.models.integration import IntegrationConnection
from app.schemas.preference import DEFAULT_AUTONOMY_RULES
from app.services.autonomy import (
    EXTERNAL_WRITE_ACTIONS,
    propose_or_execute_action,
    runs_without_approval,
)
from app.services.integration import get_valid_credentials

BACKEND_DIR = Path(__file__).resolve().parents[1]
ALEMBIC_INI = BACKEND_DIR / "alembic.ini"


def _run_alembic(db_path: Path, *args: str) -> subprocess.CompletedProcess[str]:
    env = os.environ.copy()
    env["DATABASE_URL"] = f"sqlite+aiosqlite:///{db_path.as_posix()}"
    return subprocess.run(
        [sys.executable, "-m", "alembic", "-c", str(ALEMBIC_INI), *args],
        cwd=str(BACKEND_DIR),
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )


async def _make_app_client(
    db_path: Path,
    *,
    allow_signup: bool = False,
    google_client_id: str = "",
    google_client_secret: str = "",
    notion_client_id: str = "",
    notion_client_secret: str = "",
) -> AsyncGenerator[tuple[AsyncClient, Any, Settings], None]:
    up = _run_alembic(db_path, "upgrade", "head")
    assert up.returncode == 0, f"alembic upgrade failed:\n{up.stdout}\n{up.stderr}"
    cfg = Settings(
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="integration-test-jwt-secret-minimum-32-chars",
        jarvis_encryption_key=Fernet.generate_key().decode("utf-8"),
        allow_signup=allow_signup,
        google_oauth_client_id=google_client_id,
        google_oauth_client_secret=google_client_secret,
        google_oauth_redirect_uri="http://testserver/api/v1/integrations/google/callback",
        notion_oauth_client_id=notion_client_id,
        notion_oauth_client_secret=notion_client_secret,
        notion_oauth_redirect_uri="http://testserver/api/v1/integrations/notion/callback",
    )
    application = create_app(settings=cfg)
    try:
        async with AsyncClient(
            transport=ASGITransport(app=application),
            base_url="http://testserver",
        ) as client:
            yield client, application, cfg
    finally:
        db_engine = getattr(application.state, "db_engine", None)
        if db_engine is not None:
            await db_engine.dispose()


async def _setup_owner(client: AsyncClient) -> tuple[dict[str, str], str]:
    resp = await client.post(
        "/api/v1/auth/setup",
        json={
            "email": "owner@example.com",
            "username": "owner",
            "password": "OwnerPassword123!",
        },
    )
    assert resp.status_code == 201
    data = resp.json()
    return {"Authorization": f"Bearer {data['access_token']}"}, data["user"]["id"]


async def _register_user(
    client: AsyncClient, email: str, username: str
) -> tuple[dict[str, str], str]:
    resp = await client.post(
        "/api/v1/auth/register",
        json={
            "email": email,
            "username": username,
            "password": "OtherPassword123!",
        },
    )
    assert resp.status_code == 201
    data = resp.json()
    return {"Authorization": f"Bearer {data['access_token']}"}, data["user"]["id"]


def test_migration_0003_creates_integration_connections_and_alembic_check_clean(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "mig0003.db"
    up = _run_alembic(db_path, "upgrade", "head")
    assert up.returncode == 0, up.stderr

    chk = _run_alembic(db_path, "check")
    assert chk.returncode == 0, f"alembic check failed:\n{chk.stdout}\n{chk.stderr}"

    conn = sqlite3.connect(db_path)
    try:
        tables = {
            row[0]
            for row in conn.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()
        }
        assert "integration_connections" in tables
        cols = {
            row[1]
            for row in conn.execute("PRAGMA table_info(integration_connections)").fetchall()
        }
        for required in (
            "id",
            "user_id",
            "provider",
            "auth_type",
            "status",
            "account_label",
            "scopes_json",
            "encrypted_credentials",
            "expires_at",
            "last_error",
            "created_at",
            "updated_at",
        ):
            assert required in cols, f"missing column {required}"
    finally:
        conn.close()


@pytest.mark.asyncio
async def test_list_integrations_catalog_and_unconfigured_oauth_authorize_returns_400(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "catalog.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        assert (await client.get("/api/v1/integrations")).status_code == 401
        headers, _uid = await _setup_owner(client)

        res = await client.get("/api/v1/integrations", headers=headers)
        assert res.status_code == 200, res.text
        items = {item["provider"]: item for item in res.json()["items"]}
        assert set(items.keys()) == {"google_calendar", "gmail", "google_drive", "notion"}
        assert items["google_calendar"]["oauth_configured"] is False
        assert "ics_url" in items["google_calendar"]["supported_auth_types"]
        assert "oauth2" in items["google_calendar"]["supported_auth_types"]
        assert "api_token" in items["notion"]["supported_auth_types"]
        assert items["google_calendar"]["connection"] is None

        auth_res = await client.get(
            "/api/v1/integrations/google_calendar/authorize", headers=headers
        )
        assert auth_res.status_code == 400
        assert auth_res.json()["error"]["code"] == "OAUTH_NOT_CONFIGURED"


@pytest.mark.asyncio
async def test_oauth_authorize_callback_encrypts_tokens_and_rejects_state_replay_or_tamper(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "oauth_flow.db"
    access_val = "test-google-access-val-9911"
    refresh_val = "test-google-refresh-val-8822"

    def _mock_handler(request: httpx.Request) -> httpx.Response:
        if "oauth2.googleapis.com/token" in str(request.url):
            return httpx.Response(
                200,
                json={
                    "access_token": access_val,
                    "refresh_token": refresh_val,
                    "expires_in": 3600,
                    "token_type": "Bearer",
                    "scope": "https://www.googleapis.com/auth/calendar",
                },
            )
        if "googleapis.com/oauth2" in str(request.url):
            return httpx.Response(200, json={"email": "owner.cal@example.com"})
        return httpx.Response(404)

    transport = httpx.MockTransport(_mock_handler)
    orig_async_client = httpx.AsyncClient

    def _patched_client(*args: Any, **kwargs: Any) -> httpx.AsyncClient:
        kwargs.setdefault("transport", transport)
        return orig_async_client(*args, **kwargs)

    monkeypatch.setattr("app.services.integration.httpx.AsyncClient", _patched_client)

    async for client, _app, cfg in _make_app_client(
        db_path,
        google_client_id="google-test-client-id",
        google_client_secret="google-test-client-secret",
    ):
        headers, _uid = await _setup_owner(client)

        auth_res = await client.get(
            "/api/v1/integrations/google_calendar/authorize", headers=headers
        )
        assert auth_res.status_code == 200, auth_res.text
        auth_data = auth_res.json()
        state = auth_data["state"]
        parsed_url = urlparse(auth_data["authorization_url"])
        qs = parse_qs(parsed_url.query)
        assert qs["client_id"] == ["google-test-client-id"]
        assert qs["state"] == [state]
        assert qs["access_type"] == ["offline"]

        # Tampered state rejected
        bad_cb = await client.get(
            "/api/v1/integrations/google/callback",
            params={"code": "auth-code-123", "state": f"{state}tampered"},
        )
        assert bad_cb.status_code == 400
        assert bad_cb.json()["error"]["code"] == "INVALID_OAUTH_STATE"

        # Wrong provider family rejected
        wrong_family = await client.get(
            "/api/v1/integrations/notion/callback",
            params={"code": "auth-code-123", "state": state},
        )
        assert wrong_family.status_code == 400
        assert wrong_family.json()["error"]["code"] == "INVALID_OAUTH_STATE"

        # Valid callback succeeds and leaks zero raw tokens
        cb = await client.get(
            "/api/v1/integrations/google/callback",
            params={"code": "auth-code-123", "state": state},
        )
        assert cb.status_code == 200, cb.text
        assert access_val not in cb.text
        assert refresh_val not in cb.text
        cb_json = cb.json()
        assert cb_json["provider"] == "google_calendar"
        assert cb_json["auth_type"] == "oauth2"
        assert cb_json["status"] == "connected"
        assert cb_json["has_refresh_token"] is True

        # Replaying the exact same state is rejected
        replay = await client.get(
            "/api/v1/integrations/google/callback",
            params={"code": "auth-code-123", "state": state},
        )
        assert replay.status_code == 400
        assert replay.json()["error"]["code"] == "INVALID_OAUTH_STATE"

        # Verify raw DB stores ciphertext (not plaintext) and decrypts properly
        raw_conn = sqlite3.connect(db_path)
        try:
            row = raw_conn.execute(
                "SELECT encrypted_credentials FROM integration_connections "
                "WHERE provider='google_calendar'"
            ).fetchone()
            assert row is not None
            ciphertext = row[0]
            assert access_val not in ciphertext
            assert refresh_val not in ciphertext
            decrypted = json.loads(decrypt_secret(ciphertext, cfg.jarvis_encryption_key))
            assert decrypted["access_token"] == access_val
            assert decrypted["refresh_token"] == refresh_val
        finally:
            raw_conn.close()

        # List API never exposes raw tokens
        listed = await client.get("/api/v1/integrations", headers=headers)
        assert listed.status_code == 200
        assert access_val not in listed.text
        assert refresh_val not in listed.text

        # Audit log recorded without leaking secrets
        audits = await client.get("/api/v1/audit-logs", headers=headers)
        assert audits.status_code == 200
        assert access_val not in audits.text
        assert refresh_val not in audits.text
        assert any(
            entry["action_type"] == "integration.connected" for entry in audits.json()["items"]
        )


@pytest.mark.asyncio
async def test_direct_connect_ics_url_and_notion_token_encrypts_at_rest_and_rejects_invalid(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "direct_connect.db"
    secret_ics = "https://calendar.example.com/private-secret-token-5544/basic.ics"
    notion_tok = "test-notion-internal-cred-7766"

    async for client, _app, cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        # Invalid URL scheme for ics_url -> 422
        bad_url = await client.post(
            "/api/v1/integrations/google_calendar/connect",
            headers=headers,
            json={"auth_type": "ics_url", "credential": "ftp://invalid.example.com/a.ics"},
        )
        assert bad_url.status_code == 422

        # Unsupported auth_type for gmail (gmail only supports oauth2) -> 400
        unsupported = await client.post(
            "/api/v1/integrations/gmail/connect",
            headers=headers,
            json={"auth_type": "api_token", "credential": "some-token"},
        )
        assert unsupported.status_code == 400
        assert unsupported.json()["error"]["code"] == "UNSUPPORTED_AUTH_TYPE"

        # Connect Google Calendar via private ICS URL
        ics_res = await client.post(
            "/api/v1/integrations/google_calendar/connect",
            headers=headers,
            json={
                "auth_type": "ics_url",
                "credential": secret_ics,
                "account_label": "Personal Calendar",
            },
        )
        assert ics_res.status_code == 200, ics_res.text
        assert secret_ics not in ics_res.text
        assert ics_res.json()["auth_type"] == "ics_url"
        assert ics_res.json()["status"] == "connected"
        assert ics_res.json()["account_label"] == "Personal Calendar"

        # Connect Notion via api_token
        notion_res = await client.post(
            "/api/v1/integrations/notion/connect",
            headers=headers,
            json={"auth_type": "api_token", "credential": notion_tok, "account_label": "My Notion"},
        )
        assert notion_res.status_code == 200, notion_res.text
        assert notion_tok not in notion_res.text
        assert notion_res.json()["auth_type"] == "api_token"

        # Verify encrypted at rest
        raw_conn = sqlite3.connect(db_path)
        try:
            rows = dict(
                raw_conn.execute(
                    "SELECT provider, encrypted_credentials FROM integration_connections"
                ).fetchall()
            )
            assert secret_ics not in rows["google_calendar"]
            assert notion_tok not in rows["notion"]
            assert (
                json.loads(decrypt_secret(rows["google_calendar"], cfg.jarvis_encryption_key))[
                    "ics_url"
                ]
                == secret_ics
            )
            assert (
                json.loads(decrypt_secret(rows["notion"], cfg.jarvis_encryption_key))["api_token"]
                == notion_tok
            )
        finally:
            raw_conn.close()


@pytest.mark.asyncio
async def test_get_valid_credentials_auto_refreshes_expired_oauth_token(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "refresh_ok.db"
    old_access = "old-expired-access-111"
    new_access = "fresh-refreshed-access-222"
    refresh_val = "steady-refresh-val-333"

    async for client, app, cfg in _make_app_client(
        db_path,
        google_client_id="google-test-client-id",
        google_client_secret="google-test-client-secret",
    ):
        headers, uid = await _setup_owner(client)
        assert headers

        # Seed an already-expired oauth2 connection directly via session
        async with app.state.db_session_factory() as db:
            from app.core.security import encrypt_secret

            conn = IntegrationConnection(
                user_id=uid,
                provider="google_calendar",
                auth_type="oauth2",
                status="connected",
                account_label="owner@example.com",
                scopes_json=["https://www.googleapis.com/auth/calendar"],
                encrypted_credentials=encrypt_secret(
                    json.dumps({"access_token": old_access, "refresh_token": refresh_val}),
                    cfg.jarvis_encryption_key,
                ),
                expires_at=datetime.now(UTC) - timedelta(minutes=5),
            )
            db.add(conn)
            await db.commit()

            def _refresh_handler(request: httpx.Request) -> httpx.Response:
                assert "oauth2.googleapis.com/token" in str(request.url)
                return httpx.Response(
                    200,
                    json={
                        "access_token": new_access,
                        "expires_in": 3600,
                        "token_type": "Bearer",
                    },
                )

            async with httpx.AsyncClient(
                transport=httpx.MockTransport(_refresh_handler)
            ) as mock_http:
                creds = await get_valid_credentials(
                    db, uid, "google_calendar", cfg, http_client=mock_http
                )
            assert creds["access_token"] == new_access
            assert creds["refresh_token"] == refresh_val

            refreshed_row = (
                await db.execute(
                    select(IntegrationConnection).where(
                        IntegrationConnection.user_id == uid,
                        IntegrationConnection.provider == "google_calendar",
                    )
                )
            ).scalar_one()
            assert refreshed_row.status == "connected"
            assert refreshed_row.expires_at is not None
            stored = json.loads(
                decrypt_secret(refreshed_row.encrypted_credentials, cfg.jarvis_encryption_key)
            )
            assert stored["access_token"] == new_access
            assert stored["refresh_token"] == refresh_val


@pytest.mark.asyncio
async def test_get_valid_credentials_marks_needs_reauth_and_sanitizes_secret_on_refresh_failure(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "refresh_fail.db"
    refresh_val = "revoked-refresh-secret-999"

    async for client, app, cfg in _make_app_client(
        db_path,
        google_client_id="google-test-client-id",
        google_client_secret="google-test-client-secret",
    ):
        _headers, uid = await _setup_owner(client)

        async with app.state.db_session_factory() as db:
            from app.core.security import encrypt_secret

            conn = IntegrationConnection(
                user_id=uid,
                provider="gmail",
                auth_type="oauth2",
                status="connected",
                scopes_json=["https://www.googleapis.com/auth/gmail.modify"],
                encrypted_credentials=encrypt_secret(
                    json.dumps({"access_token": "expired-1", "refresh_token": refresh_val}),
                    cfg.jarvis_encryption_key,
                ),
                expires_at=datetime.now(UTC) - timedelta(minutes=2),
            )
            db.add(conn)
            await db.commit()

            def _fail_handler(_request: httpx.Request) -> httpx.Response:
                return httpx.Response(
                    400,
                    json={
                        "error": "invalid_grant",
                        "error_description": f"Token {refresh_val} has been revoked",
                    },
                )

            from fastapi import HTTPException

            async with httpx.AsyncClient(
                transport=httpx.MockTransport(_fail_handler)
            ) as mock_http:
                with pytest.raises(HTTPException) as exc_info:
                    await get_valid_credentials(db, uid, "gmail", cfg, http_client=mock_http)

            assert exc_info.value.status_code == 401
            assert exc_info.value.detail["code"] == "INTEGRATION_REAUTH_REQUIRED"
            assert refresh_val not in str(exc_info.value.detail)

            row = (
                await db.execute(
                    select(IntegrationConnection).where(
                        IntegrationConnection.user_id == uid,
                        IntegrationConnection.provider == "gmail",
                    )
                )
            ).scalar_one()
            assert row.status == "needs_reauth"
            assert row.last_error is not None
            assert refresh_val not in row.last_error
            assert "google-test-client-secret" not in row.last_error


@pytest.mark.asyncio
async def test_disconnect_integration_and_user_isolation(tmp_path: Path) -> None:
    db_path = tmp_path / "isolation.db"
    async for client, _app, _cfg in _make_app_client(db_path, allow_signup=True):
        headers_a, _uid_a = await _setup_owner(client)
        headers_b, _uid_b = await _register_user(client, "userb@example.com", "userb")

        c_res = await client.post(
            "/api/v1/integrations/google_calendar/connect",
            headers=headers_a,
            json={
                "auth_type": "ics_url",
                "credential": "https://calendar.example.com/usera/basic.ics",
            },
        )
        assert c_res.status_code == 200

        # User B does not see User A's connection and cannot delete it
        list_b = await client.get("/api/v1/integrations", headers=headers_b)
        assert list_b.status_code == 200
        cal_b = next(
            i for i in list_b.json()["items"] if i["provider"] == "google_calendar"
        )
        assert cal_b["connection"] is None

        del_b = await client.delete("/api/v1/integrations/google_calendar", headers=headers_b)
        assert del_b.status_code == 404

        # User A disconnects cleanly
        del_a = await client.delete("/api/v1/integrations/google_calendar", headers=headers_a)
        assert del_a.status_code == 200
        assert del_a.json()["status"] == "disconnected"

        # Second delete returns 404
        del_a2 = await client.delete("/api/v1/integrations/google_calendar", headers=headers_a)
        assert del_a2.status_code == 404

        # Audit log records disconnect
        audits = await client.get("/api/v1/audit-logs", headers=headers_a)
        assert any(
            e["action_type"] == "integration.disconnected" for e in audits.json()["items"]
        )


@pytest.mark.asyncio
async def test_external_write_actions_cannot_exceed_level_3_and_never_run_without_approval(
    tmp_path: Path,
) -> None:
    expected_external = {
        "create_calendar_event",
        "update_calendar_event",
        "delete_calendar_event",
        "create_email_draft",
        "send_email",
    }
    assert expected_external.issubset(EXTERNAL_WRITE_ACTIONS)
    for action in expected_external:
        assert DEFAULT_AUTONOMY_RULES[action] == 3
        # Even if caller passes level 4 in rules dict, runs_without_approval MUST be False
        assert runs_without_approval({action: 4}, action, {"title": "Meeting"}) is False

    db_path = tmp_path / "autonomy_guard.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        # Trying to escalate an external write action to Level 4 via PATCH /preferences -> 422
        bad_pref = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"autonomy_rules": {"send_email": 4}},
        )
        assert bad_pref.status_code == 422, bad_pref.text

        bad_cal = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"autonomy_rules": {"create_calendar_event": 4}},
        )
        assert bad_cal.status_code == 422, bad_cal.text

        # Level 3 or Level 2 is accepted
        ok_pref = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"autonomy_rules": {"create_calendar_event": 3, "send_email": 2}},
        )
        assert ok_pref.status_code == 200, ok_pref.text


@pytest.mark.asyncio
async def test_external_write_proposal_stays_pending_and_audits_without_executing(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "ext_proposal.db"
    async for client, app, _cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)

        # Even if DB preference somehow has level 4, server still enforces pending approval
        async with app.state.db_session_factory() as db:
            from app.models.user import UserPreference

            pref_row = (
                await db.execute(select(UserPreference).where(UserPreference.user_id == uid))
            ).scalar_one()
            rules = dict(pref_row.autonomy_rules_json or {})
            rules["create_calendar_event"] = 4
            pref_row.autonomy_rules_json = rules
            await db.commit()

            proposal = await propose_or_execute_action(
                db,
                uid,
                action_type="create_calendar_event",
                payload={"summary": "Sync with team", "start": "2026-12-23T09:00:00+08:00"},
                actor="assistant",
            )
            assert proposal.status == "pending"
            assert proposal.can_undo is False
            assert proposal.risk_level in ("medium", "high")

        # Pending proposal is visible via /api/v1/actions?status=pending and can be rejected cleanly
        acts = await client.get("/api/v1/actions?status=pending", headers=headers)
        assert acts.status_code == 200
        assert any(a["id"] == proposal.id for a in acts.json()["items"])

        rej = await client.post(f"/api/v1/actions/{proposal.id}/reject", headers=headers)
        assert rej.status_code == 200
        assert rej.json()["status"] == "rejected"


@pytest.mark.asyncio
async def test_get_valid_credentials_accepts_non_expiring_oauth_token(tmp_path: Path) -> None:
    db_path = tmp_path / "non_expiring.db"
    notion_access = "notion-permanent-oauth-token-123"
    async for client, app, cfg in _make_app_client(db_path):
        _headers, uid = await _setup_owner(client)
        async with app.state.db_session_factory() as db:
            from app.core.security import encrypt_secret

            db.add(
                IntegrationConnection(
                    user_id=uid,
                    provider="notion",
                    auth_type="oauth2",
                    status="connected",
                    scopes_json=[],
                    encrypted_credentials=encrypt_secret(
                        json.dumps({"access_token": notion_access}),
                        cfg.jarvis_encryption_key,
                    ),
                    expires_at=None,
                )
            )
            await db.commit()
            creds = await get_valid_credentials(db, uid, "notion", cfg)
            assert creds["access_token"] == notion_access


@pytest.mark.asyncio
async def test_get_valid_credentials_transient_network_error_preserves_connected_status(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "transient_net.db"
    refresh_val = "valid-refresh-during-blip-777"
    async for client, app, cfg in _make_app_client(
        db_path,
        google_client_id="google-test-client-id",
        google_client_secret="google-test-client-secret",
    ):
        _headers, uid = await _setup_owner(client)
        async with app.state.db_session_factory() as db:
            from fastapi import HTTPException

            from app.core.security import encrypt_secret

            db.add(
                IntegrationConnection(
                    user_id=uid,
                    provider="google_calendar",
                    auth_type="oauth2",
                    status="connected",
                    scopes_json=["https://www.googleapis.com/auth/calendar"],
                    encrypted_credentials=encrypt_secret(
                        json.dumps({"access_token": "expired-0", "refresh_token": refresh_val}),
                        cfg.jarvis_encryption_key,
                    ),
                    expires_at=datetime.now(UTC) - timedelta(minutes=1),
                )
            )
            await db.commit()

            def _net_err(request: httpx.Request) -> httpx.Response:
                raise httpx.ConnectError(f"DNS timeout for {refresh_val}", request=request)

            async with httpx.AsyncClient(transport=httpx.MockTransport(_net_err)) as mock_http:
                with pytest.raises(HTTPException) as exc_info:
                    await get_valid_credentials(
                        db, uid, "google_calendar", cfg, http_client=mock_http
                    )
            assert exc_info.value.status_code == 503
            assert exc_info.value.detail["code"] == "INTEGRATION_UPSTREAM_UNAVAILABLE"
            assert refresh_val not in str(exc_info.value.detail)

            row = (
                await db.execute(
                    select(IntegrationConnection).where(
                        IntegrationConnection.user_id == uid,
                        IntegrationConnection.provider == "google_calendar",
                    )
                )
            ).scalar_one()
            assert row.status == "connected"


@pytest.mark.asyncio
async def test_oauth_callback_user_denied_error_consumes_state_and_returns_400(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "oauth_denied.db"
    async for client, _app, _cfg in _make_app_client(
        db_path,
        google_client_id="google-test-client-id",
        google_client_secret="google-test-client-secret",
    ):
        headers, _uid = await _setup_owner(client)
        auth_res = await client.get(
            "/api/v1/integrations/google_calendar/authorize", headers=headers
        )
        assert auth_res.status_code == 200
        state = auth_res.json()["state"]

        denied = await client.get(
            "/api/v1/integrations/google/callback",
            params={"error": "access_denied", "state": state},
        )
        assert denied.status_code == 400
        assert denied.json()["error"]["code"] == "OAUTH_ACCESS_DENIED"

        # State was consumed and cannot be replayed
        replay = await client.get(
            "/api/v1/integrations/google/callback",
            params={"code": "late-code", "state": state},
        )
        assert replay.status_code == 400
        assert replay.json()["error"]["code"] == "INVALID_OAUTH_STATE"
