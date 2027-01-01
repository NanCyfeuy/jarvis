import base64
import hashlib
import hmac
import json
import uuid
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from typing import Any
from urllib.parse import urlencode

import httpx
import jwt
from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.core.security import decode_token, decrypt_secret, encrypt_secret
from app.core.url_safety import validate_ics_url_async
from app.models.integration import IntegrationConnection
from app.schemas.integration import (
    IntegrationAuthType,
    IntegrationCatalogItem,
    IntegrationConnectionOut,
    IntegrationDirectConnectRequest,
    IntegrationDisconnectResponse,
    IntegrationListResponse,
    IntegrationProvider,
    OAuthAuthorizeResponse,
    OAuthClientRequest,
)
from app.services.audit import record_audit_log
from app.services.common import ensure_utc
from app.services.events import forget_copies

OAUTH_STATE_TTL_SECONDS = 600
TOKEN_REFRESH_BUFFER_SECONDS = 60
_MAX_SANITIZED_ERROR_LEN = 500


@dataclass(frozen=True)
class ProviderSpec:
    provider: IntegrationProvider
    display_name: str
    description: str
    oauth_family: str
    supported_auth_types: tuple[IntegrationAuthType, ...]
    authorize_url: str
    token_url: str
    userinfo_url: str | None
    scopes: tuple[str, ...]


PROVIDER_CATALOG: dict[str, ProviderSpec] = {
    "google_calendar": ProviderSpec(
        provider="google_calendar",
        display_name="Google Calendar",
        description="Read and schedule calendar events",
        oauth_family="google",
        supported_auth_types=("oauth2", "ics_url"),
        authorize_url="https://accounts.google.com/o/oauth2/v2/auth",
        token_url="https://oauth2.googleapis.com/token",
        userinfo_url="https://www.googleapis.com/oauth2/v2/userinfo",
        scopes=(
            "https://www.googleapis.com/auth/calendar",
            "https://www.googleapis.com/auth/userinfo.email",
        ),
    ),
    "gmail": ProviderSpec(
        provider="gmail",
        display_name="Gmail",
        description="Read inbox messages and draft or send emails with approval",
        oauth_family="google",
        supported_auth_types=("oauth2",),
        authorize_url="https://accounts.google.com/o/oauth2/v2/auth",
        token_url="https://oauth2.googleapis.com/token",
        userinfo_url="https://www.googleapis.com/oauth2/v2/userinfo",
        scopes=(
            "https://www.googleapis.com/auth/gmail.modify",
            "https://www.googleapis.com/auth/userinfo.email",
        ),
    ),
    "google_drive": ProviderSpec(
        provider="google_drive",
        display_name="Google Drive",
        description="Search and read files in Google Drive",
        oauth_family="google",
        supported_auth_types=("oauth2",),
        authorize_url="https://accounts.google.com/o/oauth2/v2/auth",
        token_url="https://oauth2.googleapis.com/token",
        userinfo_url="https://www.googleapis.com/oauth2/v2/userinfo",
        scopes=(
            "https://www.googleapis.com/auth/drive.readonly",
            "https://www.googleapis.com/auth/userinfo.email",
        ),
    ),
    "notion": ProviderSpec(
        provider="notion",
        display_name="Notion",
        description="Search and read pages and databases in Notion",
        oauth_family="notion",
        supported_auth_types=("oauth2", "api_token"),
        authorize_url="https://api.notion.com/v1/oauth/authorize",
        token_url="https://api.notion.com/v1/oauth/token",
        userinfo_url=None,
        scopes=(),
    ),
}

# The owner's own Google client of on-device mode. It is stored like the credentials of an account,
# so that a backup holds it too, but it is not in the catalog.
_GOOGLE_CLIENT = "google_oauth_client"

_USED_OAUTH_STATE_JTIS: dict[str, float] = {}


def _get_provider_spec(provider: str) -> ProviderSpec:
    spec = PROVIDER_CATALOG.get(provider)
    if spec is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "UNKNOWN_INTEGRATION_PROVIDER",
                "message": f"Integration provider '{provider}' is not supported",
                "details": {"provider": provider},
            },
        )
    return spec


def _get_oauth_client_config(oauth_family: str, settings: Settings) -> tuple[str, str, str]:
    if oauth_family == "google":
        return (
            settings.google_oauth_client_id.strip(),
            settings.google_oauth_client_secret.strip(),
            settings.google_oauth_redirect_uri.strip(),
        )
    if oauth_family == "notion":
        return (
            settings.notion_oauth_client_id.strip(),
            settings.notion_oauth_client_secret.strip(),
            settings.notion_oauth_redirect_uri.strip(),
        )
    return "", "", ""


async def _find_google_client(db: AsyncSession, user_id: str) -> IntegrationConnection | None:
    found = await db.execute(
        select(IntegrationConnection).where(
            IntegrationConnection.user_id == user_id,
            IntegrationConnection.provider == _GOOGLE_CLIENT,
        )
    )
    return found.scalar_one_or_none()


async def _load_oauth_client(
    db: AsyncSession, user_id: str, oauth_family: str, settings: Settings
) -> tuple[str, str]:
    if settings.jarvis_on_device:
        row = await _find_google_client(db, user_id) if oauth_family == "google" else None
        if row is None:
            return "", ""
        try:
            stored = _decrypt_credentials(row, settings)
        except Exception:
            return "", ""
        return str(stored.get("client_id") or ""), str(stored.get("client_secret") or "")
    client_id, client_secret, _ = _get_oauth_client_config(oauth_family, settings)
    return client_id, client_secret


async def save_google_client(
    db: AsyncSession, user_id: str, req: OAuthClientRequest, settings: Settings
) -> None:
    if not settings.jarvis_on_device:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "NOT_ON_DEVICE",
                "message": "The Google client of this server is part of its settings",
                "details": {},
            },
        )
    encrypted = encrypt_secret(json.dumps(req.model_dump()), settings.jarvis_encryption_key)
    row = await _find_google_client(db, user_id)
    if row is None:
        row = IntegrationConnection(
            user_id=user_id,
            provider=_GOOGLE_CLIENT,
            auth_type="oauth_client",
            status="disconnected",  # Not an account, so nothing may count it as connected.
            scopes_json=[],
            encrypted_credentials=encrypted,
        )
        db.add(row)
    else:
        row.encrypted_credentials = encrypted
    await db.commit()


def _pkce_verifier(state: str, settings: Settings) -> str:
    # Derived from the state, so nothing has to be kept until the browser comes back.
    digest = hmac.new(settings.jarvis_jwt_secret.encode(), b"pkce:" + state.encode(), "sha256")
    return base64.urlsafe_b64encode(digest.digest()).rstrip(b"=").decode()


def _pkce_challenge(verifier: str) -> str:
    digest = hashlib.sha256(verifier.encode()).digest()
    return base64.urlsafe_b64encode(digest).rstrip(b"=").decode()


def _prune_used_state_jtis(now_ts: float) -> None:
    expired = [jti for jti, exp_ts in _USED_OAUTH_STATE_JTIS.items() if exp_ts < now_ts]
    for jti in expired:
        _USED_OAUTH_STATE_JTIS.pop(jti, None)


def _create_oauth_state(
    user_id: str,
    spec: ProviderSpec,
    settings: Settings,
    redirect_uri: str,
) -> tuple[str, int]:
    now = datetime.now(UTC)
    expires = now + timedelta(seconds=OAUTH_STATE_TTL_SECONDS)
    payload = {
        "sub": user_id,
        "provider": spec.provider,
        "oauth_family": spec.oauth_family,
        "type": "oauth_state",
        "redirect_uri": redirect_uri,
        "iat": int(now.timestamp()),
        "exp": int(expires.timestamp()),
        "jti": str(uuid.uuid4()),
    }
    token = jwt.encode(payload, settings.jarvis_jwt_secret, algorithm="HS256")
    return token, OAUTH_STATE_TTL_SECONDS


def _consume_oauth_state(
    state: str,
    oauth_family_or_provider: str,
    settings: Settings,
) -> dict[str, Any]:
    try:
        payload = decode_token(state, settings.jarvis_jwt_secret, expected_type="oauth_state")
    except ValueError as err:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "INVALID_OAUTH_STATE",
                "message": "Invalid or expired OAuth state",
                "details": {},
            },
        ) from err

    provider = payload.get("provider")
    oauth_family = payload.get("oauth_family")
    sub = payload.get("sub")
    jti = payload.get("jti")
    exp = payload.get("exp")

    if (
        not isinstance(provider, str)
        or provider not in PROVIDER_CATALOG
        or not isinstance(oauth_family, str)
        or not isinstance(sub, str)
        or not sub
        or not isinstance(jti, str)
        or not jti
    ):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "INVALID_OAUTH_STATE",
                "message": "Malformed OAuth state payload",
                "details": {},
            },
        )

    if oauth_family_or_provider not in (oauth_family, provider):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "INVALID_OAUTH_STATE",
                "message": "OAuth state does not match callback provider family",
                "details": {},
            },
        )

    now_ts = datetime.now(UTC).timestamp()
    _prune_used_state_jtis(now_ts)
    if jti in _USED_OAUTH_STATE_JTIS:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "INVALID_OAUTH_STATE",
                "message": "OAuth state has already been consumed",
                "details": {},
            },
        )

    exp_ts = float(exp) if isinstance(exp, (int, float)) else now_ts + OAUTH_STATE_TTL_SECONDS
    _USED_OAUTH_STATE_JTIS[jti] = exp_ts
    return payload


def _sanitize_error_text(raw: str, secrets_to_redact: tuple[str, ...]) -> str:
    cleaned = raw
    for secret in secrets_to_redact:
        if secret:
            cleaned = cleaned.replace(secret, "[REDACTED]")
    cleaned = cleaned.strip()
    if len(cleaned) > _MAX_SANITIZED_ERROR_LEN:
        return f"{cleaned[:_MAX_SANITIZED_ERROR_LEN]}..."
    return cleaned or "External token endpoint error"


def _decrypt_credentials(conn: IntegrationConnection, settings: Settings) -> dict[str, Any]:
    raw = decrypt_secret(conn.encrypted_credentials, settings.jarvis_encryption_key)
    if not raw:
        return {}
    parsed = json.loads(raw)
    return parsed if isinstance(parsed, dict) else {}


def _has_refresh_token(conn: IntegrationConnection, settings: Settings) -> bool:
    if conn.auth_type != "oauth2":
        return False
    try:
        creds = _decrypt_credentials(conn, settings)
    except Exception:
        return False
    return bool(creds.get("refresh_token"))


def to_connection_out(
    conn: IntegrationConnection,
    *,
    has_refresh_token: bool,
) -> IntegrationConnectionOut:
    scopes = conn.scopes_json if isinstance(conn.scopes_json, list) else []
    return IntegrationConnectionOut(
        id=conn.id,
        provider=conn.provider,  # type: ignore[arg-type]
        auth_type=conn.auth_type,  # type: ignore[arg-type]
        status=conn.status,  # type: ignore[arg-type]
        account_label=conn.account_label,
        scopes=[str(s) for s in scopes],
        has_refresh_token=has_refresh_token,
        expires_at=conn.expires_at,
        last_error=conn.last_error,
        created_at=conn.created_at,
        updated_at=conn.updated_at,
    )


async def list_integrations(
    db: AsyncSession,
    user_id: str,
    settings: Settings,
) -> IntegrationListResponse:
    rows = (
        (
            await db.execute(
                select(IntegrationConnection).where(IntegrationConnection.user_id == user_id)
            )
        )
        .scalars()
        .all()
    )
    by_provider = {row.provider: row for row in rows}
    families = {spec.oauth_family for spec in PROVIDER_CATALOG.values()}
    configured = {
        family: all(await _load_oauth_client(db, user_id, family, settings)) for family in families
    }
    items: list[IntegrationCatalogItem] = []
    for spec in PROVIDER_CATALOG.values():
        conn = by_provider.get(spec.provider)
        conn_out = (
            to_connection_out(conn, has_refresh_token=_has_refresh_token(conn, settings))
            if conn is not None
            else None
        )
        items.append(
            IntegrationCatalogItem(
                provider=spec.provider,
                display_name=spec.display_name,
                description=spec.description,
                oauth_family=spec.oauth_family,
                supported_auth_types=list(spec.supported_auth_types),
                oauth_configured=configured[spec.oauth_family],
                oauth_client_editable=settings.jarvis_on_device and spec.oauth_family == "google",
                connection=conn_out,
            )
        )
    return IntegrationListResponse(items=items)


async def build_oauth_authorize_url(
    db: AsyncSession,
    user_id: str,
    provider: str,
    settings: Settings,
    server_url: str,
) -> OAuthAuthorizeResponse:
    spec = _get_provider_spec(provider)
    client_id, client_secret = await _load_oauth_client(db, user_id, spec.oauth_family, settings)
    if settings.jarvis_on_device:
        # Every start of the app has another port.
        redirect_uri = f"{server_url.rstrip('/')}/api/v1/integrations/google/callback"
    else:
        _, _, redirect_uri = _get_oauth_client_config(spec.oauth_family, settings)
    if not client_id or not client_secret:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "OAUTH_NOT_CONFIGURED",
                "message": f"OAuth2 is not configured for provider '{spec.provider}'",
                "details": {"provider": spec.provider, "oauth_family": spec.oauth_family},
            },
        )

    state, expires_in = _create_oauth_state(user_id, spec, settings, redirect_uri)
    params: dict[str, str] = {
        "client_id": client_id,
        "redirect_uri": redirect_uri,
        "response_type": "code",
        "state": state,
        "access_type": "offline",
        "prompt": "consent",
    }
    if spec.scopes:
        params["scope"] = " ".join(spec.scopes)
    if spec.oauth_family == "notion":
        params["owner"] = "user"
    else:
        params["code_challenge"] = _pkce_challenge(_pkce_verifier(state, settings))
        params["code_challenge_method"] = "S256"

    authorization_url = f"{spec.authorize_url}?{urlencode(params)}"
    return OAuthAuthorizeResponse(
        provider=spec.provider,
        authorization_url=authorization_url,
        state=state,
        expires_in=expires_in,
    )


async def _exchange_oauth_code(
    client: httpx.AsyncClient,
    spec: ProviderSpec,
    *,
    code: str,
    client_id: str,
    client_secret: str,
    redirect_uri: str,
    code_verifier: str,
) -> dict[str, Any]:
    if spec.oauth_family == "notion":
        resp = await client.post(
            spec.token_url,
            auth=(client_id, client_secret),
            json={
                "grant_type": "authorization_code",
                "code": code,
                "redirect_uri": redirect_uri,
            },
        )
    else:
        resp = await client.post(
            spec.token_url,
            data={
                "grant_type": "authorization_code",
                "code": code,
                "client_id": client_id,
                "client_secret": client_secret,
                "redirect_uri": redirect_uri,
                "code_verifier": code_verifier,
            },
        )

    if resp.status_code >= 400:
        sanitized = _sanitize_error_text(
            f"HTTP {resp.status_code}: {resp.text}",
            (code, client_secret, code_verifier),
        )
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "OAUTH_TOKEN_EXCHANGE_FAILED",
                "message": sanitized,
                "details": {"provider": spec.provider},
            },
        )

    try:
        data = resp.json()
    except ValueError as err:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "OAUTH_TOKEN_EXCHANGE_FAILED",
                "message": "Invalid JSON returned from OAuth token endpoint",
                "details": {"provider": spec.provider},
            },
        ) from err

    if not isinstance(data, dict) or not data.get("access_token"):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "OAUTH_TOKEN_EXCHANGE_FAILED",
                "message": "OAuth token response missing access_token",
                "details": {"provider": spec.provider},
            },
        )
    return data


async def _fetch_account_label(
    client: httpx.AsyncClient,
    spec: ProviderSpec,
    token_data: dict[str, Any],
) -> str | None:
    if spec.oauth_family == "notion":
        workspace = token_data.get("workspace_name")
        if isinstance(workspace, str) and workspace.strip():
            return workspace.strip()
        owner = token_data.get("owner")
        if isinstance(owner, dict):
            user_info = owner.get("user")
            if isinstance(user_info, dict) and isinstance(user_info.get("name"), str):
                return user_info["name"].strip() or None
        return None

    if spec.userinfo_url:
        access_token = token_data.get("access_token")
        if isinstance(access_token, str) and access_token:
            try:
                resp = await client.get(
                    spec.userinfo_url,
                    headers={"Authorization": f"Bearer {access_token}"},
                )
                if resp.status_code == 200:
                    info = resp.json()
                    if isinstance(info, dict):
                        label = info.get("email") or info.get("name")
                        if isinstance(label, str) and label.strip():
                            return label.strip()
            except Exception:
                return None
    return None


async def handle_oauth_callback(
    db: AsyncSession,
    oauth_family: str,
    code: str | None,
    state: str,
    settings: Settings,
    *,
    error: str | None = None,
    http_client: httpx.AsyncClient | None = None,
) -> IntegrationConnectionOut:
    state_payload = _consume_oauth_state(state, oauth_family, settings)
    if error:
        safe_err = _sanitize_error_text(error, ())
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "OAUTH_ACCESS_DENIED",
                "message": f"Authorization declined or failed: {safe_err}",
                "details": {"provider": str(state_payload["provider"]), "error": safe_err},
            },
        )
    if not code or not code.strip():
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "OAUTH_CODE_MISSING",
                "message": "Authorization code is required",
                "details": {"provider": str(state_payload["provider"])},
            },
        )
    user_id = str(state_payload["sub"])
    spec = _get_provider_spec(str(state_payload["provider"]))

    client_id, client_secret = await _load_oauth_client(db, user_id, spec.oauth_family, settings)
    redirect_uri = str(state_payload.get("redirect_uri") or "")
    code_verifier = _pkce_verifier(state, settings)
    if not client_id or not client_secret:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "OAUTH_NOT_CONFIGURED",
                "message": f"OAuth2 is not configured for provider '{spec.provider}'",
                "details": {"provider": spec.provider},
            },
        )

    if http_client is not None:
        token_data = await _exchange_oauth_code(
            http_client,
            spec,
            code=code,
            client_id=client_id,
            client_secret=client_secret,
            redirect_uri=redirect_uri,
            code_verifier=code_verifier,
        )
        account_label = await _fetch_account_label(http_client, spec, token_data)
    else:
        async with httpx.AsyncClient(timeout=15.0) as client:
            token_data = await _exchange_oauth_code(
                client,
                spec,
                code=code,
                client_id=client_id,
                client_secret=client_secret,
                redirect_uri=redirect_uri,
                code_verifier=code_verifier,
            )
            account_label = await _fetch_account_label(client, spec, token_data)

    existing = (
        await db.execute(
            select(IntegrationConnection).where(
                IntegrationConnection.user_id == user_id,
                IntegrationConnection.provider == spec.provider,
            )
        )
    ).scalar_one_or_none()

    existing_refresh: str | None = None
    if existing is not None and existing.auth_type == "oauth2":
        try:
            old_creds = _decrypt_credentials(existing, settings)
            if isinstance(old_creds.get("refresh_token"), str):
                existing_refresh = old_creds["refresh_token"]
        except Exception:
            existing_refresh = None

    refresh_token = token_data.get("refresh_token") or existing_refresh
    cred_payload: dict[str, Any] = {
        "access_token": str(token_data["access_token"]),
        "token_type": str(token_data.get("token_type") or "Bearer"),
    }
    if refresh_token:
        cred_payload["refresh_token"] = str(refresh_token)

    expires_at: datetime | None = None
    expires_in = token_data.get("expires_in")
    if isinstance(expires_in, (int, float)) and expires_in > 0:
        expires_at = datetime.now(UTC) + timedelta(seconds=int(expires_in))

    raw_scope = token_data.get("scope")
    if isinstance(raw_scope, str) and raw_scope.strip():
        scopes = [s for s in raw_scope.split() if s]
    else:
        scopes = list(spec.scopes)

    encrypted = encrypt_secret(json.dumps(cred_payload), settings.jarvis_encryption_key)

    if existing is None:
        conn = IntegrationConnection(
            user_id=user_id,
            provider=spec.provider,
            auth_type="oauth2",
            status="connected",
            account_label=account_label,
            scopes_json=scopes,
            encrypted_credentials=encrypted,
            expires_at=expires_at,
            last_error=None,
        )
        db.add(conn)
        await db.flush()
    else:
        conn = existing
        if conn.auth_type == "device":
            await forget_copies(db, user_id)
        conn.auth_type = "oauth2"
        conn.status = "connected"
        conn.account_label = account_label or conn.account_label
        conn.scopes_json = scopes
        conn.encrypted_credentials = encrypted
        conn.expires_at = expires_at
        conn.last_error = None

    await record_audit_log(
        db,
        user_id,
        actor="user",
        action_type="integration.connected",
        target_type="integration",
        target_id=conn.id,
        status="success",
        details={"provider": spec.provider, "auth_type": "oauth2"},
        commit=False,
    )
    await db.commit()
    await db.refresh(conn)
    return to_connection_out(conn, has_refresh_token=bool(refresh_token))


async def connect_direct_integration(
    db: AsyncSession,
    user_id: str,
    provider: str,
    req: IntegrationDirectConnectRequest,
    settings: Settings,
) -> IntegrationConnectionOut:
    spec = _get_provider_spec(provider)
    if req.auth_type in ("oauth2", "device") or req.auth_type not in spec.supported_auth_types:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "UNSUPPORTED_AUTH_TYPE",
                "message": (
                    f"Auth type '{req.auth_type}' is not supported for direct connect "
                    f"on provider '{spec.provider}'"
                ),
                "details": {"provider": spec.provider, "auth_type": req.auth_type},
            },
        )

    credential = req.credential
    if req.auth_type == "ics_url":
        credential = await validate_ics_url_async(
            req.credential,
            allow_private=settings.allow_private_ics_urls,
        )

    cred_payload = {req.auth_type: credential}
    encrypted = encrypt_secret(json.dumps(cred_payload), settings.jarvis_encryption_key)

    existing = (
        await db.execute(
            select(IntegrationConnection).where(
                IntegrationConnection.user_id == user_id,
                IntegrationConnection.provider == spec.provider,
            )
        )
    ).scalar_one_or_none()

    if existing is None:
        conn = IntegrationConnection(
            user_id=user_id,
            provider=spec.provider,
            auth_type=req.auth_type,
            status="connected",
            account_label=req.account_label,
            scopes_json=[],
            encrypted_credentials=encrypted,
            expires_at=None,
            last_error=None,
        )
        db.add(conn)
        await db.flush()
    else:
        conn = existing
        if conn.auth_type == "device":
            await forget_copies(db, user_id)
        conn.auth_type = req.auth_type
        conn.status = "connected"
        conn.account_label = req.account_label
        conn.scopes_json = []
        conn.encrypted_credentials = encrypted
        conn.expires_at = None
        conn.last_error = None

    await record_audit_log(
        db,
        user_id,
        actor="user",
        action_type="integration.connected",
        target_type="integration",
        target_id=conn.id,
        status="success",
        details={"provider": spec.provider, "auth_type": req.auth_type},
        commit=False,
    )
    await db.commit()
    await db.refresh(conn)
    return to_connection_out(conn, has_refresh_token=False)


async def disconnect_integration(
    db: AsyncSession,
    user_id: str,
    provider: str,
) -> IntegrationDisconnectResponse:
    spec = _get_provider_spec(provider)
    conn = (
        await db.execute(
            select(IntegrationConnection).where(
                IntegrationConnection.user_id == user_id,
                IntegrationConnection.provider == spec.provider,
            )
        )
    ).scalar_one_or_none()
    if conn is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "INTEGRATION_NOT_FOUND",
                "message": f"No connection found for provider '{spec.provider}'",
                "details": {"provider": spec.provider},
            },
        )

    conn_id = conn.id
    auth_type = conn.auth_type
    await db.delete(conn)
    if spec.provider == "google_calendar":
        await forget_copies(db, user_id)
    await record_audit_log(
        db,
        user_id,
        actor="user",
        action_type="integration.disconnected",
        target_type="integration",
        target_id=conn_id,
        status="success",
        details={"provider": spec.provider, "auth_type": auth_type},
        commit=False,
    )
    await db.commit()
    return IntegrationDisconnectResponse(provider=spec.provider, status="disconnected")


async def _mark_needs_reauth(
    db: AsyncSession,
    conn: IntegrationConnection,
    error_message: str,
    *,
    commit: bool = True,
) -> None:
    conn.status = "needs_reauth"
    conn.last_error = error_message
    if commit:
        await db.commit()
    else:
        await db.flush()
    raise HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail={
            "code": "INTEGRATION_REAUTH_REQUIRED",
            "message": f"Integration '{conn.provider}' requires re-authorization",
            "details": {"provider": conn.provider},
        },
    )


async def get_valid_credentials(
    db: AsyncSession,
    user_id: str,
    provider: str,
    settings: Settings,
    *,
    now_utc: datetime | None = None,
    http_client: httpx.AsyncClient | None = None,
    commit: bool = True,
) -> dict[str, Any]:
    spec = _get_provider_spec(provider)
    conn = (
        await db.execute(
            select(IntegrationConnection).where(
                IntegrationConnection.user_id == user_id,
                IntegrationConnection.provider == spec.provider,
            )
        )
    ).scalar_one_or_none()
    if conn is None or conn.status == "disconnected":
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "INTEGRATION_NOT_CONNECTED",
                "message": f"Provider '{spec.provider}' is not connected",
                "details": {"provider": spec.provider},
            },
        )

    if conn.status == "needs_reauth":
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={
                "code": "INTEGRATION_REAUTH_REQUIRED",
                "message": f"Integration '{spec.provider}' requires re-authorization",
                "details": {"provider": spec.provider},
            },
        )

    creds = _decrypt_credentials(conn, settings)
    if conn.auth_type != "oauth2":
        return creds

    now = ensure_utc(now_utc) or datetime.now(UTC)
    exp = ensure_utc(conn.expires_at)
    if exp is None or exp > now + timedelta(seconds=TOKEN_REFRESH_BUFFER_SECONDS):
        return creds

    refresh_token = str(creds.get("refresh_token") or "")
    access_token = str(creds.get("access_token") or "")
    client_id, client_secret = await _load_oauth_client(
        db, conn.user_id, spec.oauth_family, settings
    )

    if not refresh_token or not client_id or not client_secret:
        await _mark_needs_reauth(
            db,
            conn,
            "OAuth token expired and cannot be refreshed automatically",
            commit=commit,
        )

    secrets_to_redact = (refresh_token, access_token, client_secret)

    async def _do_refresh(client: httpx.AsyncClient) -> httpx.Response:
        if spec.oauth_family == "notion":
            return await client.post(
                spec.token_url,
                auth=(client_id, client_secret),
                json={
                    "grant_type": "refresh_token",
                    "refresh_token": refresh_token,
                },
            )
        return await client.post(
            spec.token_url,
            data={
                "grant_type": "refresh_token",
                "refresh_token": refresh_token,
                "client_id": client_id,
                "client_secret": client_secret,
            },
        )

    try:
        if http_client is not None:
            resp = await _do_refresh(http_client)
        else:
            async with httpx.AsyncClient(timeout=15.0) as client:
                resp = await _do_refresh(client)
    except httpx.HTTPError as err:
        sanitized = _sanitize_error_text(str(err), secrets_to_redact)
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "code": "INTEGRATION_UPSTREAM_UNAVAILABLE",
                "message": f"Token refresh network error: {sanitized}",
                "details": {"provider": conn.provider},
            },
        ) from err

    if resp.status_code >= 500:
        sanitized = _sanitize_error_text(
            f"HTTP {resp.status_code}: {resp.text}",
            secrets_to_redact,
        )
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "code": "INTEGRATION_UPSTREAM_UNAVAILABLE",
                "message": sanitized,
                "details": {"provider": conn.provider},
            },
        )

    if resp.status_code >= 400:
        sanitized = _sanitize_error_text(
            f"HTTP {resp.status_code}: {resp.text}",
            secrets_to_redact,
        )
        await _mark_needs_reauth(db, conn, sanitized, commit=commit)

    try:
        token_data = resp.json()
    except ValueError:
        await _mark_needs_reauth(
            db, conn, "Invalid JSON returned during OAuth token refresh", commit=commit
        )

    if not isinstance(token_data, dict) or not token_data.get("access_token"):
        await _mark_needs_reauth(
            db, conn, "OAuth token refresh response missing access_token", commit=commit
        )

    creds["access_token"] = str(token_data["access_token"])
    if token_data.get("refresh_token"):
        creds["refresh_token"] = str(token_data["refresh_token"])
    if token_data.get("token_type"):
        creds["token_type"] = str(token_data["token_type"])

    expires_in = token_data.get("expires_in")
    ttl_seconds = (
        int(expires_in) if isinstance(expires_in, (int, float)) and expires_in > 0 else 3600
    )
    conn.expires_at = now + timedelta(seconds=ttl_seconds)
    conn.encrypted_credentials = encrypt_secret(json.dumps(creds), settings.jarvis_encryption_key)
    conn.status = "connected"
    conn.last_error = None
    if commit:
        await db.commit()
        await db.refresh(conn)
    else:
        await db.flush()
    return creds
