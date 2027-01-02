"""Backup files of the on-device database: export, restore, and what a bad file does."""

import base64
import json
import os
import sqlite3
from contextlib import closing
from pathlib import Path

import httpx
import pytest

from app.core.security import decrypt_secret, encrypt_secret
from app.services import backup as backup_service
from app.services.backup import BackupError, create_backup, stage_restore
from tests.conftest import TEST_POSTGRES_URL, copy_migrated_db
from tests.test_on_device import (  # noqa: F401
    _KEY_HEADER,
    _MIGRATIONS,
    _client,
    _Launcher,
    _settings,
    launcher_env,
    launchers,
    phone,
)

# Backups exist for the SQLite database of a phone only.
pytestmark = pytest.mark.skipif(bool(TEST_POSTGRES_URL), reason="needs SQLite files")

_PASSWORD = "sandi rahasia ✓"
_ENCODED = base64.b64encode(_PASSWORD.encode()).decode()


def _database(path: Path, key: str = "old-key") -> Path:
    copy_migrated_db(path)
    with closing(sqlite3.connect(path)) as db:
        db.execute(
            "INSERT INTO users"
            " (id, email, username, password_hash, role, is_active, created_at, updated_at)"
            " VALUES ('u1', 'a@b.co', 'ayu', 'x', 'owner', 1, '2026-01-01', '2026-01-01')"
        )
        db.execute(
            "INSERT INTO habits (id, user_id, name, icon, color, weekdays, share_with_ai,"
            " start_date, created_at, updated_at) VALUES ('h1', 'u1', 'Run', 'bike', 'red',"
            " '[1]', 0, '2026-01-01', '2026-01-01', '2026-01-01')"
        )
        db.execute(
            "INSERT INTO refresh_tokens (id, user_id, token_hash, expires_at,"
            " created_at, updated_at)"
            " VALUES ('t1', 'u1', 'h', '2030-01-01', '2026-01-01', '2026-01-01')"
        )
        db.executemany(
            "INSERT INTO llm_configs (id, user_id, slot, provider, model_name, encrypted_api_key,"
            " is_active, created_at, updated_at)"
            " VALUES (?, 'u1', ?, 'openai', 'm', ?, 1, '2026-01-01', '2026-01-01')",
            [
                ("c1", "fast", encrypt_secret("sk-one", key)),
                ("c2", "smart", encrypt_secret("sk-two", "lost-key")),
                ("c3", "vision", None),
            ],
        )
        db.execute(
            "INSERT INTO integration_connections (id, user_id, provider, auth_type, status,"
            " scopes_json, encrypted_credentials, created_at, updated_at)"
            " VALUES ('i1', 'u1', 'notion', 'token', 'connected', '[]', ?,"
            " '2026-01-01', '2026-01-01')",
            (encrypt_secret("ntn", key),),
        )
        db.commit()
    return path


def test_a_backup_opens_on_a_phone_with_another_key(tmp_path: Path) -> None:
    source = _database(tmp_path / "source.db")
    content = create_backup(source, "old-key", _PASSWORD)
    assert b"SQLite format" not in content
    assert b"old-key" not in content

    phone_dir = tmp_path / "phone"
    phone_dir.mkdir()
    database = phone_dir / "jarvis.db"
    database.write_bytes(b"current data")
    stage_restore(content, _PASSWORD, database, "new-key", _MIGRATIONS)
    assert database.read_bytes() == b"current data"
    assert sorted(p.name for p in phone_dir.iterdir()) == ["jarvis.db", "jarvis.db.restore"]
    with closing(sqlite3.connect(phone_dir / "jarvis.db.restore")) as db:
        keys = dict(db.execute("SELECT id, encrypted_api_key FROM llm_configs").fetchall())
        credentials = db.execute("SELECT encrypted_credentials FROM integration_connections")
        assert decrypt_secret(keys["c1"], "new-key") == "sk-one"
        assert decrypt_secret(credentials.fetchone()[0], "new-key") == "ntn"
        assert keys["c3"] is None
        assert db.execute("SELECT count(*) FROM refresh_tokens").fetchone() == (0,)
        assert db.execute("SELECT icon, color FROM habits").fetchall() == [("bike", "red")]


def test_every_encrypted_column_is_known() -> None:
    from app.models import Base

    found = {
        (table.name, column.name)
        for table in Base.metadata.tables.values()
        for column in table.columns
        if column.name.startswith("encrypted_")
    }
    assert found == set(backup_service._SECRET_COLUMNS)


def test_bad_files_change_nothing(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    content = create_backup(_database(tmp_path / "source.db"), "old-key", _PASSWORD)
    database = tmp_path / "jarvis.db"

    def refuse(changed: bytes, password: str = _PASSWORD) -> str:
        with pytest.raises(BackupError) as caught:
            stage_restore(changed, password, database, "new-key", _MIGRATIONS)
        return caught.value.code

    header_end = content.index(b"\n", len(backup_service.MAGIC))
    header = json.loads(content[len(backup_service.MAGIC) : header_end])
    greedy = json.dumps(header | {"memory_kib": 2**30}).encode()
    assert refuse(content, "wrong password") == "BACKUP_NOT_OPENED"
    assert refuse(content[:-1]) == "BACKUP_NOT_OPENED"
    assert refuse(content[:-1] + bytes([content[-1] ^ 1])) == "BACKUP_NOT_OPENED"
    assert refuse(content.replace(b"created_at", b"created_On", 1)) == "BACKUP_NOT_OPENED"
    assert refuse(b"") == "BACKUP_DAMAGED"
    assert refuse(b"PK\x03\x04 a zip file\n") == "BACKUP_DAMAGED"
    assert refuse(backup_service.MAGIC + b"[]\nx") == "BACKUP_DAMAGED"
    assert refuse(backup_service.MAGIC + greedy + content[header_end:]) == "BACKUP_DAMAGED"
    monkeypatch.setattr(backup_service, "MAX_DATABASE_BYTES", 1000)
    assert refuse(content) == "BACKUP_TOO_LARGE"
    assert not (tmp_path / "jarvis.db.restore").exists()


@pytest.mark.parametrize(
    ("change", "code"),
    [
        ("UPDATE alembic_version SET version_num = '9999'", "BACKUP_TOO_NEW"),
        ("UPDATE users SET role = 'member'", "BACKUP_DAMAGED"),
    ],
)
def test_data_the_app_cannot_use_is_refused(tmp_path: Path, change: str, code: str) -> None:
    source = _database(tmp_path / "source.db")
    with closing(sqlite3.connect(source)) as db:
        db.execute(change)
        db.commit()
    content = create_backup(source, "old-key", _PASSWORD)
    with pytest.raises(BackupError) as caught:
        stage_restore(content, _PASSWORD, tmp_path / "jarvis.db", "new-key", _MIGRATIONS)
    assert caught.value.code == code


async def test_a_backup_needs_a_sign_in_and_a_long_password(phone) -> None:  # noqa: F811
    body = {"password": _PASSWORD}
    assert (await phone.post("/api/v1/backup", json=body, headers=_KEY_HEADER)).status_code == 401
    signed_in = await phone.post("/api/v1/auth/on-device", json={}, headers=_KEY_HEADER)
    headers = _KEY_HEADER | {"Authorization": f"Bearer {signed_in.json()['access_token']}"}
    short = await phone.post("/api/v1/backup", json={"password": "short"}, headers=headers)
    assert short.status_code == 422
    made = await phone.post("/api/v1/backup", json=body, headers=headers)
    assert made.status_code == 200
    assert made.content.startswith(backup_service.MAGIC)
    assert ".jarvisbackup" in made.headers["content-disposition"]


async def test_a_server_has_no_backup_endpoints(tmp_path: Path) -> None:
    copy_migrated_db(tmp_path / "server.db")
    async for client in _client(_settings(tmp_path / "server.db")):
        for path in ("/api/v1/backup", "/api/v1/backup/restore"):
            response = await client.post(
                path, json={"password": _PASSWORD}, headers={"X-Backup-Password": _ENCODED}
            )
            assert response.status_code == 404
            assert response.json()["error"]["code"] == "NOT_ON_DEVICE"


def _sign_in(client: httpx.Client) -> str:
    signed_in = client.post("/api/v1/auth/on-device", json={}).json()
    client.headers["Authorization"] = f"Bearer {signed_in['access_token']}"
    return signed_in["user"]["username"]


def _restore(client: httpx.Client, content: bytes, password: str = _ENCODED) -> httpx.Response:
    return client.post(
        "/api/v1/backup/restore",
        content=content,
        headers={"X-Backup-Password": password, "Content-Type": "application/octet-stream"},
        timeout=60,
    )


def test_a_restored_backup_is_used_from_the_next_start(
    tmp_path: Path,
    launcher_env: dict[str, str],  # noqa: F811
    launchers: list,  # noqa: F811
) -> None:
    content = create_backup(_database(tmp_path / "source.db"), "old-key", _PASSWORD)
    launchers.append(_Launcher(launcher_env))
    data = launchers[-1].data
    with closing(launchers[-1].wait_until_ready()) as client:
        assert _sign_in(client) == "Owner"
        assert _restore(client, content, "%").status_code == 422
        wrong = _restore(client, content, base64.b64encode(b"wrong password").decode())
        assert wrong.status_code == 400
        assert wrong.json()["error"]["code"] == "BACKUP_NOT_OPENED"
        assert _restore(client, content).json() == {"status": "restart_required"}
        assert _sign_in(client) == "Owner"
    launchers[-1].stop()

    launchers.append(_Launcher(launcher_env))
    with closing(launchers[-1].wait_until_ready()) as client:
        assert _sign_in(client) == "ayu"
    assert not list(data.glob("jarvis.db.*"))


def test_a_backup_that_does_not_start_gives_the_old_data_back(
    launcher_env: dict[str, str],  # noqa: F811
    launchers: list,  # noqa: F811
) -> None:
    launchers.append(_Launcher(launcher_env))
    data = launchers[-1].data
    with closing(launchers[-1].wait_until_ready()) as client:
        _sign_in(client)
        assert client.post("/api/v1/tasks", json={"title": "Buy milk"}).status_code == 201
    launchers[-1].stop()
    (data / "jarvis.db.restore").write_bytes(b"not a database" * 100)

    failed = _Launcher(launcher_env)
    failed.process.communicate(timeout=60)
    assert failed.process.returncode != 0
    launchers.append(_Launcher(launcher_env))
    with closing(launchers[-1].wait_until_ready()) as client:
        _sign_in(client)
        assert client.get("/api/v1/tasks").json()["total"] == 1


def test_the_script_takes_a_server_with_one_account(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    from scripts import make_backup

    source, target = _database(tmp_path / "server.db"), tmp_path / "out.jarvisbackup"
    monkeypatch.setenv("JARVIS_ENCRYPTION_KEY", "old-key")
    monkeypatch.setattr("sys.argv", ["make_backup.py", str(source), str(target)])
    monkeypatch.setattr("getpass.getpass", lambda _prompt: _PASSWORD)
    make_backup.main()
    stage_restore(
        target.read_bytes(), _PASSWORD, tmp_path / "jarvis.db", "new-key", _MIGRATIONS
    )
    assert os.path.getsize(tmp_path / "jarvis.db.restore") > 0
    assert _PASSWORD not in capsys.readouterr().out

    target.unlink()
    with closing(sqlite3.connect(source)) as db:
        db.execute(
            "INSERT INTO users"
            " (id, email, username, password_hash, role, is_active, created_at, updated_at)"
            " VALUES ('u2', 'b@b.co', 'budi', 'x', 'member', 1, '2026-01-01', '2026-01-01')"
        )
        db.commit()
    with pytest.raises(SystemExit, match="2 accounts"):
        make_backup.main()
    assert not target.exists()
