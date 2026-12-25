import html

from fastapi import APIRouter, Query, Request, status
from fastapi.responses import HTMLResponse

from app.api.deps import CurrentUserDep, DbSessionDep, SettingsDep
from app.schemas.integration import (
    IntegrationConnectionOut,
    IntegrationDirectConnectRequest,
    IntegrationDisconnectResponse,
    IntegrationListResponse,
    OAuthAuthorizeResponse,
    OAuthClientRequest,
)
from app.services.integration import (
    build_oauth_authorize_url,
    connect_direct_integration,
    disconnect_integration,
    handle_oauth_callback,
    list_integrations,
    save_google_client,
)

router = APIRouter(prefix="/integrations", tags=["integrations"])


@router.get("", response_model=IntegrationListResponse)
async def get_integrations(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> IntegrationListResponse:
    return await list_integrations(db, current_user.id, settings)


@router.put("/google/client", status_code=status.HTTP_204_NO_CONTENT)
async def put_google_client(
    req: OAuthClientRequest,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> None:
    await save_google_client(db, current_user.id, req, settings)


@router.get("/{provider}/authorize", response_model=OAuthAuthorizeResponse)
async def authorize_integration(
    provider: str,
    request: Request,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> OAuthAuthorizeResponse:
    return await build_oauth_authorize_url(
        db, current_user.id, provider, settings, str(request.base_url)
    )


@router.get("/{oauth_family}/callback", response_model=None)
async def oauth_callback(
    oauth_family: str,
    request: Request,
    db: DbSessionDep,
    settings: SettingsDep,
    state: str = Query(..., min_length=1),
    code: str | None = Query(default=None),
    error: str | None = Query(default=None),
) -> IntegrationConnectionOut | HTMLResponse:
    conn = await handle_oauth_callback(
        db,
        oauth_family,
        code,
        state,
        settings,
        error=error,
    )
    accept_header = request.headers.get("accept", "").lower()
    if "text/html" in accept_header:
        provider_label = html.escape(conn.provider.replace("_", " ").title())
        account_html = (
            f"<p>Account: <strong>{html.escape(conn.account_label)}</strong></p>"
            if conn.account_label
            else ""
        )
        content = (
            "<!doctype html>"
            '<html lang="en"><head><meta charset="utf-8">'
            '<meta name="viewport" content="width=device-width,initial-scale=1">'
            "<title>JARVIS — Connected</title>"
            "<style>body{font-family:system-ui,-apple-system,sans-serif;max-width:480px;"
            "margin:48px auto;padding:0 20px;color:#111;line-height:1.5}"
            ".card{border:1px solid #e5e7eb;border-radius:12px;padding:24px}"
            "h1{font-size:1.25rem;margin:0 0 8px}</style></head>"
            "<body><div class=\"card\">"
            f"<h1>{provider_label} Connected to JARVIS</h1>"
            f"{account_html}"
            "<p>Connected to JARVIS &mdash; you can close this tab and return to the app.</p>"
            "</div></body></html>"
        )
        return HTMLResponse(content=content, status_code=200)
    return conn


@router.post("/{provider}/connect", response_model=IntegrationConnectionOut)
async def connect_integration(
    provider: str,
    req: IntegrationDirectConnectRequest,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> IntegrationConnectionOut:
    return await connect_direct_integration(db, current_user.id, provider, req, settings)


@router.delete("/{provider}", response_model=IntegrationDisconnectResponse)
async def delete_integration(
    provider: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> IntegrationDisconnectResponse:
    return await disconnect_integration(db, current_user.id, provider)
