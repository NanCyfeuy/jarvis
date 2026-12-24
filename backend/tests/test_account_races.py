from typing import Any

import pytest
from httpx import AsyncClient

from app.main import create_app
from app.services import auth as auth_service
from tests.test_account_management import NEW, OLD, _auth, _setup, client

__all__ = ["client"]


class _PausedSession:
    """Runs a callback right after the first query of the wrapped session."""

    def __init__(self, session: Any, callback: Any) -> None:
        self._session = session
        self._callback = callback

    def __getattr__(self, name: str) -> Any:
        return getattr(self._session, name)

    async def execute(self, *args: Any, **kwargs: Any) -> Any:
        result = await self._session.execute(*args, **kwargs)
        if self._callback is not None:
            callback, self._callback = self._callback, None
            await callback()
        return result


@pytest.mark.asyncio
async def test_a_refresh_during_a_password_change_does_not_keep_the_old_session(
    client: AsyncClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    pair = await _setup(client)
    original = auth_service.refresh_tokens

    async def change() -> None:
        res = await client.post(
            "/api/v1/auth/password",
            headers=_auth(pair),
            json={"current_password": OLD, "new_password": NEW},
        )
        assert res.status_code == 200, res.text

    async def paused(db: Any, *args: Any) -> Any:
        return await original(_PausedSession(db, change), *args)  # type: ignore[arg-type]

    monkeypatch.setattr(auth_service, "refresh_tokens", paused)
    res = await client.post("/api/v1/auth/refresh", json={"refresh_token": pair["refresh_token"]})
    assert res.status_code == 401, res.text


@pytest.mark.asyncio
async def test_validation_errors_do_not_echo_api_keys(client: AsyncClient) -> None:
    pair = await _setup(client)
    paths = create_app().openapi()["paths"]
    writable = [p for p in paths if "llm" in p and "put" in paths[p]]
    assert writable
    for path in writable:
        res = await client.put(
            path.replace("{slot}", "smart"),
            headers=_auth(pair),
            json={"api_key": {"nested": "do-not-echo-this"}},
        )
        assert res.status_code == 422, res.text
        assert "do-not-echo-this" not in res.text
