from fastapi import APIRouter, status

from app.api.deps import CurrentUserDep, DbSessionDep, SettingsDep
from app.schemas.auth import (
    AccountUpdateRequest,
    AuthStatusResponse,
    LoginRequest,
    LogoutRequest,
    LogoutResponse,
    OnDeviceSignInRequest,
    PasswordChangeRequest,
    RefreshTokenRequest,
    RegisterRequest,
    SetupRequest,
    TokenResponse,
    UserOut,
)
from app.services import auth as auth_service

router = APIRouter(prefix="/auth", tags=["auth"])


@router.get("/status", response_model=AuthStatusResponse)
async def auth_status(
    db: DbSessionDep,
    settings: SettingsDep,
) -> AuthStatusResponse:
    return await auth_service.get_auth_status(db, settings)


@router.post("/setup", response_model=TokenResponse, status_code=status.HTTP_201_CREATED)
async def setup(
    req: SetupRequest,
    db: DbSessionDep,
    settings: SettingsDep,
) -> TokenResponse:
    return await auth_service.setup_first_owner(db, req, settings)


@router.post("/register", response_model=TokenResponse, status_code=status.HTTP_201_CREATED)
async def register(
    req: RegisterRequest,
    db: DbSessionDep,
    settings: SettingsDep,
) -> TokenResponse:
    return await auth_service.register_user(db, req, settings)


@router.post("/login", response_model=TokenResponse)
async def login(
    req: LoginRequest,
    db: DbSessionDep,
    settings: SettingsDep,
) -> TokenResponse:
    return await auth_service.login_user(db, req, settings)


@router.post("/on-device", response_model=TokenResponse)
async def on_device_sign_in(
    req: OnDeviceSignInRequest,
    db: DbSessionDep,
    settings: SettingsDep,
) -> TokenResponse:
    return await auth_service.sign_in_on_device(db, req, settings)


@router.post("/refresh", response_model=TokenResponse)
async def refresh(
    req: RefreshTokenRequest,
    db: DbSessionDep,
    settings: SettingsDep,
) -> TokenResponse:
    return await auth_service.refresh_tokens(db, req.refresh_token, settings)


@router.post("/logout", response_model=LogoutResponse)
async def logout(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    req: LogoutRequest | None = None,
) -> LogoutResponse:
    token_str = req.refresh_token if req is not None else None
    await auth_service.logout_user(db, current_user, token_str)
    return LogoutResponse(status="logged_out")


@router.get("/me", response_model=UserOut)
async def get_me(current_user: CurrentUserDep) -> UserOut:
    return UserOut.model_validate(current_user)


@router.patch("/me", response_model=UserOut)
async def update_me(
    req: AccountUpdateRequest,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> UserOut:
    return await auth_service.update_account(db, current_user, req)


@router.post("/password", response_model=TokenResponse)
async def change_password(
    req: PasswordChangeRequest,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> TokenResponse:
    return await auth_service.change_password(db, current_user, req, settings)
