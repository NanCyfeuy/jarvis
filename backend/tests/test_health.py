import pytest
from cryptography.fernet import Fernet
from httpx import ASGITransport, AsyncClient

from app.core.config import Settings
from app.core.security import decrypt_secret, encrypt_secret, mask_secret
from app.main import create_app


@pytest.mark.asyncio
async def test_health_endpoint_returns_ok_and_dialect() -> None:
    cfg = Settings(database_url="sqlite+aiosqlite:///:memory:")
    application = create_app(settings=cfg)

    async with AsyncClient(
        transport=ASGITransport(app=application),
        base_url="http://testserver",
    ) as client:
        response = await client.get("/health")

    assert response.status_code == 200
    assert response.json() == {
        "status": "ok",
        "version": "0.10.0",
        "db": "sqlite",
    }


@pytest.mark.asyncio
async def test_api_v1_info_endpoint() -> None:
    cfg = Settings(database_url="sqlite+aiosqlite:///:memory:")
    application = create_app(settings=cfg)

    async with AsyncClient(
        transport=ASGITransport(app=application),
        base_url="http://testserver",
    ) as client:
        response = await client.get("/api/v1/info")

    assert response.status_code == 200
    assert response.json() == {"api": "v1", "service": "jarvis-backend"}


def test_default_signup_is_disabled() -> None:
    cfg = Settings(database_url="sqlite+aiosqlite:///:memory:")
    assert cfg.allow_signup is False
    assert cfg.db_dialect == "sqlite"


def test_secret_encryption_roundtrip_and_masking() -> None:
    fernet_key = Fernet.generate_key().decode("utf-8")
    sample_api_key = "demo-provider-token-987654"

    encrypted = encrypt_secret(sample_api_key, fernet_key)
    assert encrypted != sample_api_key
    assert decrypt_secret(encrypted, fernet_key) == sample_api_key
    assert mask_secret(sample_api_key) == "****7654"
    assert mask_secret("abc") == "****"
