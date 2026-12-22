from typing import Any
from urllib.parse import quote

import httpx
from fastapi import HTTPException, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.schemas.knowledge import (
    DriveFileContentResponse,
    DriveFileListResponse,
    DriveFileSummary,
)
from app.services.integration import _sanitize_error_text, get_valid_credentials

DRIVE_FILES_URL = "https://www.googleapis.com/drive/v3/files"
DRIVE_FILE_FIELDS = "id,name,mimeType,modifiedTime,webViewLink,size"
DRIVE_LIST_FIELDS = f"files({DRIVE_FILE_FIELDS})"

_GOOGLE_EXPORT_MIME_MAP: dict[str, str] = {
    "application/vnd.google-apps.document": "text/plain",
    "application/vnd.google-apps.presentation": "text/plain",
    "application/vnd.google-apps.spreadsheet": "text/csv",
}


def _escape_drive_query(value: str) -> str:
    return value.replace("\\", "\\\\").replace("'", "\\'")


def _parse_drive_file(raw: dict[str, Any]) -> DriveFileSummary:
    raw_size = raw.get("size")
    parsed_size: int | None = None
    if isinstance(raw_size, int):
        parsed_size = raw_size
    elif isinstance(raw_size, str) and raw_size.isdigit():
        parsed_size = int(raw_size)

    return DriveFileSummary(
        id=str(raw.get("id") or ""),
        name=str(raw.get("name") or "(Untitled)"),
        mime_type=str(raw.get("mimeType") or "application/octet-stream"),
        modified_time=str(raw["modifiedTime"]) if raw.get("modifiedTime") else None,
        web_view_link=str(raw["webViewLink"]) if raw.get("webViewLink") else None,
        size=parsed_size,
    )


async def _drive_request(
    method: str,
    url: str,
    access_token: str,
    *,
    params: dict[str, Any] | None = None,
    http_client: httpx.AsyncClient | None = None,
) -> httpx.Response:
    headers = {"Authorization": f"Bearer {access_token}"}
    try:
        if http_client is not None:
            resp = await http_client.request(method, url, params=params, headers=headers)
        else:
            async with httpx.AsyncClient(timeout=15.0) as client:
                resp = await client.request(method, url, params=params, headers=headers)
    except httpx.HTTPError as err:
        sanitized = _sanitize_error_text(str(err), (access_token,))
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "code": "INTEGRATION_UPSTREAM_UNAVAILABLE",
                "message": f"Google Drive request failed: {sanitized}",
                "details": {"provider": "google_drive"},
            },
        ) from err

    if resp.status_code == status.HTTP_401_UNAUTHORIZED:
        sanitized = _sanitize_error_text(f"HTTP 401: {resp.text}", (access_token,))
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={
                "code": "INTEGRATION_REAUTH_REQUIRED",
                "message": sanitized,
                "details": {"provider": "google_drive"},
            },
        )

    if resp.status_code == status.HTTP_404_NOT_FOUND:
        sanitized = _sanitize_error_text(f"HTTP 404: {resp.text}", (access_token,))
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "DRIVE_FILE_NOT_FOUND",
                "message": sanitized,
                "details": {"provider": "google_drive"},
            },
        )

    if resp.status_code >= 400:
        sanitized = _sanitize_error_text(
            f"HTTP {resp.status_code}: {resp.text}",
            (access_token,),
        )
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "code": "INTEGRATION_UPSTREAM_UNAVAILABLE",
                "message": sanitized,
                "details": {"provider": "google_drive"},
            },
        )

    return resp


async def _get_drive_access_token(
    db: AsyncSession,
    user_id: str,
    settings: Settings,
    *,
    http_client: httpx.AsyncClient | None = None,
) -> str:
    creds = await get_valid_credentials(
        db,
        user_id,
        "google_drive",
        settings,
        http_client=http_client,
    )
    access_token = str(creds.get("access_token") or "")
    if not access_token:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={
                "code": "INTEGRATION_REAUTH_REQUIRED",
                "message": "Google Drive access token is missing",
                "details": {"provider": "google_drive"},
            },
        )
    return access_token


async def search_drive_files(
    db: AsyncSession,
    user_id: str,
    settings: Settings,
    *,
    query: str = "",
    max_results: int = 10,
    mime_type: str | None = None,
    http_client: httpx.AsyncClient | None = None,
) -> DriveFileListResponse:
    try:
        access_token = await _get_drive_access_token(
            db, user_id, settings, http_client=http_client
        )
    except HTTPException as exc:
        if isinstance(exc.detail, dict) and exc.detail.get("code") == "INTEGRATION_NOT_CONNECTED":
            return DriveFileListResponse(connected=False, items=[], total=0)
        raise

    page_size = max(1, min(int(max_results), 50))
    clauses = ["trashed = false"]
    cleaned_query = query.strip()
    if cleaned_query:
        escaped_q = _escape_drive_query(cleaned_query)
        clauses.append(f"(name contains '{escaped_q}' or fullText contains '{escaped_q}')")
    if mime_type and mime_type.strip():
        escaped_mime = _escape_drive_query(mime_type.strip())
        clauses.append(f"mimeType = '{escaped_mime}'")

    resp = await _drive_request(
        "GET",
        DRIVE_FILES_URL,
        access_token,
        params={
            "q": " and ".join(clauses),
            "pageSize": str(page_size),
            "fields": DRIVE_LIST_FIELDS,
            "orderBy": "modifiedTime desc",
        },
        http_client=http_client,
    )
    try:
        data = resp.json()
    except ValueError as err:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "code": "INTEGRATION_UPSTREAM_UNAVAILABLE",
                "message": "Invalid JSON returned by Google Drive API",
                "details": {"provider": "google_drive"},
            },
        ) from err

    raw_files = data.get("files") if isinstance(data, dict) else None
    if not isinstance(raw_files, list):
        return DriveFileListResponse(connected=True, items=[], total=0)

    items = [
        _parse_drive_file(entry)
        for entry in raw_files
        if isinstance(entry, dict) and entry.get("id")
    ]
    return DriveFileListResponse(connected=True, items=items, total=len(items))


async def read_drive_file_text(
    db: AsyncSession,
    user_id: str,
    settings: Settings,
    file_id: str,
    *,
    max_chars: int = 8000,
    http_client: httpx.AsyncClient | None = None,
) -> DriveFileContentResponse:
    access_token = await _get_drive_access_token(
        db, user_id, settings, http_client=http_client
    )
    encoded_id = quote(file_id, safe="")
    meta_resp = await _drive_request(
        "GET",
        f"{DRIVE_FILES_URL}/{encoded_id}",
        access_token,
        params={"fields": DRIVE_FILE_FIELDS},
        http_client=http_client,
    )
    try:
        meta_data = meta_resp.json()
    except ValueError as err:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "code": "INTEGRATION_UPSTREAM_UNAVAILABLE",
                "message": "Invalid metadata JSON returned by Google Drive API",
                "details": {"provider": "google_drive"},
            },
        ) from err

    if not isinstance(meta_data, dict):
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "code": "INTEGRATION_UPSTREAM_UNAVAILABLE",
                "message": "Unexpected metadata payload from Google Drive API",
                "details": {"provider": "google_drive"},
            },
        )

    summary = _parse_drive_file(meta_data)
    export_mime = _GOOGLE_EXPORT_MIME_MAP.get(summary.mime_type)
    if export_mime is not None:
        content_resp = await _drive_request(
            "GET",
            f"{DRIVE_FILES_URL}/{encoded_id}/export",
            access_token,
            params={"mimeType": export_mime},
            http_client=http_client,
        )
    elif summary.mime_type.startswith("text/") or summary.mime_type == "application/json":
        content_resp = await _drive_request(
            "GET",
            f"{DRIVE_FILES_URL}/{encoded_id}",
            access_token,
            params={"alt": "media"},
            http_client=http_client,
        )
    else:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "UNSUPPORTED_FILE_TYPE",
                "message": f"Cannot extract plain text from Drive file type '{summary.mime_type}'",
                "details": {"provider": "google_drive", "mime_type": summary.mime_type},
            },
        )

    raw_text = content_resp.text
    limit = max(1, int(max_chars))
    truncated = len(raw_text) > limit
    content_text = raw_text[:limit] if truncated else raw_text
    return DriveFileContentResponse(
        file=summary,
        content_text=content_text,
        truncated=truncated,
    )
