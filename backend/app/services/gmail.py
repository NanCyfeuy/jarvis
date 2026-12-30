import base64
import html
import json
import re
from email.message import EmailMessage
from typing import Any, Literal
from urllib.parse import quote

import httpx
from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.models.integration import IntegrationConnection
from app.schemas.autonomy import ActionProposalOut
from app.schemas.gmail import (
    EmailDraftPayload,
    EmailExtractActionsResponse,
    EmailListResponse,
    EmailMessageDetail,
    EmailMessageSummary,
    EmailSendPayload,
    EmailSummaryResponse,
)
from app.services.integration import _sanitize_error_text, get_valid_credentials
from app.services.llm_adapter import LLMError, call_llm
from app.services.llm_config import resolve_llm_slot
from app.services.persona import introduce_with_style
from app.services.preference import get_user_preferences

GMAIL_API_BASE = "https://gmail.googleapis.com/gmail/v1/users/me"
GMAIL_MESSAGES_URL = f"{GMAIL_API_BASE}/messages"
GMAIL_DRAFTS_URL = f"{GMAIL_API_BASE}/drafts"
GMAIL_SEND_URL = f"{GMAIL_API_BASE}/messages/send"

_SCRIPT_STYLE_RE = re.compile(r"<(script|style)\b[^>]*>.*?</\1>", re.IGNORECASE | re.DOTALL)
_BLOCK_BREAK_RE = re.compile(r"<(?:br\s*/?|/p|/div|/li|/tr)>", re.IGNORECASE)
_HTML_TAG_RE = re.compile(r"<[^>]+>")
_BULLET_LINE_RE = re.compile(r"^\s*(?:[-*•]|(?:\d+[.)])|(?:\[\s?\]))\s+(.+)$")
_ACTION_KEYWORD_RE = re.compile(
    r"\b(?:please|todo|to-do|action|deadline|submit|review|send|prepare|schedule|"
    r"follow\s+up|complete|finish|deliver|pay|confirm|update|tolong|mohon|kirim|siapkan)\b",
    re.IGNORECASE,
)


def _decode_base64url(data: str) -> str:
    padded = data + "=" * (-len(data) % 4)
    try:
        return base64.urlsafe_b64decode(padded.encode("ascii")).decode("utf-8", errors="replace")
    except Exception:
        return ""


def _strip_html_tags(raw_html: str) -> str:
    cleaned = _SCRIPT_STYLE_RE.sub(" ", raw_html)
    cleaned = _BLOCK_BREAK_RE.sub("\n", cleaned)
    cleaned = _HTML_TAG_RE.sub(" ", cleaned)
    cleaned = html.unescape(cleaned)
    lines = [re.sub(r"[ \t]+", " ", line).strip() for line in cleaned.splitlines()]
    return "\n".join(line for line in lines if line)


def _extract_headers(payload: dict[str, Any]) -> dict[str, str]:
    headers_raw = payload.get("headers")
    if not isinstance(headers_raw, list):
        return {}
    result: dict[str, str] = {}
    for item in headers_raw:
        if isinstance(item, dict):
            name = str(item.get("name") or "").strip().lower()
            value = str(item.get("value") or "").strip()
            if name and name not in result:
                result[name] = value
    return result


def _collect_mime_bodies(
    part: dict[str, Any],
    plain_chunks: list[str],
    html_chunks: list[str],
) -> None:
    mime_type = str(part.get("mimeType") or "").lower()
    body = part.get("body")
    body_data = body.get("data") if isinstance(body, dict) else None
    parts = part.get("parts")

    if isinstance(parts, list) and parts:
        for child in parts:
            if isinstance(child, dict):
                _collect_mime_bodies(child, plain_chunks, html_chunks)
        return

    if isinstance(body_data, str) and body_data.strip():
        decoded = _decode_base64url(body_data.strip())
        if decoded:
            if "text/html" in mime_type:
                html_chunks.append(decoded)
            else:
                plain_chunks.append(decoded)


def _extract_body_text(payload: dict[str, Any], snippet: str) -> str:
    plain_chunks: list[str] = []
    html_chunks: list[str] = []
    _collect_mime_bodies(payload, plain_chunks, html_chunks)

    if plain_chunks:
        return "\n".join(plain_chunks).strip()
    if html_chunks:
        return _strip_html_tags("\n".join(html_chunks)).strip()
    return snippet.strip()


def _parse_message_summary(raw: dict[str, Any]) -> EmailMessageSummary:
    payload = raw.get("payload") if isinstance(raw.get("payload"), dict) else {}
    headers = _extract_headers(payload)
    labels_raw = raw.get("labelIds")
    labels = [str(lbl) for lbl in labels_raw] if isinstance(labels_raw, list) else []
    return EmailMessageSummary(
        id=str(raw.get("id") or ""),
        thread_id=str(raw["threadId"]) if raw.get("threadId") else None,
        sender=headers.get("from", ""),
        to=headers.get("to") or None,
        subject=headers.get("subject") or "(No subject)",
        date=headers.get("date") or None,
        snippet=str(raw.get("snippet") or ""),
        is_unread="UNREAD" in labels,
        labels=labels,
    )


def _parse_message_detail(raw: dict[str, Any]) -> EmailMessageDetail:
    summary = _parse_message_summary(raw)
    payload = raw.get("payload") if isinstance(raw.get("payload"), dict) else {}
    body_text = _extract_body_text(payload, summary.snippet)
    return EmailMessageDetail(**summary.model_dump(), body_text=body_text)


async def _gmail_request(
    method: str,
    url: str,
    access_token: str,
    *,
    params: dict[str, Any] | None = None,
    json_body: dict[str, Any] | None = None,
    http_client: httpx.AsyncClient | None = None,
    write_op: bool = False,
) -> dict[str, Any]:
    headers = {"Authorization": f"Bearer {access_token}"}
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
        sanitized = _sanitize_error_text(str(err), (access_token,))
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "code": "GMAIL_UPSTREAM_UNAVAILABLE",
                "message": f"Gmail request failed: {sanitized}",
                "details": {"provider": "gmail"},
            },
        ) from err

    if resp.status_code >= 400:
        sanitized = _sanitize_error_text(
            f"HTTP {resp.status_code}: {resp.text}",
            (access_token,),
        )
        is_upstream_5xx = resp.status_code >= 500 or not write_op
        raise HTTPException(
            status_code=(
                status.HTTP_503_SERVICE_UNAVAILABLE
                if is_upstream_5xx
                else status.HTTP_400_BAD_REQUEST
            ),
            detail={
                "code": "GMAIL_UPSTREAM_UNAVAILABLE" if is_upstream_5xx else "GMAIL_API_ERROR",
                "message": sanitized,
                "details": {"provider": "gmail"},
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
                "code": "GMAIL_UPSTREAM_UNAVAILABLE",
                "message": "Invalid JSON returned by Gmail API",
                "details": {"provider": "gmail"},
            },
        ) from err
    return data if isinstance(data, dict) else {}


async def _require_gmail_token(
    db: AsyncSession,
    user_id: str,
    settings: Settings,
    *,
    http_client: httpx.AsyncClient | None = None,
    commit: bool = True,
) -> str:
    conn = (
        await db.execute(
            select(IntegrationConnection).where(
                IntegrationConnection.user_id == user_id,
                IntegrationConnection.provider == "gmail",
            )
        )
    ).scalar_one_or_none()
    if conn is None or conn.status == "disconnected":
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "INTEGRATION_NOT_CONNECTED",
                "message": "Gmail is not connected",
                "details": {"provider": "gmail"},
            },
        )

    creds = await get_valid_credentials(
        db,
        user_id,
        "gmail",
        settings,
        http_client=http_client,
        commit=commit,
    )
    access_token = str(creds.get("access_token") or "")
    if not access_token:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={
                "code": "INTEGRATION_REAUTH_REQUIRED",
                "message": "Gmail access token is missing",
                "details": {"provider": "gmail"},
            },
        )
    return access_token


async def list_gmail_messages(
    db: AsyncSession,
    user_id: str,
    settings: Settings,
    *,
    query: str = "",
    max_results: int = 10,
    unread_only: bool = False,
    http_client: httpx.AsyncClient | None = None,
) -> EmailListResponse:
    conn = (
        await db.execute(
            select(IntegrationConnection).where(
                IntegrationConnection.user_id == user_id,
                IntegrationConnection.provider == "gmail",
            )
        )
    ).scalar_one_or_none()
    if conn is None or conn.status == "disconnected":
        return EmailListResponse(connected=False, items=[], total=0)

    creds = await get_valid_credentials(
        db,
        user_id,
        "gmail",
        settings,
        http_client=http_client,
    )
    access_token = str(creds.get("access_token") or "")
    if not access_token:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={
                "code": "INTEGRATION_REAUTH_REQUIRED",
                "message": "Gmail access token is missing",
                "details": {"provider": "gmail"},
            },
        )

    q_parts: list[str] = []
    if query.strip():
        q_parts.append(query.strip())
    if unread_only and "is:unread" not in query.lower():
        q_parts.append("is:unread")

    params: dict[str, Any] = {"maxResults": str(max_results)}
    if q_parts:
        params["q"] = " ".join(q_parts)

    listing = await _gmail_request(
        "GET",
        GMAIL_MESSAGES_URL,
        access_token,
        params=params,
        http_client=http_client,
    )
    raw_messages = listing.get("messages")
    if not isinstance(raw_messages, list) or not raw_messages:
        return EmailListResponse(connected=True, items=[], total=0)

    items: list[EmailMessageSummary] = []
    for stub in raw_messages[:max_results]:
        if not isinstance(stub, dict) or not stub.get("id"):
            continue
        msg_id = str(stub["id"])
        msg_raw = await _gmail_request(
            "GET",
            f"{GMAIL_MESSAGES_URL}/{quote(msg_id, safe='')}",
            access_token,
            params={
                "format": "metadata",
                "metadataHeaders": ["From", "To", "Subject", "Date"],
            },
            http_client=http_client,
        )
        items.append(_parse_message_summary(msg_raw))

    return EmailListResponse(connected=True, items=items, total=len(items))


async def get_gmail_message(
    db: AsyncSession,
    user_id: str,
    settings: Settings,
    message_id: str,
    *,
    http_client: httpx.AsyncClient | None = None,
) -> EmailMessageDetail:
    access_token = await _require_gmail_token(
        db, user_id, settings, http_client=http_client
    )
    msg_raw = await _gmail_request(
        "GET",
        f"{GMAIL_MESSAGES_URL}/{quote(message_id, safe='')}",
        access_token,
        params={"format": "full"},
        http_client=http_client,
    )
    return _parse_message_detail(msg_raw)


def _build_deterministic_email_summary(
    items: list[EmailMessageSummary],
    query: str,
) -> str:
    if not items:
        if query.strip():
            return f"No emails matched query '{query.strip()}'."
        return "No recent emails found."

    lines = [
        f"Found {len(items)} email(s)"
        + (f" matching '{query.strip()}'" if query.strip() else "")
        + ":"
    ]
    for item in items:
        sender = item.sender or "Unknown sender"
        unread_tag = " [unread]" if item.is_unread else ""
        snippet_part = f" — {item.snippet}" if item.snippet else ""
        lines.append(f"- {item.subject} (from {sender}){unread_tag}{snippet_part}")
    return "\n".join(lines)


async def summarize_gmail_messages(
    db: AsyncSession,
    user_id: str,
    settings: Settings,
    *,
    query: str = "",
    max_results: int = 5,
    http_client: httpx.AsyncClient | None = None,
) -> EmailSummaryResponse:
    list_res = await list_gmail_messages(
        db,
        user_id,
        settings,
        query=query,
        max_results=max_results,
        http_client=http_client,
    )
    if not list_res.connected:
        return EmailSummaryResponse(
            connected=False,
            query=query,
            message_count=0,
            summary_text="Gmail is not connected.",
            generated_by="deterministic",
            items=[],
        )

    deterministic_summary = _build_deterministic_email_summary(list_res.items, query)
    summary_text = deterministic_summary
    generated_by: Literal["llm", "deterministic"] = "deterministic"

    if list_res.items:
        resolved = await resolve_llm_slot(db, user_id, "fast", settings, fallback_to_smart=True)
        if resolved is not None:
            preferences = await get_user_preferences(db, user_id)
            digest_lines = [
                f"- Subject: {m.subject} | From: {m.sender} | Date: {m.date or 'N/A'} | "
                f"Unread: {m.is_unread} | Snippet: {m.snippet}"
                for m in list_res.items
            ]
            messages = [
                {
                    "role": "system",
                    "content": (
                        f"{introduce_with_style(preferences, 'a personal assistant')}\n"
                        "Summarize the user's emails concisely, mentioning "
                        "key senders, subjects, and any urgent follow-ups. Do not invent facts."
                    ),
                },
                {
                    "role": "user",
                    "content": (
                        f"Email count: {len(list_res.items)}\n"
                        f"Query: {query or '(recent inbox)'}\n"
                        + "\n".join(digest_lines)
                    ),
                },
            ]
            try:
                resp = await call_llm(resolved, messages)
                if resp.content and resp.content.strip():
                    summary_text = resp.content.strip()
                    generated_by = "llm"
            except (LLMError, Exception):
                summary_text = deterministic_summary
                generated_by = "deterministic"

    return EmailSummaryResponse(
        connected=True,
        query=query,
        message_count=len(list_res.items),
        summary_text=summary_text,
        generated_by=generated_by,
        items=list_res.items,
    )


def _extract_action_items_deterministic(msg: EmailMessageDetail) -> list[dict[str, str]]:
    text = msg.body_text or msg.snippet or ""
    candidates: list[str] = []
    seen: set[str] = set()

    for raw_line in text.splitlines():
        match = _BULLET_LINE_RE.match(raw_line)
        if match:
            item = match.group(1).strip().rstrip(".")
            key = item.lower()
            if len(item) >= 4 and key not in seen:
                seen.add(key)
                candidates.append(item)

    if not candidates:
        for raw_line in text.splitlines():
            line = raw_line.strip()
            if len(line) < 6:
                continue
            if _ACTION_KEYWORD_RE.search(line):
                key = line.lower()
                if key not in seen:
                    seen.add(key)
                    candidates.append(line.rstrip("."))

    results: list[dict[str, str]] = []
    source_note = f"Extracted from email '{msg.subject}' from {msg.sender or 'Unknown'}"
    for title in candidates[:5]:
        results.append(
            {
                "title": title[:255],
                "description": source_note,
            }
        )
    return results


async def _extract_action_items_with_llm(
    db: AsyncSession,
    user_id: str,
    settings: Settings,
    msg: EmailMessageDetail,
) -> list[dict[str, str]] | None:
    resolved = await resolve_llm_slot(db, user_id, "fast", settings, fallback_to_smart=True)
    if resolved is None:
        return None

    messages = [
        {
            "role": "system",
            "content": (
                "Extract actionable tasks from the email. Return ONLY a JSON array of objects "
                'with keys "title" (string) and optional "description" (string). '
                "Return [] if there are no concrete action items."
            ),
        },
        {
            "role": "user",
            "content": (
                f"From: {msg.sender}\n"
                f"Subject: {msg.subject}\n"
                f"Body:\n{msg.body_text[:4000]}"
            ),
        },
    ]
    try:
        resp = await call_llm(resolved, messages)
        raw_content = (resp.content or "").strip()
        if raw_content.startswith("```"):
            raw_content = re.sub(r"^```(?:json)?\s*|\s*```$", "", raw_content, flags=re.DOTALL)
        parsed = json.loads(raw_content)
        if not isinstance(parsed, list):
            return None
        items: list[dict[str, str]] = []
        for entry in parsed[:5]:
            if isinstance(entry, dict) and isinstance(entry.get("title"), str):
                title = entry["title"].strip()
                if title:
                    desc = (
                        str(entry.get("description") or "").strip()
                        or f"Extracted from email '{msg.subject}' from {msg.sender or 'Unknown'}"
                    )
                    items.append({"title": title[:255], "description": desc})
        return items
    except (LLMError, ValueError, Exception):
        return None


async def extract_email_action_proposals(
    db: AsyncSession,
    user_id: str,
    settings: Settings,
    message_id: str,
    *,
    conversation_id: str | None = None,
    http_client: httpx.AsyncClient | None = None,
) -> EmailExtractActionsResponse:
    from app.services.autonomy import propose_or_execute_action

    msg = await get_gmail_message(db, user_id, settings, message_id, http_client=http_client)
    extracted = await _extract_action_items_with_llm(db, user_id, settings, msg)
    if extracted is None:
        extracted = _extract_action_items_deterministic(msg)

    proposals: list[ActionProposalOut] = []
    for item in extracted:
        proposal = await propose_or_execute_action(
            db,
            user_id,
            action_type="create_task",
            payload={
                "title": item["title"],
                "description": item["description"],
                "priority": "medium",
            },
            conversation_id=conversation_id,
            actor="assistant",
            require_approval=True,
        )
        proposals.append(proposal)

    return EmailExtractActionsResponse(message_id=msg.id, proposals=proposals)


def _build_mime_raw(req: EmailDraftPayload) -> str:
    msg = EmailMessage()
    msg["To"] = req.to
    msg["Subject"] = req.subject
    if req.cc:
        msg["Cc"] = req.cc
    if req.bcc:
        msg["Bcc"] = req.bcc
    msg.set_content(req.body, subtype="plain", charset="utf-8")
    return base64.urlsafe_b64encode(msg.as_bytes()).decode("ascii")


async def execute_create_email_draft(
    db: AsyncSession,
    user_id: str,
    payload: dict[str, Any],
    settings: Settings,
    *,
    http_client: httpx.AsyncClient | None = None,
) -> dict[str, Any]:
    req = EmailDraftPayload.model_validate(payload)
    access_token = await _require_gmail_token(
        db, user_id, settings, http_client=http_client, commit=False
    )
    raw_mime = _build_mime_raw(req)
    message_obj: dict[str, Any] = {"raw": raw_mime}
    if req.thread_id:
        message_obj["threadId"] = req.thread_id

    data = await _gmail_request(
        "POST",
        GMAIL_DRAFTS_URL,
        access_token,
        json_body={"message": message_obj},
        http_client=http_client,
        write_op=True,
    )
    msg_part = data.get("message") if isinstance(data.get("message"), dict) else {}
    return {
        "draft_id": data.get("id"),
        "message_id": msg_part.get("id"),
        "thread_id": msg_part.get("threadId") or req.thread_id,
    }


async def execute_send_email(
    db: AsyncSession,
    user_id: str,
    payload: dict[str, Any],
    settings: Settings,
    *,
    http_client: httpx.AsyncClient | None = None,
) -> dict[str, Any]:
    req = EmailSendPayload.model_validate(payload)
    access_token = await _require_gmail_token(
        db, user_id, settings, http_client=http_client, commit=False
    )
    raw_mime = _build_mime_raw(req)
    body: dict[str, Any] = {"raw": raw_mime}
    if req.thread_id:
        body["threadId"] = req.thread_id

    data = await _gmail_request(
        "POST",
        GMAIL_SEND_URL,
        access_token,
        json_body=body,
        http_client=http_client,
        write_op=True,
    )
    return {
        "message_id": data.get("id"),
        "thread_id": data.get("threadId") or req.thread_id,
    }
