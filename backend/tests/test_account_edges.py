import pytest
from httpx import AsyncClient

from app.services import auth as auth_service
from tests.test_account_management import OLD, _auth, _code, _register, _setup, client

__all__ = ["client"]


async def _skip_check(*_args: object, **_kwargs: object) -> None:
    return None


@pytest.mark.asyncio
async def test_update_that_loses_a_race_is_a_conflict(
    client: AsyncClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    pair = await _setup(client)
    assert (await _register(client, "other@example.com", "other")).status_code == 201
    # The other account appears between the check and the commit.
    monkeypatch.setattr(auth_service, "_ensure_identifiers_free", _skip_check)

    res = await client.patch(
        "/api/v1/auth/me",
        headers=_auth(pair),
        json={"username": "other", "current_password": OLD},
    )
    assert res.status_code == 409
    assert _code(res) == "USER_ALREADY_EXISTS"
    me = await client.get("/api/v1/auth/me", headers=_auth(pair))
    assert me.json()["username"] == "owner"
    logs = await client.get("/api/v1/audit-logs", headers=_auth(pair))
    assert logs.json()["total"] == 0


@pytest.mark.asyncio
async def test_registration_that_loses_a_race_is_a_conflict(
    client: AsyncClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    await _setup(client)
    monkeypatch.setattr(auth_service, "_ensure_identifiers_free", _skip_check)

    res = await _register(client, "owner@example.com", "someone")
    assert res.status_code == 409
    assert _code(res) == "USER_ALREADY_EXISTS"


@pytest.mark.asyncio
async def test_validation_errors_do_not_echo_passwords(client: AsyncClient) -> None:
    pair = await _setup(client)
    secret = "do-not-echo-this"
    responses = [
        await client.post(
            "/api/v1/auth/password", headers=_auth(pair), json={"current_password": secret}
        ),
        await client.post(
            "/api/v1/auth/password",
            headers=_auth(pair),
            json={"current_password": OLD, "new_password": "tiny-pw"},
        ),
        await client.patch(
            "/api/v1/auth/me",
            headers=_auth(pair),
            json={"username": None, "current_password": secret},
        ),
    ]
    for res in responses:
        assert res.status_code == 422
        assert secret not in res.text
        assert OLD not in res.text
        assert "tiny-pw" not in res.text
