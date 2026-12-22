from typing import Any, Literal
from urllib.parse import quote

import httpx
from fastapi import HTTPException, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.schemas.knowledge import (
    NotionPageDetailResponse,
    NotionPageSummary,
    NotionSearchResponse,
)
from app.services.integration import _sanitize_error_text, get_valid_credentials

NOTION_API_BASE = "https://api.notion.com/v1"
NOTION_VERSION = "2022-06-28"


def _extract_rich_text(rich_text: Any) -> str:
    if not isinstance(rich_text, list):
        return ""
    parts: list[str] = []
    for item in rich_text:
        if isinstance(item, dict):
            text = item.get("plain_text")
            if isinstance(text, str):
                parts.append(text)
    return "".join(parts)


def _extract_notion_title(raw: dict[str, Any]) -> str:
    if raw.get("object") == "database":
        db_title = _extract_rich_text(raw.get("title")).strip()
        if db_title:
            return db_title

    properties = raw.get("properties")
    if isinstance(properties, dict):
        for prop in properties.values():
            if isinstance(prop, dict) and prop.get("type") == "title":
                page_title = _extract_rich_text(prop.get("title")).strip()
                if page_title:
                    return page_title

    return "(Untitled)"


def _parse_notion_summary(raw: dict[str, Any]) -> NotionPageSummary:
    obj_raw = str(raw.get("object") or "page")
    object_type: Literal["page", "database"] = "database" if obj_raw == "database" else "page"
    return NotionPageSummary(
        id=str(raw.get("id") or ""),
        object_type=object_type,
        title=_extract_notion_title(raw),
        last_edited_time=str(raw["last_edited_time"]) if raw.get("last_edited_time") else None,
        url=str(raw["url"]) if raw.get("url") else None,
    )


def _format_notion_blocks(blocks: list[Any]) -> str:
    lines: list[str] = []
    for block in blocks:
        if not isinstance(block, dict):
            continue
        block_type = str(block.get("type") or "")
        payload = block.get(block_type)
        if not isinstance(payload, dict):
            continue
        text = _extract_rich_text(payload.get("rich_text")).strip()
        if not text:
            continue

        if block_type == "heading_1":
            lines.append(f"# {text}")
        elif block_type == "heading_2":
            lines.append(f"## {text}")
        elif block_type == "heading_3":
            lines.append(f"### {text}")
        elif block_type == "paragraph":
            lines.append(text)
        elif block_type in {"bulleted_list_item", "toggle"}:
            lines.append(f"- {text}")
        elif block_type == "numbered_list_item":
            lines.append(f"1. {text}")
        elif block_type == "to_do":
            mark = "x" if payload.get("checked") else " "
            lines.append(f"[{mark}] {text}")
        elif block_type in {"quote", "callout"}:
            lines.append(f"> {text}")
        elif block_type == "code":
            lang = str(payload.get("language") or "").strip()
            lines.append(f"```{lang}\n{text}\n```")

    return "\n".join(lines)


async def _notion_request(
    method: str,
    url: str,
    token: str,
    *,
    params: dict[str, Any] | None = None,
    json_body: dict[str, Any] | None = None,
    http_client: httpx.AsyncClient | None = None,
) -> dict[str, Any]:
    headers = {
        "Authorization": f"Bearer {token}",
        "Notion-Version": NOTION_VERSION,
    }
    try:
        if http_client is not None:
            resp = await http_client.request(
                method, url, params=params, json=json_body, headers=headers
            )
        else:
            async with httpx.AsyncClient(timeout=15.0) as client:
                resp = await client.request(
                    method, url, params=params, json=json_body, headers=headers
                )
    except httpx.HTTPError as err:
        sanitized = _sanitize_error_text(str(err), (token,))
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "code": "INTEGRATION_UPSTREAM_UNAVAILABLE",
                "message": f"Notion request failed: {sanitized}",
                "details": {"provider": "notion"},
            },
        ) from err

    if resp.status_code == status.HTTP_401_UNAUTHORIZED:
        sanitized = _sanitize_error_text(f"HTTP 401: {resp.text}", (token,))
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={
                "code": "INTEGRATION_REAUTH_REQUIRED",
                "message": sanitized,
                "details": {"provider": "notion"},
            },
        )

    if resp.status_code == status.HTTP_404_NOT_FOUND:
        sanitized = _sanitize_error_text(f"HTTP 404: {resp.text}", (token,))
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "NOTION_PAGE_NOT_FOUND",
                "message": sanitized,
                "details": {"provider": "notion"},
            },
        )

    if resp.status_code >= 400:
        sanitized = _sanitize_error_text(f"HTTP {resp.status_code}: {resp.text}", (token,))
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "code": "INTEGRATION_UPSTREAM_UNAVAILABLE",
                "message": sanitized,
                "details": {"provider": "notion"},
            },
        )

    if not resp.content:
        return {}
    try:
        data = resp.json()
    except ValueError as err:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "code": "INTEGRATION_UPSTREAM_UNAVAILABLE",
                "message": "Invalid JSON returned by Notion API",
                "details": {"provider": "notion"},
            },
        ) from err
    return data if isinstance(data, dict) else {}


async def _get_notion_token(
    db: AsyncSession,
    user_id: str,
    settings: Settings,
    *,
    http_client: httpx.AsyncClient | None = None,
) -> str:
    creds = await get_valid_credentials(
        db,
        user_id,
        "notion",
        settings,
        http_client=http_client,
    )
    token = str(creds.get("access_token") or creds.get("api_token") or "")
    if not token:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={
                "code": "INTEGRATION_REAUTH_REQUIRED",
                "message": "Notion credential token is missing",
                "details": {"provider": "notion"},
            },
        )
    return token


async def search_notion_pages(
    db: AsyncSession,
    user_id: str,
    settings: Settings,
    *,
    query: str = "",
    max_results: int = 10,
    http_client: httpx.AsyncClient | None = None,
) -> NotionSearchResponse:
    try:
        token = await _get_notion_token(db, user_id, settings, http_client=http_client)
    except HTTPException as exc:
        if isinstance(exc.detail, dict) and exc.detail.get("code") == "INTEGRATION_NOT_CONNECTED":
            return NotionSearchResponse(connected=False, items=[], total=0)
        raise

    page_size = max(1, min(int(max_results), 50))
    payload: dict[str, Any] = {
        "page_size": page_size,
        "sort": {
            "direction": "descending",
            "timestamp": "last_edited_time",
        },
    }
    cleaned_query = query.strip()
    if cleaned_query:
        payload["query"] = cleaned_query

    data = await _notion_request(
        "POST",
        f"{NOTION_API_BASE}/search",
        token,
        json_body=payload,
        http_client=http_client,
    )
    raw_results = data.get("results")
    if not isinstance(raw_results, list):
        return NotionSearchResponse(connected=True, items=[], total=0)

    items = [
        _parse_notion_summary(entry)
        for entry in raw_results
        if isinstance(entry, dict)
        and entry.get("id")
        and entry.get("object") in {"page", "database"}
    ]
    return NotionSearchResponse(connected=True, items=items, total=len(items))


async def read_notion_page(
    db: AsyncSession,
    user_id: str,
    settings: Settings,
    page_id: str,
    *,
    max_chars: int = 8000,
    http_client: httpx.AsyncClient | None = None,
) -> NotionPageDetailResponse:
    token = await _get_notion_token(db, user_id, settings, http_client=http_client)
    encoded_id = quote(page_id, safe="")

    page_raw = await _notion_request(
        "GET",
        f"{NOTION_API_BASE}/pages/{encoded_id}",
        token,
        http_client=http_client,
    )
    blocks_raw = await _notion_request(
        "GET",
        f"{NOTION_API_BASE}/blocks/{encoded_id}/children",
        token,
        params={"page_size": "100"},
        http_client=http_client,
    )

    page_summary = _parse_notion_summary(page_raw)
    raw_blocks = blocks_raw.get("results")
    full_text = _format_notion_blocks(raw_blocks if isinstance(raw_blocks, list) else [])

    limit = max(1, int(max_chars))
    truncated = len(full_text) > limit
    content_text = full_text[:limit] if truncated else full_text
    return NotionPageDetailResponse(
        page=page_summary,
        content_text=content_text,
        truncated=truncated,
    )
