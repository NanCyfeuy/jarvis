import json
from collections.abc import AsyncGenerator
from pathlib import Path

import pytest
import pytest_asyncio
from httpx import ASGITransport, AsyncClient, Response

from app.core.config import Settings
from app.main import create_app
from tests.conftest import copy_migrated_db

OLD = "first-password-1"
NEW = "second-password-2"


@pytest_asyncio.fixture
async def client(tmp_path: Path) -> AsyncGenerator[AsyncClient, None]:
    db_path = tmp_path / "account.db"
    copy_migrated_db(db_path)
    application = create_app(
        settings=Settings(
            database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
            jarvis_jwt_secret="unit-test-signing-material-minimum-32-chars",
            allow_signup=True,
        )
    )
    async with AsyncClient(
        transport=ASGITransport(app=application), base_url="http://testserver"
    ) as http:
        yield http
    await application.state.db_engine.dispose()


async def _setup(client: AsyncClient) -> dict:
    res = await client.post(
        "/api/v1/auth/setup",
        json={"email": "owner@example.com", "username": "owner", "password": OLD},
    )
    assert res.status_code == 201
    return res.json()


async def _login(client: AsyncClient, identifier: str, password: str) -> Response:
    return await client.post(
        "/api/v1/auth/login", json={"identifier": identifier, "password": password}
    )


async def _register(client: AsyncClient, email: str, username: str) -> Response:
    return await client.post(
        "/api/v1/auth/register",
        json={"email": email, "username": username, "password": OLD},
    )


async def _refresh(client: AsyncClient, token: str) -> int:
    res = await client.post("/api/v1/auth/refresh", json={"refresh_token": token})
    return res.status_code


def _auth(pair: dict) -> dict[str, str]:
    return {"Authorization": f"Bearer {pair['access_token']}"}


def _code(res: Response) -> str:
    return res.json()["error"]["code"]


@pytest.mark.asyncio
async def test_change_password_replaces_every_session(client: AsyncClient) -> None:
    phone = await _setup(client)
    laptop = (await _login(client, "owner", OLD)).json()

    res = await client.post(
        "/api/v1/auth/password",
        headers=_auth(phone),
        json={"current_password": OLD, "new_password": NEW},
    )
    assert res.status_code == 200
    fresh = res.json()
    assert fresh["user"]["username"] == "owner"

    assert await _refresh(client, phone["refresh_token"]) == 401
    assert await _refresh(client, laptop["refresh_token"]) == 401
    assert await _refresh(client, fresh["refresh_token"]) == 200
    assert (await client.get("/api/v1/auth/me", headers=_auth(fresh))).status_code == 200
    assert (await _login(client, "owner", OLD)).status_code == 401
    assert (await _login(client, "owner", NEW)).status_code == 200


@pytest.mark.asyncio
async def test_change_password_leaves_other_users_signed_in(client: AsyncClient) -> None:
    owner = await _setup(client)
    other = (await _register(client, "other@example.com", "other")).json()
    res = await client.post(
        "/api/v1/auth/password",
        headers=_auth(owner),
        json={"current_password": OLD, "new_password": NEW},
    )
    assert res.status_code == 200
    assert await _refresh(client, other["refresh_token"]) == 200
    assert (await _login(client, "other", OLD)).status_code == 200


@pytest.mark.asyncio
async def test_refused_password_changes_keep_the_session(client: AsyncClient) -> None:
    pair = await _setup(client)
    cases = [
        ({"current_password": "wrong-password", "new_password": NEW}, 400),
        ({"current_password": OLD, "new_password": OLD}, 400),
        ({"current_password": OLD, "new_password": "short"}, 422),
        ({"new_password": NEW}, 422),
    ]
    codes = []
    for body, expected in cases:
        res = await client.post("/api/v1/auth/password", headers=_auth(pair), json=body)
        assert res.status_code == expected, body
        codes.append(_code(res))
    assert codes[:2] == ["INVALID_CURRENT_PASSWORD", "PASSWORD_UNCHANGED"]
    assert (await _login(client, "owner", OLD)).status_code == 200
    assert await _refresh(client, pair["refresh_token"]) == 200


@pytest.mark.asyncio
async def test_update_username_and_email(client: AsyncClient) -> None:
    pair = await _setup(client)
    res = await client.patch(
        "/api/v1/auth/me",
        headers=_auth(pair),
        json={
            "username": "  captain ",
            "email": " Captain@Example.com ",
            "current_password": OLD,
        },
    )
    assert res.status_code == 200
    assert res.json()["username"] == "captain"
    assert res.json()["email"] == "captain@example.com"

    me = await client.get("/api/v1/auth/me", headers=_auth(pair))
    assert me.json()["username"] == "captain"
    assert (await _login(client, "captain", OLD)).status_code == 200
    assert (await _login(client, "CAPTAIN@example.com", OLD)).status_code == 200
    assert (await _login(client, "owner", OLD)).status_code == 401
    assert await _refresh(client, pair["refresh_token"]) == 200


@pytest.mark.asyncio
async def test_update_only_the_fields_that_are_sent(client: AsyncClient) -> None:
    pair = await _setup(client)
    res = await client.patch(
        "/api/v1/auth/me",
        headers=_auth(pair),
        json={"username": "Owner", "current_password": OLD},
    )
    assert res.status_code == 200
    assert res.json()["username"] == "Owner"
    assert res.json()["email"] == "owner@example.com"


@pytest.mark.asyncio
async def test_refused_account_updates_change_nothing(client: AsyncClient) -> None:
    pair = await _setup(client)
    assert (await _register(client, "other@example.com", "Other")).status_code == 201
    cases = [
        ({"username": "x", "current_password": "wrong-password"}, 400),
        ({"username": "x"}, 422),
        ({"username": "other", "current_password": OLD}, 409),
        ({"email": "OTHER@example.com", "current_password": OLD}, 409),
        ({"username": "   ", "current_password": OLD}, 422),
        ({"email": "not-an-email", "current_password": OLD}, 422),
        ({"username": None, "current_password": OLD}, 422),
        ({"email": None, "current_password": OLD}, 422),
        ({"role": "admin", "current_password": OLD}, 422),
    ]
    for body, expected in cases:
        res = await client.patch("/api/v1/auth/me", headers=_auth(pair), json=body)
        assert res.status_code == expected, body
    me = (await client.get("/api/v1/auth/me", headers=_auth(pair))).json()
    assert (me["username"], me["email"], me["role"]) == ("owner", "owner@example.com", "owner")


@pytest.mark.asyncio
async def test_username_cannot_be_the_email_of_another_user(client: AsyncClient) -> None:
    pair = await _setup(client)
    assert (await _register(client, "other@example.com", "other")).status_code == 201

    res = await client.patch(
        "/api/v1/auth/me",
        headers=_auth(pair),
        json={"username": "other@example.com", "current_password": OLD},
    )
    assert res.status_code == 409
    assert _code(res) == "USER_ALREADY_EXISTS"

    third = await _register(client, "third@example.com", "Other@Example.com")
    assert third.status_code == 409
    assert (await _login(client, "other@example.com", OLD)).status_code == 200

    own_email = await client.patch(
        "/api/v1/auth/me",
        headers=_auth(pair),
        json={"username": "owner@example.com", "current_password": OLD},
    )
    assert own_email.status_code == 200
    assert (await _login(client, "owner@example.com", OLD)).status_code == 200


@pytest.mark.asyncio
async def test_account_changes_are_audited_without_secrets(client: AsyncClient) -> None:
    pair = await _setup(client)
    await client.patch(
        "/api/v1/auth/me",
        headers=_auth(pair),
        json={"email": "new@example.com", "username": "owner", "current_password": OLD},
    )
    await client.patch(
        "/api/v1/auth/me",
        headers=_auth(pair),
        json={"username": "owner", "current_password": OLD},
    )
    await client.post(
        "/api/v1/auth/password",
        headers=_auth(pair),
        json={"current_password": "wrong-password", "new_password": NEW},
    )
    await client.post(
        "/api/v1/auth/password",
        headers=_auth(pair),
        json={"current_password": OLD, "new_password": NEW},
    )
    res = await client.get("/api/v1/audit-logs", headers=_auth(pair))
    logs = res.json()
    assert sorted(item["action_type"] for item in logs["items"]) == [
        "change_password",
        "update_account",
    ]
    update = next(i for i in logs["items"] if i["action_type"] == "update_account")
    assert update["actor"] == "user"
    assert update["target_type"] == "user"
    assert update["details"] == {"changed": ["email"]}
    raw = json.dumps(logs)
    for secret in (OLD, NEW, "wrong-password", "$argon2", "refresh_token"):
        assert secret not in raw


@pytest.mark.asyncio
async def test_account_endpoints_need_a_session(client: AsyncClient) -> None:
    await _setup(client)
    patch = await client.patch("/api/v1/auth/me", json={"username": "x", "current_password": OLD})
    post = await client.post(
        "/api/v1/auth/password", json={"current_password": OLD, "new_password": NEW}
    )
    assert (patch.status_code, post.status_code) == (401, 401)
