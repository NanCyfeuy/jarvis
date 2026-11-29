import os
import sqlite3
import subprocess
import sys
from collections.abc import AsyncGenerator
from pathlib import Path

import httpx
import pytest
from cryptography.fernet import Fernet
from httpx import ASGITransport, AsyncClient

from app.core.config import Settings
from app.core.database import build_engine, build_session_factory
from app.main import create_app

BACKEND_DIR = Path(__file__).resolve().parents[1]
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
    encryption_key: str,
    allow_signup: bool = False,
    smart_provider: str = "gemini",
    smart_model: str = "gemini-2.5-flash",
    smart_api_key: str = "",
    smart_base_url: str = "",
    fast_provider: str = "gemini",
    fast_model: str = "gemini-2.5-flash-lite",
    fast_api_key: str = "",
    fast_base_url: str = "",
) -> AsyncGenerator[tuple[AsyncClient, Path], None]:
    _run_alembic_upgrade(db_path)
    cfg = Settings(
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="unit-test-signing-material-minimum-32-chars",
        jarvis_encryption_key=encryption_key,
        allow_signup=allow_signup,
        jarvis_llm_smart_provider=smart_provider,
        jarvis_llm_smart_model=smart_model,
        jarvis_llm_smart_api_key=smart_api_key,
        jarvis_llm_smart_base_url=smart_base_url,
        jarvis_llm_fast_provider=fast_provider,
        jarvis_llm_fast_model=fast_model,
        jarvis_llm_fast_api_key=fast_api_key,
        jarvis_llm_fast_base_url=fast_base_url,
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


async def _setup_owner(client: AsyncClient) -> dict[str, str]:
    resp = await client.post(
        "/api/v1/auth/setup",
        json={
            "email": "owner@example.com",
            "username": "owner",
            "password": "OwnerPassword123!",
        },
    )
    assert resp.status_code == 201
    token = resp.json()["access_token"]
    return {"Authorization": f"Bearer {token}"}


@pytest.mark.asyncio
async def test_llm_configs_require_auth_and_handle_unconfigured_and_env_fallback(
    tmp_path: Path,
) -> None:
    fernet_key = Fernet.generate_key().decode("utf-8")
    db_path = tmp_path / "llm_env.db"
    env_sample_key = "demo-env-token-11223344"

    async for client, _ in _make_client(
        db_path,
        encryption_key=fernet_key,
        smart_provider="gemini",
        smart_model="gemini-2.5-flash",
        smart_api_key=env_sample_key,
        fast_provider="gemini",
        fast_model="gemini-2.5-flash-lite",
        fast_api_key="",
    ):
        unauth = await client.get("/api/v1/llm-configs")
        assert unauth.status_code == 401

        headers = await _setup_owner(client)
        resp = await client.get("/api/v1/llm-configs", headers=headers)
        assert resp.status_code == 200
        items = resp.json()["items"]
        by_slot = {item["slot"]: item for item in items}
        assert set(by_slot.keys()) == {"smart", "fast"}

        assert by_slot["smart"]["source"] == "env"
        assert by_slot["smart"]["provider"] == "gemini"
        assert by_slot["smart"]["model_name"] == "gemini-2.5-flash"
        assert by_slot["smart"]["has_api_key"] is True
        assert by_slot["smart"]["masked_api_key"] == "****3344"
        assert env_sample_key not in resp.text

        assert by_slot["fast"]["source"] == "unconfigured"
        assert by_slot["fast"]["has_api_key"] is False
        assert by_slot["fast"]["masked_api_key"] == ""


@pytest.mark.asyncio
async def test_llm_configs_put_encrypts_at_rest_preserves_key_and_delete_reverts(
    tmp_path: Path,
) -> None:
    fernet_key = Fernet.generate_key().decode("utf-8")
    db_path = tmp_path / "llm_crud.db"
    env_key = "demo-env-fallback-9900"
    db_key = "demo-user-byok-778899"

    async for client, _ in _make_client(
        db_path,
        encryption_key=fernet_key,
        smart_provider="gemini",
        smart_model="gemini-2.5-flash",
        smart_api_key=env_key,
    ):
        headers = await _setup_owner(client)

        bad_slot = await client.put(
            "/api/v1/llm-configs/invalid_slot",
            headers=headers,
            json={"provider": "openai", "model_name": "gpt-4o-mini", "api_key": db_key},
        )
        assert bad_slot.status_code in (400, 422)

        put_resp = await client.put(
            "/api/v1/llm-configs/smart",
            headers=headers,
            json={
                "provider": "openai",
                "model_name": "gpt-4o",
                "base_url": "https://api.openai.com/v1",
                "api_key": db_key,
            },
        )
        assert put_resp.status_code == 200
        put_body = put_resp.json()
        assert put_body["slot"] == "smart"
        assert put_body["source"] == "db"
        assert put_body["provider"] == "openai"
        assert put_body["model_name"] == "gpt-4o"
        assert put_body["has_api_key"] is True
        assert put_body["masked_api_key"] == "****8899"
        assert db_key not in put_resp.text

        with sqlite3.connect(db_path) as conn:
            row = conn.execute(
                "SELECT encrypted_api_key FROM llm_configs WHERE slot = 'smart'"
            ).fetchone()
        assert row is not None
        assert row[0] != db_key
        assert db_key not in row[0]

        update_without_key = await client.put(
            "/api/v1/llm-configs/smart",
            headers=headers,
            json={
                "provider": "openai",
                "model_name": "gpt-4.1",
                "base_url": "https://api.openai.com/v1",
            },
        )
        assert update_without_key.status_code == 200
        upd_body = update_without_key.json()
        assert upd_body["model_name"] == "gpt-4.1"
        assert upd_body["has_api_key"] is True
        assert upd_body["masked_api_key"] == "****8899"
        assert db_key not in update_without_key.text

        get_resp = await client.get("/api/v1/llm-configs", headers=headers)
        assert get_resp.status_code == 200
        assert db_key not in get_resp.text
        smart_item = {i["slot"]: i for i in get_resp.json()["items"]}["smart"]
        assert smart_item["source"] == "db"
        assert smart_item["model_name"] == "gpt-4.1"
        assert smart_item["masked_api_key"] == "****8899"

        del_resp = await client.delete("/api/v1/llm-configs/smart", headers=headers)
        assert del_resp.status_code == 200
        del_body = del_resp.json()
        assert del_body["source"] == "env"
        assert del_body["provider"] == "gemini"
        assert del_body["masked_api_key"] == "****9900"
        assert env_key not in del_resp.text


@pytest.mark.asyncio
async def test_llm_configs_user_isolation(tmp_path: Path) -> None:
    fernet_key = Fernet.generate_key().decode("utf-8")
    db_path = tmp_path / "llm_isolation.db"

    async for client, _ in _make_client(db_path, encryption_key=fernet_key, allow_signup=True):
        owner_headers = await _setup_owner(client)
        reg = await client.post(
            "/api/v1/auth/register",
            json={
                "email": "user2@example.com",
                "username": "user2",
                "password": "User2Password123!",
            },
        )
        assert reg.status_code == 201
        user2_headers = {"Authorization": f"Bearer {reg.json()['access_token']}"}

        await client.put(
            "/api/v1/llm-configs/smart",
            headers=owner_headers,
            json={
                "provider": "anthropic",
                "model_name": "claude-sonnet-4",
                "api_key": "demo-owner-only-4321",
            },
        )

        user2_list = await client.get("/api/v1/llm-configs", headers=user2_headers)
        assert user2_list.status_code == 200
        by_slot = {i["slot"]: i for i in user2_list.json()["items"]}
        assert by_slot["smart"]["source"] == "unconfigured"
        assert by_slot["smart"]["has_api_key"] is False


@pytest.mark.asyncio
async def test_llm_config_test_endpoint_decrypts_pings_and_handles_errors(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    from app.services import llm_config as llm_config_service

    fernet_key = Fernet.generate_key().decode("utf-8")
    db_path = tmp_path / "llm_test.db"
    live_secret_sample = "demo-ping-token-556677"
    captured: list[httpx.Request] = []

    def _ok_handler(request: httpx.Request) -> httpx.Response:
        captured.append(request)
        return httpx.Response(200, json={"candidates": [{"content": {"parts": [{"text": "ok"}]}}]})

    def _fail_handler(request: httpx.Request) -> httpx.Response:
        captured.append(request)
        return httpx.Response(
            401,
            json={"error": {"message": f"Invalid key {live_secret_sample}"}},
        )

    orig_async_client = httpx.AsyncClient

    async for client, _ in _make_client(db_path, encryption_key=fernet_key):
        headers = await _setup_owner(client)

        unconf = await client.post("/api/v1/llm-configs/smart/test", headers=headers)
        assert unconf.status_code == 400
        assert unconf.json()["error"]["code"] == "LLM_NOT_CONFIGURED"

        await client.put(
            "/api/v1/llm-configs/smart",
            headers=headers,
            json={
                "provider": "gemini",
                "model_name": "gemini-2.5-flash",
                "api_key": live_secret_sample,
            },
        )

        monkeypatch.setattr(
            llm_config_service.httpx,
            "AsyncClient",
            lambda *args, **kwargs: orig_async_client(
                transport=httpx.MockTransport(_ok_handler),
                timeout=kwargs.get("timeout", 15.0),
            ),
        )

        ok_resp = await client.post("/api/v1/llm-configs/smart/test", headers=headers)
        assert ok_resp.status_code == 200
        ok_body = ok_resp.json()
        assert ok_body["ok"] is True
        assert ok_body["slot"] == "smart"
        assert ok_body["provider"] == "gemini"
        assert ok_body["source"] == "db"
        assert isinstance(ok_body["latency_ms"], int) and ok_body["latency_ms"] >= 0
        assert live_secret_sample not in ok_resp.text
        assert len(captured) == 1
        assert captured[0].headers.get("x-goog-api-key") == live_secret_sample

        monkeypatch.setattr(
            llm_config_service.httpx,
            "AsyncClient",
            lambda *args, **kwargs: orig_async_client(
                transport=httpx.MockTransport(_fail_handler),
                timeout=kwargs.get("timeout", 15.0),
            ),
        )

        fail_resp = await client.post("/api/v1/llm-configs/smart/test", headers=headers)
        assert fail_resp.status_code == 200
        fail_body = fail_resp.json()
        assert fail_body["ok"] is False
        assert live_secret_sample not in fail_resp.text


@pytest.mark.asyncio
async def test_ollama_allowed_without_api_key_and_fast_fallback_helper(tmp_path: Path) -> None:
    from app.services.llm_config import resolve_llm_slot

    fernet_key = Fernet.generate_key().decode("utf-8")
    db_path = tmp_path / "llm_ollama.db"

    async for client, _ in _make_client(db_path, encryption_key=fernet_key):
        headers = await _setup_owner(client)
        put_resp = await client.put(
            "/api/v1/llm-configs/smart",
            headers=headers,
            json={
                "provider": "ollama",
                "model_name": "llama3.2",
                "base_url": "http://localhost:11434",
                "api_key": "",
            },
        )
        assert put_resp.status_code == 200
        body = put_resp.json()
        assert body["source"] == "db"
        assert body["provider"] == "ollama"
        assert body["has_api_key"] is False

        me = await client.get("/api/v1/auth/me", headers=headers)
        user_id = me.json()["id"]

        cfg = Settings(
            database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
            jarvis_encryption_key=fernet_key,
        )
        engine = build_engine(cfg)
        try:
            session_factory = build_session_factory(engine)
            async with session_factory() as session:
                resolved_fast_strict = await resolve_llm_slot(
                    session, user_id, "fast", cfg, fallback_to_smart=False
                )
                assert resolved_fast_strict is None

                resolved_fast_fb = await resolve_llm_slot(
                    session, user_id, "fast", cfg, fallback_to_smart=True
                )
                assert resolved_fast_fb is not None
                assert resolved_fast_fb.provider == "ollama"
                assert resolved_fast_fb.model_name == "llama3.2"
        finally:
            await engine.dispose()
