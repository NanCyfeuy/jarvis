from pathlib import Path

import pytest
from httpx import AsyncClient

from tests.test_calendar import _make_app_client, _setup_owner

TOO_EARLY = "0001-01-01T00:00:00+14:00"
TOO_LATE = "9999-12-31T23:59:59-12:00"


async def _create(client: AsyncClient, headers: dict[str, str], body: str) -> tuple[int, str]:
    res = await client.post("/api/v1/tasks", headers=headers, content=body)
    return res.status_code, res.json().get("error", {}).get("code", "")


@pytest.mark.asyncio
async def test_values_that_cannot_be_stored_are_refused(tmp_path: Path) -> None:
    async for client, _app, _cfg in _make_app_client(tmp_path / "guard.db"):
        headers, _uid = await _setup_owner(client)
        headers["content-type"] = "application/json"

        for text in (r"\ud800", r"a\uDFFFb", r"\u0000"):
            assert await _create(client, headers, f'{{"title": "{text}"}}') == (422, "INVALID_TEXT")
            nested = f'{{"title": "T", "description": "{text}"}}'
            assert await _create(client, headers, nested) == (422, "INVALID_TEXT")
        for value in (TOO_EARLY, TOO_LATE):
            body = f'{{"title": "T", "due_at": "{value}"}}'
            assert await _create(client, headers, body) == (422, "DATE_OUT_OF_RANGE")
            res = await client.get("/api/v1/tasks", headers=headers, params={"due_before": value})
            assert res.status_code == 422, res.text
        for path in ("/audit-logs", "/conversations", "/finance/transfers"):
            res = await client.get(f"/api/v1{path}", headers=headers, params={"offset": 10**30})
            assert res.status_code == 422, path
        res = await client.get("/api/v1/tasks", headers=headers)
        assert res.json()["total"] == 0


@pytest.mark.asyncio
async def test_escaped_text_that_can_be_stored_is_kept(tmp_path: Path) -> None:
    async for client, _app, _cfg in _make_app_client(tmp_path / "guard_ok.db"):
        headers, _uid = await _setup_owner(client)
        headers["content-type"] = "application/json"
        # An emoji as a surrogate pair, and a backslash followed by plain letters.
        body = r'{"title": "\ud83d\ude80 C:\\udata \\u0000"}'
        res = await client.post("/api/v1/tasks", headers=headers, content=body)
        assert res.status_code == 201, res.text
        assert res.json()["title"] == "🚀 C:\\udata \\u0000"
        res = await client.post("/api/v1/tasks", headers=headers, content=r'{"title": "\ud83d')
        assert res.status_code == 422
        assert res.json()["error"]["code"] == "VALIDATION_ERROR"
