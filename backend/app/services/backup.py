"""Encrypted backup files of an on-device database.

Layout: MAGIC, one line of JSON (key derivation settings, not secret), then the content under
AES-256-GCM with the first two parts as associated data. The content is compressed: one line of
JSON with the key of the stored API keys and accounts, then the SQLite file.
"""

import json
import os
import sqlite3
import tempfile
import zlib
from contextlib import closing
from datetime import UTC, datetime
from pathlib import Path

from argon2.low_level import Type, hash_secret_raw
from cryptography.exceptions import InvalidTag
from cryptography.fernet import InvalidToken
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

from app.core.security import decrypt_secret, encrypt_secret
from app.on_device import RESTORE_SUFFIX, StartError, prepare_database

MAGIC = b"JARVIS-BACKUP-1\n"
MIN_PASSWORD_LENGTH = 8
MAX_DATABASE_BYTES = 256 * 1024 * 1024
_NONCE_BYTES = 12
_SALT_BYTES = 16
# About a tenth of a second on a phone, and too much memory to guess on many cores at once.
_TIME_COST = 3
_MEMORY_KIB = 64 * 1024
_LANES = 4
# Every column that encrypt_secret() writes.
_SECRET_COLUMNS = (
    ("llm_configs", "encrypted_api_key"),
    ("integration_connections", "encrypted_credentials"),
)


class BackupError(ValueError):
    """A problem with a backup file, told in a sentence for the user."""

    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code


_DAMAGED = ("BACKUP_DAMAGED", "This is not a complete JARVIS backup file.")


def _derive_key(password: str, salt: bytes, header: dict[str, object]) -> bytes:
    return hash_secret_raw(
        password.encode("utf-8"),
        salt,
        time_cost=int(str(header["time_cost"])),
        memory_cost=int(str(header["memory_kib"])),
        parallelism=int(str(header["lanes"])),
        hash_len=32,
        type=Type.ID,
    )


def _copy_database(source: Path, target: Path) -> None:
    # The backup API gives a consistent copy while the server goes on writing.
    with closing(sqlite3.connect(source)) as from_db, closing(sqlite3.connect(target)) as to_db:
        from_db.backup(to_db)
        # Sessions are of no use on another phone.
        to_db.execute("DELETE FROM refresh_tokens")
        to_db.commit()
        to_db.execute("VACUUM")


def create_backup(database: Path, encryption_key: str, password: str) -> bytes:
    with tempfile.TemporaryDirectory(dir=database.parent, prefix="backup-") as folder:
        copy = Path(folder) / "copy.db"
        _copy_database(database, copy)
        content = zlib.compress(
            json.dumps({"encryption_key": encryption_key}).encode() + b"\n" + copy.read_bytes(), 6
        )
    salt, nonce = os.urandom(_SALT_BYTES), os.urandom(_NONCE_BYTES)
    header = {
        "created_at": datetime.now(UTC).isoformat(timespec="seconds"),
        "salt": salt.hex(),
        "nonce": nonce.hex(),
        "time_cost": _TIME_COST,
        "memory_kib": _MEMORY_KIB,
        "lanes": _LANES,
    }
    start = MAGIC + json.dumps(header).encode() + b"\n"
    return start + AESGCM(_derive_key(password, salt, header)).encrypt(nonce, content, start)


def _open_backup(backup: bytes, password: str) -> tuple[str, bytes]:
    """Return the encryption key and the SQLite file in a backup."""
    header_end = backup.find(b"\n", len(MAGIC))
    if not backup.startswith(MAGIC) or header_end < 0:
        raise BackupError(*_DAMAGED)
    start = backup[: header_end + 1]
    try:
        header = json.loads(start[len(MAGIC) :])
        salt, nonce = bytes.fromhex(header["salt"]), bytes.fromhex(header["nonce"])
        # A forged file must not use up the memory of the phone.
        if (
            header["memory_kib"] > 4 * _MEMORY_KIB
            or header["time_cost"] > 4 * _TIME_COST
            or header["lanes"] > 4 * _LANES
        ):
            raise BackupError(*_DAMAGED)
        key = _derive_key(password, salt, header)
        content = AESGCM(key).decrypt(nonce, backup[header_end + 1 :], start)
    except InvalidTag as error:
        raise BackupError(
            "BACKUP_NOT_OPENED", "The password is wrong, or the file is damaged."
        ) from error
    except BackupError:
        raise
    except Exception as error:
        raise BackupError(*_DAMAGED) from error

    unpacker = zlib.decompressobj()
    plain = unpacker.decompress(content, MAX_DATABASE_BYTES)
    if not unpacker.eof:
        raise BackupError("BACKUP_TOO_LARGE", "This backup is too large for a phone.")
    secrets_line, _, database = plain.partition(b"\n")
    return json.loads(secrets_line)["encryption_key"], database


def _use_encryption_key(database: Path, old_key: str, new_key: str) -> None:
    with closing(sqlite3.connect(database)) as db:
        for table, column in _SECRET_COLUMNS:
            rows = db.execute(f"SELECT id, {column} FROM {table}").fetchall()  # noqa: S608
            for row_id, encrypted in rows:
                if not encrypted:
                    continue
                try:
                    plain = decrypt_secret(encrypted, old_key)
                except InvalidToken:
                    continue  # It was unreadable before the backup, too.
                db.execute(
                    f"UPDATE {table} SET {column} = ? WHERE id = ?",  # noqa: S608
                    (encrypt_secret(plain, new_key), row_id),
                )
        db.commit()


def stage_restore(
    backup: bytes, password: str, database: Path, encryption_key: str, migrations_dir: Path
) -> None:
    """Check a backup completely, then leave its data for the next start to use.

    Until that start, and when this raises, the current data stays as it is.
    """
    old_key, content = _open_backup(backup, password)
    with tempfile.TemporaryDirectory(dir=database.parent, prefix="restore-") as folder:
        copy = Path(folder) / "copy.db"
        copy.write_bytes(content)
        try:
            with closing(sqlite3.connect(copy)) as db:
                healthy = db.execute("PRAGMA integrity_check").fetchone() == ("ok",)
                owners = db.execute("SELECT count(*) FROM users WHERE role = 'owner'").fetchone()
        except sqlite3.DatabaseError as error:
            raise BackupError(*_DAMAGED) from error
        if not healthy or owners == (0,):
            raise BackupError(*_DAMAGED)
        try:
            prepare_database(copy, migrations_dir)
        except StartError as error:
            raise BackupError(
                "BACKUP_TOO_NEW",
                "This backup was made by a newer version of JARVIS. Update the app first.",
            ) from error
        _use_encryption_key(copy, old_key, encryption_key)
        copy.replace(database.with_name(database.name + RESTORE_SUFFIX))
