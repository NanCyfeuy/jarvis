import json
import os
import subprocess
import sys
from collections.abc import AsyncGenerator
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

import httpx
import pytest
from cryptography.fernet import Fernet
from httpx import ASGITransport, AsyncClient

from app.core.config import Settings
from app.core.security import encrypt_secret
from app.main import create_app
from app.models.integration import IntegrationConnection
from app.services.context_builder import build_chat_messages
from app.services.tools import dispatch_tool_call

BACKEND_DIR = Path(__file__).resolve().parents[1]
ALEMBIC_INI = BACKEND_DIR / "alembic.ini"


def _run_alembic_upgrade(db_path: Path) -> None:
    env = os.environ.copy()
    env["DATABASE_URL"] = f"sqlite+aiosqlite:///{db_path.as_posix()}"
    res = subprocess.run(
        [sys.executable, "-m", "alembic", "-c", str(ALEMBIC_INI), "upgrade", "head"],
        cwd=str(BACKEND_DIR),
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )
    assert res.returncode == 0, f"alembic upgrade failed:\n{res.stdout}\n{res.stderr}"


def _test_settings(db_path: Path) -> Settings:
    return Settings(
        jarvis_env="test",
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="test-jwt-secret-drive-notion-32bytes",
        jarvis_encryption_key=Fernet.generate_key().decode("utf-8"),
        allow_signup=True,
        google_oauth_client_id="google-client-id-test",
        google_oauth_client_secret="google-client-secret-test",
        google_oauth_redirect_uri="http://localhost:8000/api/v1/integrations/google/callback",
        notion_oauth_client_id="notion-client-id-test",
        notion_oauth_client_secret="notion-client-secret-test",
        notion_oauth_redirect_uri="http://localhost:8000/api/v1/integrations/notion/callback",
    )


async def _make_app_client(
    db_path: Path,
) -> AsyncGenerator[tuple[AsyncClient, Any, Settings], None]:
    _run_alembic_upgrade(db_path)
    cfg = _test_settings(db_path)
    app = create_app(cfg)
    try:
        transport = ASGITransport(app=app)
        async with AsyncClient(transport=transport, base_url="http://testserver") as client:
            yield client, app, cfg
    finally:
        db_engine = getattr(app.state, "db_engine", None)
        if db_engine is not None:
            await db_engine.dispose()


async def _setup_owner(client: AsyncClient) -> tuple[dict[str, str], str]:
    res = await client.post(
        "/api/v1/auth/setup",
        json={
            "email": "owner@example.com",
            "username": "owner",
            "password": "StrongPassword123!",
        },
    )
    assert res.status_code == 201, res.text
    token = res.json()["access_token"]
    headers = {"Authorization": f"Bearer {token}"}
    me = await client.get("/api/v1/auth/me", headers=headers)
    assert me.status_code == 200
    return headers, me.json()["id"]


async def _seed_drive_oauth(
    app: object,
    cfg: Settings,
    user_id: str,
    *,
    access_token: str = "drive-access-tok-1",
    refresh_token: str = "drive-refresh-tok-1",
    expired: bool = False,
) -> None:
    creds = {
        "access_token": access_token,
        "refresh_token": refresh_token,
        "token_type": "Bearer",
    }
    now = datetime.now(UTC)
    expires_at = now - timedelta(minutes=5) if expired else now + timedelta(hours=1)
    async with app.state.db_session_factory() as db:  # type: ignore[attr-defined]
        db.add(
            IntegrationConnection(
                user_id=user_id,
                provider="google_drive",
                auth_type="oauth2",
                status="connected",
                account_label="owner@gmail.com",
                scopes_json=["https://www.googleapis.com/auth/drive.readonly"],
                encrypted_credentials=encrypt_secret(json.dumps(creds), cfg.jarvis_encryption_key),
                expires_at=expires_at,
            )
        )
        await db.commit()


def _patch_httpx(
    monkeypatch: pytest.MonkeyPatch,
    handler,
) -> None:
    real_async_client = httpx.AsyncClient
    transport = httpx.MockTransport(handler)

    def _factory(*args, **kwargs):
        kwargs.pop("transport", None)
        return real_async_client(*args, transport=transport, **kwargs)

    monkeypatch.setattr("app.services.drive.httpx.AsyncClient", _factory, raising=False)
    monkeypatch.setattr("app.services.notion.httpx.AsyncClient", _factory, raising=False)
    monkeypatch.setattr("app.services.integration.httpx.AsyncClient", _factory, raising=False)


@pytest.mark.asyncio
async def test_drive_and_notion_return_disconnected_gracefully(tmp_path: Path) -> None:
    db_path = tmp_path / "disc.db"
    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        d_list = await client.get("/api/v1/drive/files", headers=headers)
        assert d_list.status_code == 200, d_list.text
        assert d_list.json() == {"connected": False, "items": [], "total": 0}

        d_read = await client.get("/api/v1/drive/files/file-1", headers=headers)
        assert d_read.status_code == 404
        assert d_read.json()["error"]["code"] == "INTEGRATION_NOT_CONNECTED"

        n_list = await client.get("/api/v1/notion/pages", headers=headers)
        assert n_list.status_code == 200, n_list.text
        assert n_list.json() == {"connected": False, "items": [], "total": 0}

        n_read = await client.get("/api/v1/notion/pages/page-1", headers=headers)
        assert n_read.status_code == 404
        assert n_read.json()["error"]["code"] == "INTEGRATION_NOT_CONNECTED"


@pytest.mark.asyncio
async def test_drive_search_escapes_query_and_parses_files(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "drive_search.db"
    captured_q: list[str] = []

    def _handler(request: httpx.Request) -> httpx.Response:
        assert request.headers.get("Authorization") == "Bearer drive-access-tok-1"
        if "/drive/v3/files" in str(request.url):
            captured_q.append(request.url.params.get("q", ""))
            return httpx.Response(
                200,
                json={
                    "files": [
                        {
                            "id": "drv-1",
                            "name": "Q1 O'Reilly Roadmap",
                            "mimeType": "application/vnd.google-apps.document",
                            "modifiedTime": "2026-12-22T09:00:00Z",
                            "webViewLink": "https://docs.google.com/document/d/drv-1/edit",
                        },
                        {
                            "id": "drv-2",
                            "name": "notes.md",
                            "mimeType": "text/markdown",
                            "modifiedTime": "2026-12-21T08:00:00Z",
                            "size": "2048",
                        },
                    ]
                },
            )
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        await _seed_drive_oauth(app, cfg, uid)

        res = await client.get(
            "/api/v1/drive/files",
            params={"q": "O'Reilly", "max_results": 5},
            headers=headers,
        )
        assert res.status_code == 200, res.text
        data = res.json()
        assert data["connected"] is True
        assert data["total"] == 2
        assert data["items"][0]["id"] == "drv-1"
        assert data["items"][1]["size"] == 2048
        assert captured_q
        assert "trashed = false" in captured_q[0]
        assert r"O\'Reilly" in captured_q[0]


@pytest.mark.asyncio
async def test_drive_read_exports_google_doc_and_truncates(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "drive_doc.db"

    def _handler(request: httpx.Request) -> httpx.Response:
        url = str(request.url)
        if "/drive/v3/files/doc-1" in url and "/export" not in url and "alt=media" not in url:
            return httpx.Response(
                200,
                json={
                    "id": "doc-1",
                    "name": "Product Spec",
                    "mimeType": "application/vnd.google-apps.document",
                    "modifiedTime": "2026-12-22T10:00:00Z",
                    "webViewLink": "https://docs.google.com/document/d/doc-1",
                },
            )
        if "/drive/v3/files/doc-1/export" in url:
            assert request.url.params.get("mimeType") == "text/plain"
            return httpx.Response(200, text="A" * 9500)
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        await _seed_drive_oauth(app, cfg, uid)

        res = await client.get("/api/v1/drive/files/doc-1", headers=headers)
        assert res.status_code == 200, res.text
        body = res.json()
        assert body["file"]["name"] == "Product Spec"
        assert body["truncated"] is True
        assert len(body["content_text"]) <= 8000


@pytest.mark.asyncio
async def test_drive_read_plain_text_and_rejects_binary_file(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "drive_text_bin.db"

    def _handler(request: httpx.Request) -> httpx.Response:
        url = str(request.url)
        if "/drive/v3/files/txt-1" in url and "alt=media" in url:
            return httpx.Response(200, text="Hello plain markdown file.")
        if "/drive/v3/files/txt-1" in url:
            return httpx.Response(
                200,
                json={
                    "id": "txt-1",
                    "name": "readme.md",
                    "mimeType": "text/markdown",
                    "size": "26",
                },
            )
        if "/drive/v3/files/bin-1" in url:
            return httpx.Response(
                200,
                json={
                    "id": "bin-1",
                    "name": "archive.zip",
                    "mimeType": "application/zip",
                    "size": "102400",
                },
            )
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        await _seed_drive_oauth(app, cfg, uid)

        ok = await client.get("/api/v1/drive/files/txt-1", headers=headers)
        assert ok.status_code == 200, ok.text
        assert ok.json()["content_text"] == "Hello plain markdown file."
        assert ok.json()["truncated"] is False

        bad = await client.get("/api/v1/drive/files/bin-1", headers=headers)
        assert bad.status_code == 400, bad.text
        assert bad.json()["error"]["code"] == "UNSUPPORTED_FILE_TYPE"


@pytest.mark.asyncio
async def test_notion_search_works_with_direct_api_token(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "notion_search.db"
    notion_secret = "ntn_live_secret_token_987654"

    def _handler(request: httpx.Request) -> httpx.Response:
        assert request.headers.get("Authorization") == f"Bearer {notion_secret}"
        assert request.headers.get("Notion-Version") == "2022-06-28"
        if request.method == "POST" and "/v1/search" in str(request.url):
            payload = json.loads(request.content.decode("utf-8"))
            assert payload.get("query") == "Roadmap"
            return httpx.Response(
                200,
                json={
                    "results": [
                        {
                            "object": "page",
                            "id": "pg-1",
                            "last_edited_time": "2026-12-22T12:00:00.000Z",
                            "url": "https://www.notion.so/pg-1",
                            "properties": {
                                "Name": {
                                    "id": "title",
                                    "type": "title",
                                    "title": [{"plain_text": "JARVIS Q1 Roadmap"}],
                                }
                            },
                        },
                        {
                            "object": "database",
                            "id": "db-1",
                            "last_edited_time": "2026-12-20T10:00:00.000Z",
                            "url": "https://www.notion.so/db-1",
                            "title": [{"plain_text": "Projects Tracker"}],
                        },
                    ]
                },
            )
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)

        conn = await client.post(
            "/api/v1/integrations/notion/connect",
            headers=headers,
            json={
                "auth_type": "api_token",
                "credential": notion_secret,
                "account_label": "Personal Workspace",
            },
        )
        assert conn.status_code == 200, conn.text

        res = await client.get(
            "/api/v1/notion/pages",
            params={"q": "Roadmap", "max_results": 5},
            headers=headers,
        )
        assert res.status_code == 200, res.text
        data = res.json()
        assert data["connected"] is True
        assert data["total"] == 2
        assert data["items"][0]["id"] == "pg-1"
        assert data["items"][0]["title"] == "JARVIS Q1 Roadmap"
        assert data["items"][0]["object_type"] == "page"
        assert data["items"][1]["id"] == "db-1"
        assert data["items"][1]["title"] == "Projects Tracker"
        assert data["items"][1]["object_type"] == "database"


@pytest.mark.asyncio
async def test_notion_read_page_extracts_blocks_to_readable_text(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "notion_read.db"

    def _handler(request: httpx.Request) -> httpx.Response:
        url = str(request.url)
        if "/v1/pages/pg-1" in url:
            return httpx.Response(
                200,
                json={
                    "object": "page",
                    "id": "pg-1",
                    "last_edited_time": "2026-12-22T12:00:00.000Z",
                    "url": "https://www.notion.so/pg-1",
                    "properties": {
                        "title": {
                            "type": "title",
                            "title": [{"plain_text": "Meeting Notes"}],
                        }
                    },
                },
            )
        if "/v1/blocks/pg-1/children" in url:
            return httpx.Response(
                200,
                json={
                    "results": [
                        {
                            "type": "heading_1",
                            "heading_1": {"rich_text": [{"plain_text": "Agenda"}]},
                        },
                        {
                            "type": "paragraph",
                            "paragraph": {
                                "rich_text": [{"plain_text": "Review Phase 3 connectors."}]
                            },
                        },
                        {
                            "type": "to_do",
                            "to_do": {
                                "checked": True,
                                "rich_text": [{"plain_text": "Ship Gmail connector"}],
                            },
                        },
                        {
                            "type": "to_do",
                            "to_do": {
                                "checked": False,
                                "rich_text": [{"plain_text": "Ship Drive and Notion"}],
                            },
                        },
                    ]
                },
            )
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, _app, _cfg in _make_app_client(db_path):
        headers, _uid = await _setup_owner(client)
        await client.post(
            "/api/v1/integrations/notion/connect",
            headers=headers,
            json={"auth_type": "api_token", "credential": "ntn_read_secret_1"},
        )

        res = await client.get("/api/v1/notion/pages/pg-1", headers=headers)
        assert res.status_code == 200, res.text
        body = res.json()
        assert body["page"]["title"] == "Meeting Notes"
        assert "Agenda" in body["content_text"]
        assert "Review Phase 3 connectors." in body["content_text"]
        assert "[x] Ship Gmail connector" in body["content_text"]
        assert "[ ] Ship Drive and Notion" in body["content_text"]
        assert body["truncated"] is False


@pytest.mark.asyncio
async def test_drive_and_notion_tools_execute_read_only_via_dispatcher(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "tools_dn.db"

    def _handler(request: httpx.Request) -> httpx.Response:
        url = str(request.url)
        if "/drive/v3/files/f-9" in url and "alt=media" in url:
            return httpx.Response(200, text="Quarterly targets")
        if "/drive/v3/files/f-9" in url:
            return httpx.Response(
                200,
                json={"id": "f-9", "name": "targets.txt", "mimeType": "text/plain"},
            )
        if "/drive/v3/files" in url:
            return httpx.Response(
                200,
                json={"files": [{"id": "f-9", "name": "targets.txt", "mimeType": "text/plain"}]},
            )
        if "/v1/search" in url:
            return httpx.Response(
                200,
                json={
                    "results": [
                        {
                            "object": "page",
                            "id": "p-9",
                            "properties": {
                                "Name": {
                                    "type": "title",
                                    "title": [{"plain_text": "Wiki Home"}],
                                }
                            },
                        }
                    ]
                },
            )
        if "/v1/pages/p-9" in url:
            return httpx.Response(
                200,
                json={
                    "object": "page",
                    "id": "p-9",
                    "properties": {
                        "Name": {
                            "type": "title",
                            "title": [{"plain_text": "Wiki Home"}],
                        }
                    },
                },
            )
        if "/v1/blocks/p-9/children" in url:
            return httpx.Response(
                200,
                json={
                    "results": [
                        {
                            "type": "paragraph",
                            "paragraph": {"rich_text": [{"plain_text": "Welcome to wiki."}]},
                        }
                    ]
                },
            )
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        await _seed_drive_oauth(app, cfg, uid)
        await client.post(
            "/api/v1/integrations/notion/connect",
            headers=headers,
            json={"auth_type": "api_token", "credential": "ntn_tools_tok_1"},
        )

        async with app.state.db_session_factory() as db:  # type: ignore[attr-defined]
            r1 = await dispatch_tool_call(
                db,
                uid,
                tool_name="search_drive_files",
                arguments={"query": "targets"},
                settings=cfg,
            )
            assert r1.state == "completed" and r1.proposal is None
            assert r1.output["total"] == 1

            r2 = await dispatch_tool_call(
                db, uid, tool_name="read_drive_file", arguments={"file_id": "f-9"}, settings=cfg
            )
            assert r2.state == "completed" and r2.proposal is None
            assert "Quarterly targets" in r2.output["content_text"]

            r3 = await dispatch_tool_call(
                db, uid, tool_name="search_notion_pages", arguments={"query": "Wiki"}, settings=cfg
            )
            assert r3.state == "completed" and r3.proposal is None
            assert r3.output["total"] == 1

            r4 = await dispatch_tool_call(
                db, uid, tool_name="read_notion_page", arguments={"page_id": "p-9"}, settings=cfg
            )
            assert r4.state == "completed" and r4.proposal is None
            assert "Welcome to wiki." in r4.output["content_text"]


@pytest.mark.asyncio
async def test_drive_and_notion_errors_sanitize_credentials(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "sanitize_dn.db"
    drive_secret = "drive-ultra-secret-bearer-4411"
    notion_secret = "ntn_ultra_secret_token_8822"

    def _fail(request: httpx.Request) -> httpx.Response:
        if "googleapis.com" in str(request.url):
            raise httpx.ConnectError(f"Drive failure with {drive_secret}", request=request)
        raise httpx.ConnectError(f"Notion failure with {notion_secret}", request=request)

    _patch_httpx(monkeypatch, _fail)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        await _seed_drive_oauth(app, cfg, uid, access_token=drive_secret)
        await client.post(
            "/api/v1/integrations/notion/connect",
            headers=headers,
            json={"auth_type": "api_token", "credential": notion_secret},
        )

        d_res = await client.get("/api/v1/drive/files", headers=headers)
        assert d_res.status_code == 503
        assert drive_secret not in d_res.text

        n_res = await client.get("/api/v1/notion/pages", headers=headers)
        assert n_res.status_code == 503
        assert notion_secret not in n_res.text


@pytest.mark.asyncio
async def test_drive_and_notion_enforce_user_isolation(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "iso_dn.db"

    def _handler(request: httpx.Request) -> httpx.Response:
        if "/drive/v3/files" in str(request.url):
            return httpx.Response(200, json={"files": []})
        if "/v1/search" in str(request.url):
            return httpx.Response(200, json={"results": []})
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        headers_a, uid_a = await _setup_owner(client)
        await _seed_drive_oauth(app, cfg, uid_a)
        await client.post(
            "/api/v1/integrations/notion/connect",
            headers=headers_a,
            json={"auth_type": "api_token", "credential": "ntn_user_a_secret"},
        )

        reg_b = await client.post(
            "/api/v1/auth/register",
            json={
                "email": "userb@example.com",
                "username": "userb",
                "password": "StrongPassword123!",
            },
        )
        assert reg_b.status_code == 201
        headers_b = {"Authorization": f"Bearer {reg_b.json()['access_token']}"}

        d_b = await client.get("/api/v1/drive/files", headers=headers_b)
        assert d_b.status_code == 200
        assert d_b.json()["connected"] is False

        n_b = await client.get("/api/v1/notion/pages", headers=headers_b)
        assert n_b.status_code == 200
        assert n_b.json()["connected"] is False


@pytest.mark.asyncio
async def test_context_builder_lists_connected_external_sources_without_network_calls(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "ctx_dn.db"

    def _no_network(request: httpx.Request) -> httpx.Response:
        raise AssertionError(f"Unexpected external HTTP call during context build: {request.url}")

    _patch_httpx(monkeypatch, _no_network)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        await _seed_drive_oauth(app, cfg, uid)
        await client.post(
            "/api/v1/integrations/notion/connect",
            headers=headers,
            json={"auth_type": "api_token", "credential": "ntn_ctx_secret"},
        )

        conv = await client.post("/api/v1/conversations", headers=headers, json={"title": "Test"})
        assert conv.status_code == 201
        conv_id = conv.json()["id"]

        async with app.state.db_session_factory() as db:  # type: ignore[attr-defined]
            msgs = await build_chat_messages(
                db,
                uid,
                conv_id,
                user_message="Check my Drive and Notion notes",
                settings=cfg,
            )
            system_msg = msgs[0]["content"]
            assert "Connected External Integrations:" in system_msg
            assert "Google Drive" in system_msg
            assert "Notion" in system_msg


@pytest.mark.asyncio
async def test_holdout_drive_sheets_export_backslash_escape_and_401_reauth(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "holdout_drive.db"
    secret_tok = "drive-holdout-secret-7711"
    captured_q: list[str] = []
    force_401 = False

    def _handler(request: httpx.Request) -> httpx.Response:
        if force_401:
            return httpx.Response(401, text=f"Invalid token {secret_tok}")
        url = str(request.url)
        if "/drive/v3/files/sheet-1/export" in url:
            assert request.url.params.get("mimeType") == "text/csv"
            return httpx.Response(200, text="col1,col2\n1,2\n")
        if "/drive/v3/files/sheet-1" in url:
            return httpx.Response(
                200,
                json={
                    "id": "sheet-1",
                    "name": "Budget 2026",
                    "mimeType": "application/vnd.google-apps.spreadsheet",
                },
            )
        if "/drive/v3/files" in url:
            captured_q.append(request.url.params.get("q", ""))
            return httpx.Response(200, json={"files": []})
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        await _seed_drive_oauth(app, cfg, uid, access_token=secret_tok)

        s_res = await client.get(
            "/api/v1/drive/files",
            params={"q": r"a\b'c", "mime_type": "text/plain"},
            headers=headers,
        )
        assert s_res.status_code == 200
        assert r"a\\b\'c" in captured_q[0]
        assert "mimeType = 'text/plain'" in captured_q[0]

        sh_res = await client.get("/api/v1/drive/files/sheet-1", headers=headers)
        assert sh_res.status_code == 200, sh_res.text
        assert sh_res.json()["content_text"] == "col1,col2\n1,2\n"

        force_401 = True
        unauth_res = await client.get("/api/v1/drive/files", headers=headers)
        assert unauth_res.status_code == 401
        assert unauth_res.json()["error"]["code"] == "INTEGRATION_REAUTH_REQUIRED"
        assert secret_tok not in unauth_res.text


@pytest.mark.asyncio
async def test_holdout_notion_oauth2_untitled_fallback_and_truncation(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db_path = tmp_path / "holdout_notion.db"
    oauth_tok = "notion-oauth-tok-5544"

    def _handler(request: httpx.Request) -> httpx.Response:
        assert request.headers.get("Authorization") == f"Bearer {oauth_tok}"
        url = str(request.url)
        if "/v1/pages/pg-long" in url:
            return httpx.Response(
                200,
                json={"object": "page", "id": "pg-long", "properties": {}},
            )
        if "/v1/blocks/pg-long/children" in url:
            return httpx.Response(
                200,
                json={
                    "results": [
                        {
                            "type": "quote",
                            "quote": {"rich_text": [{"plain_text": "Key quote"}]},
                        },
                        {
                            "type": "code",
                            "code": {
                                "language": "python",
                                "rich_text": [{"plain_text": "print('ok')"}],
                            },
                        },
                        {
                            "type": "paragraph",
                            "paragraph": {"rich_text": [{"plain_text": "X" * 9000}]},
                        },
                    ]
                },
            )
        return httpx.Response(404)

    _patch_httpx(monkeypatch, _handler)

    async for client, app, cfg in _make_app_client(db_path):
        headers, uid = await _setup_owner(client)
        async with app.state.db_session_factory() as db:  # type: ignore[attr-defined]
            db.add(
                IntegrationConnection(
                    user_id=uid,
                    provider="notion",
                    auth_type="oauth2",
                    status="connected",
                    account_label="Notion OAuth",
                    scopes_json=[],
                    encrypted_credentials=encrypt_secret(
                        json.dumps({"access_token": oauth_tok, "token_type": "bearer"}),
                        cfg.jarvis_encryption_key,
                    ),
                    expires_at=None,
                )
            )
            await db.commit()

        res = await client.get("/api/v1/notion/pages/pg-long", headers=headers)
        assert res.status_code == 200, res.text
        data = res.json()
        assert data["page"]["title"] == "(Untitled)"
        assert "> Key quote" in data["content_text"]
        assert "```python" in data["content_text"]
        assert data["truncated"] is True
        assert len(data["content_text"]) == 8000


@pytest.mark.asyncio
async def test_holdout_drive_and_notion_tools_reject_blank_ids_cleanly(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "holdout_blank.db"
    async for client, app, cfg in _make_app_client(db_path):
        _headers, uid = await _setup_owner(client)
        async with app.state.db_session_factory() as db:  # type: ignore[attr-defined]
            r_drive = await dispatch_tool_call(
                db, uid, tool_name="read_drive_file", arguments={"file_id": "   "}, settings=cfg
            )
            assert r_drive.state == "failed" and r_drive.proposal is None

            r_notion = await dispatch_tool_call(
                db, uid, tool_name="read_notion_page", arguments={"page_id": ""}, settings=cfg
            )
            assert r_notion.state == "failed" and r_notion.proposal is None
