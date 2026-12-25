"""Google sign-in with the owner's own client, entered in the app instead of in server settings."""

import base64
import hashlib
from pathlib import Path
from urllib.parse import parse_qs, urlparse

import httpx
import pytest

from app.services import integration as integration_service
from tests.conftest import copy_migrated_db
from tests.test_on_device import _KEY_HEADER, _client, _settings, phone  # noqa: F401

_CLIENT = {"client_id": "123-abc.apps.googleusercontent.com", "client_secret": "client-secret-1"}
_PATH = "/api/v1/integrations"


async def _signed_in(client: httpx.AsyncClient) -> dict[str, str]:
    signed_in = await client.post("/api/v1/auth/on-device", json={}, headers=_KEY_HEADER)
    return _KEY_HEADER | {"Authorization": f"Bearer {signed_in.json()['access_token']}"}


async def _gmail(client: httpx.AsyncClient, headers: dict[str, str]) -> dict:
    items = (await client.get(_PATH, headers=headers)).json()["items"]
    assert "google_oauth_client" not in {item["provider"] for item in items}
    return next(item for item in items if item["provider"] == "gmail")


async def test_the_whole_sign_in_with_an_own_client(
    phone: httpx.AsyncClient,  # noqa: F811
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    headers = await _signed_in(phone)
    before = await _gmail(phone, headers)
    assert before["oauth_client_editable"] is True
    assert before["oauth_configured"] is False
    refused = await phone.get(f"{_PATH}/gmail/authorize", headers=headers)
    assert refused.json()["error"]["code"] == "OAUTH_NOT_CONFIGURED"

    saved = await phone.put(f"{_PATH}/google/client", json=_CLIENT, headers=headers)
    assert saved.status_code == 204
    assert (await _gmail(phone, headers))["oauth_configured"] is True

    started = await phone.get(f"{_PATH}/gmail/authorize", headers=headers)
    params = {
        key: values[0]
        for key, values in parse_qs(
            urlparse(started.json()["authorization_url"]).query
        ).items()
    }
    assert params["client_id"] == _CLIENT["client_id"]
    assert params["redirect_uri"] == "http://127.0.0.1/api/v1/integrations/google/callback"
    assert params["code_challenge_method"] == "S256"

    sent: dict[str, str] = {}

    async def exchange(
        _client: httpx.AsyncClient, _spec: object, **values: str
    ) -> dict[str, object]:
        sent.update(values)
        return {"access_token": "at", "refresh_token": "rt", "expires_in": 3600}

    async def label(*_args: object) -> str:
        return "ayu@example.com"

    monkeypatch.setattr(integration_service, "_exchange_oauth_code", exchange)
    monkeypatch.setattr(integration_service, "_fetch_account_label", label)
    # The browser does not know the app key.
    done = await phone.get(
        f"{_PATH}/google/callback",
        params={"state": params["state"], "code": "c"},
        headers={"Accept": "text/html"},
    )
    assert done.status_code == 200
    assert "return to the app" in done.text
    assert sent["client_secret"] == _CLIENT["client_secret"]
    assert sent["redirect_uri"] == params["redirect_uri"]
    digest = hashlib.sha256(sent["code_verifier"].encode()).digest()
    assert params["code_challenge"] == base64.urlsafe_b64encode(digest).rstrip(b"=").decode()
    assert (await _gmail(phone, headers))["connection"]["account_label"] == "ayu@example.com"


@pytest.mark.parametrize(
    "change", [{"client_id": "my client"}, {"client_id": "x.example.com"}, {"client_secret": " "}]
)
async def test_a_wrong_client_is_refused(
    phone: httpx.AsyncClient,  # noqa: F811
    change: dict[str, str],
) -> None:
    headers = await _signed_in(phone)
    response = await phone.put(f"{_PATH}/google/client", json=_CLIENT | change, headers=headers)
    assert response.status_code == 422


async def test_a_server_keeps_its_client_in_its_settings(tmp_path: Path) -> None:
    copy_migrated_db(tmp_path / "server.db")
    async for client in _client(_settings(tmp_path / "server.db")):
        body = {"username": "ayu", "email": "a@b.co", "password": "password-1"}
        token = (await client.post("/api/v1/auth/setup", json=body)).json()["access_token"]
        headers = {"Authorization": f"Bearer {token}"}
        response = await client.put(f"{_PATH}/google/client", json=_CLIENT, headers=headers)
        assert response.status_code == 404
        assert (await _gmail(client, headers))["oauth_client_editable"] is False
