import asyncio
import base64
import os
from datetime import UTC, datetime
from pathlib import Path
from typing import Annotated

from fastapi import APIRouter, Depends, Header, HTTPException, Request, Response, status

from app.api.deps import CurrentUserDep, SettingsDep
from app.schemas.backup import BackupRequest, RestoreResponse
from app.services.backup import MAX_DATABASE_BYTES, BackupError, create_backup, stage_restore

router = APIRouter(prefix="/backup", tags=["backup"])


def _on_device_database(settings: SettingsDep) -> Path:
    # On a shared server the file would hold the data of every user.
    if not settings.jarvis_on_device:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "NOT_ON_DEVICE",
                "message": "Backups are made by the operator of this server",
                "details": {},
            },
        )
    return Path(settings.database_url.split(":///", 1)[1])


DatabaseDep = Annotated[Path, Depends(_on_device_database)]


def _bad_backup(error: BackupError) -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_400_BAD_REQUEST,
        detail={"code": error.code, "message": str(error), "details": {}},
    )


@router.post("", response_class=Response)
async def post_backup(
    req: BackupRequest,
    database: DatabaseDep,
    _current_user: CurrentUserDep,
    settings: SettingsDep,
) -> Response:
    content = await asyncio.to_thread(
        create_backup, database, settings.jarvis_encryption_key, req.password
    )
    name = f"jarvis-{datetime.now(UTC):%Y-%m-%d}.jarvisbackup"
    return Response(
        content,
        media_type="application/octet-stream",
        headers={"Content-Disposition": f'attachment; filename="{name}"'},
    )


async def _read_body(request: Request) -> bytes:
    parts, size = [], 0
    async for part in request.stream():
        size += len(part)
        if size > MAX_DATABASE_BYTES:
            raise BackupError("BACKUP_TOO_LARGE", "This backup is too large for a phone.")
        parts.append(part)
    return b"".join(parts)


@router.post("/restore", response_model=RestoreResponse)
async def post_restore(
    request: Request,
    database: DatabaseDep,
    settings: SettingsDep,
    password: Annotated[str, Header(alias="X-Backup-Password", description="UTF-8 in Base64")],
) -> RestoreResponse:
    """Take a backup file as the body.

    No sign-in: a new phone has no owner yet. The app key already limits this to the app.
    """
    try:
        plain_password = base64.b64decode(password, validate=True).decode("utf-8")
    except ValueError as error:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            detail={
                "code": "INVALID_PASSWORD_HEADER",
                "message": "The password header is not UTF-8 in Base64",
                "details": {},
            },
        ) from error
    try:
        await asyncio.to_thread(
            stage_restore,
            await _read_body(request),
            plain_password,
            database,
            settings.jarvis_encryption_key,
            Path(os.environ["JARVIS_MIGRATIONS_DIR"]),
        )
    except BackupError as error:
        raise _bad_backup(error) from error
    return RestoreResponse()
