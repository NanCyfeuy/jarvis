"""Run the server inside the Android app, for the phone's owner only.

The app sets JARVIS_DATA_DIR, JARVIS_MIGRATIONS_DIR, JARVIS_JWT_SECRET, and JARVIS_ENCRYPTION_KEY,
then reads the address and the app key from server.json in the data directory. When the start
fails, server-error.json says why. Both repeat JARVIS_START_ID, so that the app can tell them
from files that an earlier process left behind.

Every import here delays the app's start, so heavy modules are loaded where they are needed.
"""

import json
import os
import re
import secrets
import shutil
import socket
import sqlite3
import traceback
from contextlib import closing
from pathlib import Path

# A restored backup waits next to the database under this name until the next start.
RESTORE_SUFFIX = ".restore"
# The data that a backup replaced, kept until the server has started with the backup.
_REPLACED_SUFFIX = ".replaced"

_REVISION = re.compile(r"^(down_)?revision\b[^=\n]*=\s*(.+)$", re.MULTILINE)


class StartError(RuntimeError):
    """A failure whose text is written for the user and holds none of their data."""


def _write_json(path: Path, content: dict[str, object]) -> None:
    # Replaced in one step, so a reader never sees half a file.
    partial = path.with_name(path.name + ".tmp")
    partial.write_text(json.dumps(content), encoding="utf-8")
    partial.replace(path)


def _read_revisions(migrations_dir: Path) -> tuple[set[str], str]:
    """Return every known revision and the newest one, without loading Alembic."""
    known: set[str] = set()
    parents: set[str] = set()
    for script in (migrations_dir / "versions").glob("*.py"):
        for down, value in _REVISION.findall(script.read_text(encoding="utf-8")):
            (parents if down else known).update(re.findall(r"[\"']([^\"']+)[\"']", value))
    heads = known - parents
    if len(heads) != 1:
        raise RuntimeError(f"Expected one newest migration, found {len(heads)}")
    return known, heads.pop()


def _current_revision(database: Path) -> str | None:
    with closing(sqlite3.connect(database)) as connection:
        found = connection.execute(
            "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'alembic_version'"
        ).fetchone()
        if found is None:
            return None
        row = connection.execute("SELECT version_num FROM alembic_version").fetchone()
    return row[0] if row else None


def prepare_database(database: Path, migrations_dir: Path) -> bool:
    """Bring the database to the newest schema. Return whether migrations ran.

    They run on a copy that replaces the database at the end. SQLite cannot roll every schema
    change back, and Android may end the app at any moment.
    """
    known, newest = _read_revisions(migrations_dir)
    if database.exists():
        current = _current_revision(database)
        if current == newest:
            return False
        if current is not None and current not in known:
            raise StartError(
                "The data on this phone was saved by a newer version of JARVIS. "
                "Install the newest version to open it."
            )

    from alembic.config import Config

    # Builds the app's engine from the real DATABASE_URL, before the lines below change it.
    import app.core.database  # noqa: F401
    from alembic import command

    working_copy = database.with_name(database.name + ".new")
    for leftover in (working_copy, working_copy.with_name(working_copy.name + "-journal")):
        leftover.unlink(missing_ok=True)
    if database.exists():
        with (
            closing(sqlite3.connect(database)) as source,
            closing(sqlite3.connect(working_copy)) as target,
        ):
            source.backup(target)

    config = Config()
    config.set_main_option("script_location", str(migrations_dir).replace("%", "%%"))
    real_url = os.environ.get("DATABASE_URL")
    os.environ["DATABASE_URL"] = f"sqlite+aiosqlite:///{working_copy.as_posix()}"
    try:
        command.upgrade(config, "head")
    finally:
        if real_url is None:
            del os.environ["DATABASE_URL"]
        else:
            os.environ["DATABASE_URL"] = real_url
    working_copy.replace(database)
    return True


def _move_database(source: Path, target: Path) -> None:
    # An unfinished change waits in the journal. It belongs to its own database only.
    journal = source.with_name(source.name + "-journal")
    target_journal = target.with_name(target.name + "-journal")
    target_journal.unlink(missing_ok=True)
    if journal.exists():
        journal.replace(target_journal)
    source.replace(target)


def _apply_restore(database: Path) -> None:
    restored = database.with_name(database.name + RESTORE_SUFFIX)
    if restored.exists():
        if database.exists():
            _move_database(database, database.with_name(database.name + _REPLACED_SUFFIX))
        _move_database(restored, database)


def _undo_restore(database: Path) -> None:
    replaced = database.with_name(database.name + _REPLACED_SUFFIX)
    if replaced.exists():
        _move_database(replaced, database)


def _finish_restore(database: Path) -> None:
    replaced = database.with_name(database.name + _REPLACED_SUFFIX)
    replaced.with_name(replaced.name + "-journal").unlink(missing_ok=True)
    replaced.unlink(missing_ok=True)


def _describe_failure(error: BaseException) -> dict[str, object]:
    # The text of other errors can hold the user's data, such as the values of a failed query.
    message = str(error) if isinstance(error, StartError) else ""
    frames = traceback.extract_tb(error.__traceback__)
    return {
        "type": type(error).__name__,
        "message": message,
        "trace": [f"{Path(f.filename).name}:{f.lineno} {f.name}" for f in frames],
    }


def run() -> None:
    data_dir = Path(os.environ["JARVIS_DATA_DIR"])
    start_id = os.environ.get("JARVIS_START_ID", "")
    data_dir.mkdir(parents=True, exist_ok=True)
    address_file = data_dir / "server.json"
    error_file = data_dir / "server-error.json"
    address_file.unlink(missing_ok=True)
    error_file.unlink(missing_ok=True)
    database = data_dir / "jarvis.db"
    started = False
    try:
        if shutil.disk_usage(data_dir).free < 20 * 1024 * 1024:
            raise StartError("The phone is almost full. Free at least 20 MB, then try again.")
        app_key = secrets.token_urlsafe(32)
        os.environ.update(
            DATABASE_URL=f"sqlite+aiosqlite:///{database.as_posix()}",
            JARVIS_ENV="production",
            JARVIS_ON_DEVICE="true",
            JARVIS_APP_KEY=app_key,
        )
        _apply_restore(database)
        prepare_database(database, Path(os.environ["JARVIS_MIGRATIONS_DIR"]))

        import uvicorn

        from app.main import app

        class Server(uvicorn.Server):
            async def startup(self, sockets: list[socket.socket] | None = None) -> None:
                nonlocal started
                await super().startup(sockets)
                if self.started:
                    started = True
                    _finish_restore(database)

        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as listener:
            listener.bind(("127.0.0.1", 0))  # A fixed port could be taken by another app first.
            server = Server(uvicorn.Config(app, log_level="warning", access_log=False))
            _write_json(
                address_file,
                {"start_id": start_id, "port": listener.getsockname()[1], "app_key": app_key},
            )
            server.run(sockets=[listener])
            if not started:
                raise RuntimeError("The server stopped while it was starting")
    except BaseException as error:
        if not started:
            _undo_restore(database)
        _write_json(error_file, {"start_id": start_id, **_describe_failure(error)})
        raise
    finally:
        address_file.unlink(missing_ok=True)
