"""Make a backup file for the Android app from the SQLite database of a server.

    uv run python scripts/make_backup.py data/jarvis.db jarvis.jarvisbackup

Reads JARVIS_ENCRYPTION_KEY the way the server does and asks for a password. The database must hold
one account, because the app has one owner.
"""

import getpass
import sqlite3
import sys
from contextlib import closing
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.core.config import Settings  # noqa: E402
from app.services.backup import MIN_PASSWORD_LENGTH, create_backup  # noqa: E402


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    database, target = Path(sys.argv[1]), Path(sys.argv[2])
    if not database.is_file():
        sys.exit(f"No database at {database}")
    if target.exists():
        sys.exit(f"{target} already exists")
    with closing(sqlite3.connect(database)) as db:
        accounts = db.execute("SELECT count(*) FROM users").fetchone()[0]
    if accounts != 1:
        sys.exit(f"The database has {accounts} accounts, but the app takes exactly one")
    password = getpass.getpass("Password for the backup: ")
    if len(password) < MIN_PASSWORD_LENGTH or password != getpass.getpass("Again: "):
        sys.exit(f"Type the same password twice, at least {MIN_PASSWORD_LENGTH} characters")
    target.write_bytes(create_backup(database, Settings().jarvis_encryption_key, password))
    print(f"Wrote {target}")


if __name__ == "__main__":
    main()
