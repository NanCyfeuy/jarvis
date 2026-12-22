from fastapi import APIRouter, Query

from app.api.deps import CurrentUserDep, DbSessionDep, SettingsDep
from app.schemas.integration import (
    IntegrationConnectionOut,
    IntegrationDirectConnectRequest,
    IntegrationDisconnectResponse,
    IntegrationListResponse,
    OAuthAuthorizeResponse,
)
from app.services.integration import (
    build_oauth_authorize_url,
    connect_direct_integration,
    disconnect_integration,
    handle_oauth_callback,
    list_integrations,
)

router = APIRouter(prefix="/integrations", tags=["integrations"])


@router.get("", response_model=IntegrationListResponse)
async def get_integrations(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> IntegrationListResponse:
    return await list_integrations(db, current_user.id, settings)


@router.get("/{provider}/authorize", response_model=OAuthAuthorizeResponse)
async def authorize_integration(
    provider: str,
    current_user: CurrentUserDep,
    settings: SettingsDep,
) -> OAuthAuthorizeResponse:
    return build_oauth_authorize_url(current_user.id, provider, settings)


@router.get("/{oauth_family}/callback", response_model=IntegrationConnectionOut)
async def oauth_callback(
    oauth_family: str,
    db: DbSessionDep,
    settings: SettingsDep,
    state: str = Query(..., min_length=1),
    code: str | None = Query(default=None),
    error: str | None = Query(default=None),
) -> IntegrationConnectionOut:
    return await handle_oauth_callback(
        db,
        oauth_family,
        code,
        state,
        settings,
        error=error,
    )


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
