import json
import os
import shutil
import sqlite3
import subprocess
import sys
import time
from collections.abc import AsyncGenerator, Iterator
from contextlib import closing
from datetime import UTC, datetime, timedelta
from pathlib import Path

import httpx
import pytest
import pytest_asyncio
from httpx import ASGITransport, AsyncClient
from sqlalchemy import update
from sqlalchemy.ext.asyncio import AsyncSession

from app import on_device
from app.core.config import Settings
from app.core.database import build_engine, build_session_factory, get_db_session
from app.main import create_app
from app.models.routine import Routine
from app.schemas.auth import OnDeviceSignInRequest
from app.services.auth import sign_in_on_device
from app.services.preference import get_or_create_preference
from app.services.routine_scheduler import get_next_wake_up, run_due_scheduled_routines
from tests.conftest import copy_migrated_db

_BACKEND_DIR = Path(__file__).resolve().parents[1]
_MIGRATIONS = _BACKEND_DIR / "alembic"
_APP_KEY = "k" * 40
_KEY_HEADER = {"X-Jarvis-App-Key": _APP_KEY}
_SIGN_IN = "/api/v1/auth/on-device"


def _settings(database: Path, **values: object) -> Settings:
    return Settings(
        database_url=f"sqlite+aiosqlite:///{database.as_posix()}",
        jarvis_env="test",
        jarvis_jwt_secret="on-device-test-secret-0123456789",
        jarvis_encryption_key="on-device-test-encryption-key",
        **values,  # type: ignore[arg-type]
    )


async def _client(settings: Settings) -> AsyncGenerator[AsyncClient, None]:
    application = create_app(settings=settings)

    async def session() -> AsyncGenerator[object, None]:
        async with application.state.db_session_factory() as db:
            yield db

    application.dependency_overrides[get_db_session] = session
    transport = ASGITransport(app=application)
    async with AsyncClient(transport=transport, base_url="http://127.0.0.1") as client:
        yield client
    await application.state.db_engine.dispose()


@pytest_asyncio.fixture
async def phone(tmp_path: Path) -> AsyncGenerator[AsyncClient, None]:
    copy_migrated_db(tmp_path / "phone.db")
    settings = _settings(tmp_path / "phone.db", jarvis_on_device=True, jarvis_app_key=_APP_KEY)
    async for client in _client(settings):
        yield client


@pytest.mark.parametrize("app_key", ["", "short"])
def test_the_mode_does_not_start_without_a_strong_app_key(tmp_path: Path, app_key: str) -> None:
    settings = _settings(tmp_path / "a.db", jarvis_on_device=True, jarvis_app_key=app_key)
    with pytest.raises(RuntimeError, match="JARVIS_APP_KEY"):
        create_app(settings=settings)


@pytest.mark.parametrize(
    ("method", "path"),
    [
        ("GET", "/api/v1/auth/status"),
        ("POST", "/api/v1/auth/on-device"),
        ("POST", "/api/v1/auth/setup"),
        ("GET", "/api/v1/tasks"),
        ("GET", "/openapi.json"),
        ("GET", "/health/"),
        ("GET", "/no-such-page"),
        ("OPTIONS", "/api/v1/tasks"),
    ],
)
@pytest.mark.parametrize("headers", [{}, {"X-Jarvis-App-Key": "wrong"}])
async def test_requests_without_the_app_key_are_refused(
    phone: AsyncClient, method: str, path: str, headers: dict[str, str]
) -> None:
    response = await phone.request(method, path, headers=headers)
    assert response.status_code == 403
    assert response.json()["error"]["code"] == "APP_KEY_REQUIRED"


async def test_a_web_page_gets_no_cors_permission(phone: AsyncClient) -> None:
    response = await phone.get("/health", headers={"Origin": "https://example.com"})
    assert response.status_code == 200
    assert "access-control-allow-origin" not in response.headers


async def test_the_oauth_callback_stays_reachable_but_checks_its_state(phone: AsyncClient) -> None:
    response = await phone.get(
        "/api/v1/integrations/google/callback", params={"state": "forged", "code": "x"}
    )
    assert response.status_code in {400, 401}
    assert response.json()["error"]["code"] != "APP_KEY_REQUIRED"


async def test_sign_in_creates_one_owner_and_finds_it_again(phone: AsyncClient) -> None:
    first = await phone.post(_SIGN_IN, json={"username": " Ayu "}, headers=_KEY_HEADER)
    assert first.status_code == 200
    assert first.json()["user"]["username"] == "Ayu"
    assert first.json()["user"]["role"] == "owner"

    again = await phone.post(_SIGN_IN, json={}, headers=_KEY_HEADER)
    assert again.json()["user"]["id"] == first.json()["user"]["id"]
    assert again.json()["user"]["username"] == "Ayu"

    # Both sessions work: the app and its background job sign in separately.
    for signed_in in (first, again):
        headers = _KEY_HEADER | {"Authorization": f"Bearer {signed_in.json()['access_token']}"}
        assert (await phone.get("/api/v1/auth/me", headers=headers)).status_code == 200
        refreshed = await phone.post(
            "/api/v1/auth/refresh",
            json={"refresh_token": signed_in.json()["refresh_token"]},
            headers=_KEY_HEADER,
        )
        assert refreshed.status_code == 200


async def test_sign_in_without_a_name_and_a_later_rename(phone: AsyncClient) -> None:
    first = await phone.post(_SIGN_IN, json={}, headers=_KEY_HEADER)
    assert first.json()["user"]["username"] == "Owner"
    renamed = await phone.post(_SIGN_IN, json={"username": "Budi"}, headers=_KEY_HEADER)
    assert renamed.json()["user"]["id"] == first.json()["user"]["id"]
    assert renamed.json()["user"]["username"] == "Budi"


async def test_a_blank_name_is_refused(phone: AsyncClient) -> None:
    response = await phone.post(_SIGN_IN, json={"username": "  "}, headers=_KEY_HEADER)
    assert response.status_code == 422


async def test_the_app_key_alone_does_not_open_the_data(phone: AsyncClient) -> None:
    assert (await phone.get("/api/v1/tasks", headers=_KEY_HEADER)).status_code == 401


async def test_a_normal_server_has_no_sign_in_without_password(tmp_path: Path) -> None:
    copy_migrated_db(tmp_path / "server.db")
    async for client in _client(_settings(tmp_path / "server.db")):
        response = await client.post("/api/v1/auth/on-device", json={}, headers=_KEY_HEADER)
        assert response.status_code == 404
        assert response.json()["error"]["code"] == "NOT_ON_DEVICE"
        assert (await client.get("/api/v1/auth/status")).json()["needs_setup"] is True


# The launcher only ever uses SQLite, whichever database the rest of the suite runs on.
@pytest.fixture
def launcher_env(tmp_path: Path) -> dict[str, str]:
    return os.environ | {
        "JARVIS_DATA_DIR": str(tmp_path / "data"),
        "JARVIS_MIGRATIONS_DIR": str(_MIGRATIONS),
        "JARVIS_JWT_SECRET": "on-device-test-secret-0123456789",
        "JARVIS_ENCRYPTION_KEY": "on-device-test-encryption-key",
        "JARVIS_START_ID": "start-1",
        "JARVIS_ROUTINE_SCHEDULER_ENABLED": "false",
        "PYTHONPATH": str(_BACKEND_DIR),
    }


class _Launcher:
    def __init__(self, env: dict[str, str]) -> None:
        self.data = Path(env["JARVIS_DATA_DIR"])
        self.process = subprocess.Popen(
            [sys.executable, "-c", "from app.on_device import run; run()"],
            cwd=self.data.parent,
            env=env,
            stderr=subprocess.PIPE,
        )

    def wait_until_ready(self) -> httpx.Client:
        deadline = time.monotonic() + 60
        while time.monotonic() < deadline:
            assert self.process.poll() is None, self.process.stderr.read().decode()
            try:
                address = json.loads((self.data / "server.json").read_text())
                assert address["start_id"] == "start-1"
                client = httpx.Client(
                    base_url=f"http://127.0.0.1:{address['port']}",
                    headers={"X-Jarvis-App-Key": address["app_key"]},
                )
                client.get("/health").raise_for_status()
                return client
            except (OSError, httpx.HTTPError):
                time.sleep(0.05)
        raise AssertionError("The server did not start")

    def stop(self) -> None:
        if self.process.returncode is None:
            self.process.kill()
            self.process.communicate()


@pytest.fixture
def launchers() -> Iterator[list[_Launcher]]:
    started: list[_Launcher] = []
    yield started
    for launcher in started:
        launcher.stop()


def test_data_survives_a_killed_app(launcher_env: dict[str, str], launchers: list) -> None:
    keys = set()
    for expected in (0, 1):
        launchers.append(_Launcher(launcher_env))
        with closing(launchers[-1].wait_until_ready()) as client:
            keys.add(client.headers["X-Jarvis-App-Key"])
            token = client.post("/api/v1/auth/on-device", json={}).json()["access_token"]
            client.headers["Authorization"] = f"Bearer {token}"
            assert client.get("/api/v1/tasks").json()["total"] == expected
            assert client.post("/api/v1/tasks", json={"title": "Buy milk"}).status_code == 201
        launchers[-1].stop()
    assert len(keys) == 2, "Each start needs its own app key"
    assert not (launchers[-1].data / "jarvis.db.new").exists()


def test_data_from_a_newer_app_is_left_alone(launcher_env: dict[str, str]) -> None:
    data = Path(launcher_env["JARVIS_DATA_DIR"])
    data.mkdir()
    with closing(sqlite3.connect(data / "jarvis.db")) as db:
        db.execute("CREATE TABLE alembic_version (version_num TEXT)")
        db.execute("INSERT INTO alembic_version VALUES ('9999')")
        db.commit()
    before = (data / "jarvis.db").read_bytes()

    launcher = _Launcher(launcher_env)
    launcher.process.communicate(timeout=60)
    assert launcher.process.returncode != 0
    error = json.loads((data / "server-error.json").read_text())
    assert "newer version" in error["message"]
    assert error["start_id"] == "start-1"
    assert not (data / "server.json").exists()
    assert (data / "jarvis.db").read_bytes() == before


def _migrate(database: Path, migrations: Path = _MIGRATIONS) -> bool:
    # Alembic starts an event loop of its own, so it runs outside the one of the test.
    code = (
        "import sys; from pathlib import Path; from app.on_device import prepare_database;"
        "print(prepare_database(Path(sys.argv[1]), Path(sys.argv[2])))"
    )
    env = os.environ | {
        "DATABASE_URL": f"sqlite+aiosqlite:///{database.as_posix()}",
        "PYTHONPATH": str(_BACKEND_DIR),
    }
    done = subprocess.run(
        [sys.executable, "-c", code, str(database), str(migrations)],
        cwd=database.parent, env=env, capture_output=True, text=True, check=False,
    )
    if done.returncode:
        raise RuntimeError(done.stderr)
    return done.stdout.strip() == "True"


def _older_migrations(target: Path, last: str) -> Path:
    shutil.copytree(_MIGRATIONS, target, ignore=shutil.ignore_patterns("__pycache__"))
    for script in (target / "versions").glob("*.py"):
        if script.name[:4] > last:
            script.unlink()
    return target


def test_an_older_database_is_upgraded_with_its_data(tmp_path: Path) -> None:
    database = tmp_path / "jarvis.db"
    assert _migrate(database, _older_migrations(tmp_path / "old", "0007")) is True
    with closing(sqlite3.connect(database)) as db:
        db.execute(
            "INSERT INTO users"
            " (id, email, username, password_hash, role, is_active, created_at, updated_at)"
            " VALUES ('u1', 'a@b.co', 'ayu', 'x', 'owner', 1, '2026-01-01', '2026-01-01')"
        )
        db.commit()
    # What an upgrade that Android interrupted leaves behind.
    (tmp_path / "jarvis.db.new").write_bytes(b"half written")

    assert _migrate(database) is True
    assert _migrate(database) is False
    with closing(sqlite3.connect(database)) as db:
        assert db.execute("SELECT username FROM users").fetchall() == [("ayu",)]
        assert db.execute("SELECT version_num FROM alembic_version").fetchone() == (
            on_device._read_revisions(_MIGRATIONS)[1],
        )


def test_a_failed_upgrade_leaves_the_database_as_it_was(tmp_path: Path) -> None:
    database = tmp_path / "jarvis.db"
    assert _migrate(database, _older_migrations(tmp_path / "old", "0007")) is True
    before = database.read_bytes()
    broken = _older_migrations(tmp_path / "broken", "0008")
    script = next((broken / "versions").glob("0008*.py"))
    script.write_text(
        script.read_text(encoding="utf-8").replace(
            "def downgrade()", "    raise ValueError('broken')\n\n\ndef downgrade()"
        ),
        encoding="utf-8",
    )
    with pytest.raises(RuntimeError, match="broken"):
        _migrate(database, broken)
    assert database.read_bytes() == before


def test_the_error_file_does_not_repeat_the_text_of_unknown_errors() -> None:
    try:
        raise ValueError("salary 9000000")
    except ValueError as error:
        described = on_device._describe_failure(error)
    assert described["type"] == "ValueError"
    assert "9000000" not in json.dumps(described)


# Wednesday 2026-12-23 in Asia/Jakarta, seven hours ahead of UTC.
def _wib(hour: int, minute: int = 0, day: int = 23) -> datetime:
    return datetime(2026, 12, day, hour, minute, tzinfo=UTC) - timedelta(hours=7)


@pytest_asyncio.fixture
async def planned(tmp_path: Path) -> AsyncGenerator[tuple[AsyncSession, Settings, str], None]:
    """A phone whose owner has a routine at 08:00, made the day before."""
    copy_migrated_db(tmp_path / "phone.db")
    settings = _settings(tmp_path / "phone.db", jarvis_on_device=True, jarvis_app_key=_APP_KEY)
    engine = build_engine(settings)
    async with build_session_factory(engine)() as db:
        signed_in = await sign_in_on_device(db, OnDeviceSignInRequest(), settings)
        assert signed_in.user is not None
        (await get_or_create_preference(db, signed_in.user.id)).timezone = "Asia/Jakarta"
        db.add(
            Routine(
                id="r1",
                user_id=signed_in.user.id,
                name="Morning",
                trigger_type="schedule",
                schedule_time="08:00",
                steps_json=[{"step_type": "summarize_tasks", "config": {}}],
                created_at=_wib(20, day=22),
                updated_at=_wib(20, day=22),
            )
        )
        await db.commit()
        yield db, settings, signed_in.user.id
    await engine.dispose()


async def test_a_missed_routine_runs_once_later_that_day(planned: tuple) -> None:
    db, settings, _ = planned
    assert await run_due_scheduled_routines(db, settings, now_utc=_wib(7, 59)) == []
    runs = await run_due_scheduled_routines(db, settings, now_utc=_wib(13))
    assert [run.routine_id for run in runs] == ["r1"]
    assert await run_due_scheduled_routines(db, settings, now_utc=_wib(14)) == []


async def test_a_routine_missed_yesterday_waits_for_its_time(planned: tuple) -> None:
    db, settings, _ = planned
    assert await run_due_scheduled_routines(db, settings, now_utc=_wib(1, day=24)) == []


async def test_a_routine_changed_after_its_time_did_not_miss_it(planned: tuple) -> None:
    db, settings, user_id = planned
    await db.execute(update(Routine).values(updated_at=_wib(12)))
    await db.commit()
    assert await run_due_scheduled_routines(db, settings, now_utc=_wib(13)) == []
    assert await get_next_wake_up(db, user_id, now_utc=_wib(13)) == _wib(0, day=24)


async def test_a_server_does_not_catch_up(planned: tuple) -> None:
    db, settings, _ = planned
    server = settings.model_copy(update={"jarvis_on_device": False})
    assert await run_due_scheduled_routines(db, server, now_utc=_wib(13)) == []


async def test_quiet_hours_only_delay_a_routine(planned: tuple) -> None:
    db, settings, user_id = planned
    preference = await get_or_create_preference(db, user_id)
    preference.quiet_hours_json = {"enabled": True, "start": "07:00", "end": "09:00"}
    await db.commit()
    assert await run_due_scheduled_routines(db, settings, now_utc=_wib(8, 30)) == []
    assert await get_next_wake_up(db, user_id, now_utc=_wib(8, 30)) == _wib(8, 30)
    assert len(await run_due_scheduled_routines(db, settings, now_utc=_wib(9))) == 1


async def test_the_next_wake_up_is_the_next_routine_or_midnight(planned: tuple) -> None:
    db, settings, user_id = planned
    assert await get_next_wake_up(db, user_id, now_utc=_wib(6)) == _wib(8)
    await run_due_scheduled_routines(db, settings, now_utc=_wib(8))
    assert await get_next_wake_up(db, user_id, now_utc=_wib(9)) == _wib(0, day=24)
    # Thursday only: nothing on Wednesday but the change of the day.
    await db.execute(update(Routine).values(schedule_days=[3], last_run_at=None))
    await db.commit()
    assert await get_next_wake_up(db, user_id, now_utc=_wib(6)) == _wib(0, day=24)


async def test_device_work_records_missed_recurring_transactions(phone: AsyncClient) -> None:
    token = (await phone.post(_SIGN_IN, json={}, headers=_KEY_HEADER)).json()["access_token"]
    headers = _KEY_HEADER | {"Authorization": f"Bearer {token}"}
    start = (datetime.now(UTC) - timedelta(days=2)).date().isoformat()
    created = await phone.post(
        "/api/v1/finance/recurring",
        json={
            "tx_type": "expense",
            "amount": 5000,
            "description": "Coffee",
            "frequency": "daily",
            "start_date": start,
        },
        headers=headers,
    )
    assert created.status_code == 201, created.text
    first = await phone.post("/api/v1/routines/device-work", headers=headers)
    assert first.status_code == 200
    listed = await phone.get("/api/v1/finance/transactions", headers=headers)
    assert listed.json()["total"] == 3
    again = (await phone.post("/api/v1/routines/device-work", headers=headers)).json()
    assert again["transactions_created"] == 0
    assert datetime.fromisoformat(again["next_wake_up_at"]) > datetime.now(UTC)


async def test_device_work_is_not_offered_by_a_server(tmp_path: Path) -> None:
    copy_migrated_db(tmp_path / "server.db")
    async for client in _client(_settings(tmp_path / "server.db")):
        body = {"username": "ayu", "email": "a@b.co", "password": "password-1"}
        token = (await client.post("/api/v1/auth/setup", json=body)).json()["access_token"]
        response = await client.post(
            "/api/v1/routines/device-work", headers={"Authorization": f"Bearer {token}"}
        )
        assert response.status_code == 404
