from datetime import UTC, datetime

from fastapi import HTTPException, status
from sqlalchemy import func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.core.security import (
    create_access_token,
    create_refresh_token,
    decode_token,
    hash_password,
    hash_token,
    verify_password,
)
from app.models.user import RefreshToken, User, UserPreference
from app.schemas.auth import (
    AuthStatusResponse,
    LoginRequest,
    RegisterRequest,
    SetupRequest,
    TokenResponse,
    UserOut,
)


async def get_auth_status(db: AsyncSession, settings: Settings) -> AuthStatusResponse:
    result = await db.execute(select(func.count()).select_from(User).where(User.role == "owner"))
    owner_count = result.scalar() or 0
    return AuthStatusResponse(
        needs_setup=(owner_count == 0),
        allow_signup=settings.allow_signup,
    )


async def setup_first_owner(
    db: AsyncSession,
    req: SetupRequest,
    settings: Settings,
) -> TokenResponse:
    owner_result = await db.execute(
        select(func.count()).select_from(User).where(User.role == "owner")
    )
    if (owner_result.scalar() or 0) > 0:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "SETUP_ALREADY_COMPLETED",
                "message": "First-run owner setup has already been completed",
                "details": {},
            },
        )

    norm_email = req.email.strip().lower()
    norm_username = req.username.strip()
    pwd_hash = hash_password(req.password)

    user = User(
        email=norm_email,
        username=norm_username,
        password_hash=pwd_hash,
        role="owner",
        is_active=True,
    )
    db.add(user)
    await db.flush()

    user_pref = UserPreference(user_id=user.id)
    db.add(user_pref)

    access_token = create_access_token(
        user_id=user.id,
        role=user.role,
        secret=settings.jarvis_jwt_secret,
        expire_minutes=settings.jarvis_jwt_access_expire_minutes,
    )
    raw_refresh, token_hash, expires_at = create_refresh_token(
        user_id=user.id,
        secret=settings.jarvis_jwt_secret,
        expire_days=settings.jarvis_jwt_refresh_expire_days,
    )
    refresh_rec = RefreshToken(
        user_id=user.id,
        token_hash=token_hash,
        expires_at=expires_at,
    )
    db.add(refresh_rec)
    await db.commit()
    await db.refresh(user)

    return TokenResponse(
        access_token=access_token,
        refresh_token=raw_refresh,
        token_type="bearer",
        user=UserOut.model_validate(user),
    )


async def register_user(
    db: AsyncSession,
    req: RegisterRequest,
    settings: Settings,
) -> TokenResponse:
    if not settings.allow_signup:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail={
                "code": "SIGNUP_DISABLED",
                "message": "User registration is disabled on this server",
                "details": {},
            },
        )

    norm_email = req.email.strip().lower()
    norm_username = req.username.strip()

    existing = await db.execute(
        select(User).where(
            or_(
                func.lower(User.email) == norm_email,
                func.lower(User.username) == norm_username.lower(),
            )
        )
    )
    if existing.scalar_one_or_none() is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "USER_ALREADY_EXISTS",
                "message": "A user with this email or username already exists",
                "details": {},
            },
        )

    pwd_hash = hash_password(req.password)
    user = User(
        email=norm_email,
        username=norm_username,
        password_hash=pwd_hash,
        role="user",
        is_active=True,
    )
    db.add(user)
    await db.flush()

    user_pref = UserPreference(user_id=user.id)
    db.add(user_pref)

    access_token = create_access_token(
        user_id=user.id,
        role=user.role,
        secret=settings.jarvis_jwt_secret,
        expire_minutes=settings.jarvis_jwt_access_expire_minutes,
    )
    raw_refresh, token_hash, expires_at = create_refresh_token(
        user_id=user.id,
        secret=settings.jarvis_jwt_secret,
        expire_days=settings.jarvis_jwt_refresh_expire_days,
    )
    refresh_rec = RefreshToken(
        user_id=user.id,
        token_hash=token_hash,
        expires_at=expires_at,
    )
    db.add(refresh_rec)
    await db.commit()
    await db.refresh(user)

    return TokenResponse(
        access_token=access_token,
        refresh_token=raw_refresh,
        token_type="bearer",
        user=UserOut.model_validate(user),
    )


async def login_user(
    db: AsyncSession,
    req: LoginRequest,
    settings: Settings,
) -> TokenResponse:
    identifier = req.identifier.strip()
    result = await db.execute(
        select(User).where(
            or_(
                func.lower(User.email) == identifier.lower(),
                User.username == identifier,
            )
        )
    )
    user = result.scalar_one_or_none()
    if user is None or not user.is_active or not verify_password(req.password, user.password_hash):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={
                "code": "INVALID_CREDENTIALS",
                "message": "Invalid email/username or password",
                "details": {},
            },
        )

    access_token = create_access_token(
        user_id=user.id,
        role=user.role,
        secret=settings.jarvis_jwt_secret,
        expire_minutes=settings.jarvis_jwt_access_expire_minutes,
    )
    raw_refresh, token_hash, expires_at = create_refresh_token(
        user_id=user.id,
        secret=settings.jarvis_jwt_secret,
        expire_days=settings.jarvis_jwt_refresh_expire_days,
    )
    refresh_rec = RefreshToken(
        user_id=user.id,
        token_hash=token_hash,
        expires_at=expires_at,
    )
    db.add(refresh_rec)
    await db.commit()
    await db.refresh(user)

    return TokenResponse(
        access_token=access_token,
        refresh_token=raw_refresh,
        token_type="bearer",
        user=UserOut.model_validate(user),
    )


async def refresh_tokens(
    db: AsyncSession,
    refresh_token_str: str,
    settings: Settings,
) -> TokenResponse:
    try:
        decode_token(
            refresh_token_str,
            secret=settings.jarvis_jwt_secret,
            expected_type="refresh",
        )
    except ValueError as err:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={
                "code": "INVALID_TOKEN",
                "message": f"Invalid refresh token: {err}",
                "details": {},
            },
        ) from err

    token_hash = hash_token(refresh_token_str)
    result = await db.execute(select(RefreshToken).where(RefreshToken.token_hash == token_hash))
    token_record = result.scalar_one_or_none()
    now = datetime.now(UTC)

    if token_record is None or token_record.revoked_at is not None:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={
                "code": "INVALID_TOKEN",
                "message": "Refresh token is invalid or revoked",
                "details": {},
            },
        )

    rec_exp = token_record.expires_at
    if rec_exp.tzinfo is None:
        rec_exp = rec_exp.replace(tzinfo=UTC)
    if rec_exp <= now:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={
                "code": "INVALID_TOKEN",
                "message": "Refresh token has expired",
                "details": {},
            },
        )

    user_result = await db.execute(select(User).where(User.id == token_record.user_id))
    user = user_result.scalar_one_or_none()
    if user is None or not user.is_active:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={
                "code": "UNAUTHORIZED",
                "message": "User inactive or not found",
                "details": {},
            },
        )

    token_record.revoked_at = now

    new_access = create_access_token(
        user_id=user.id,
        role=user.role,
        secret=settings.jarvis_jwt_secret,
        expire_minutes=settings.jarvis_jwt_access_expire_minutes,
    )
    new_refresh, new_hash, new_exp = create_refresh_token(
        user_id=user.id,
        secret=settings.jarvis_jwt_secret,
        expire_days=settings.jarvis_jwt_refresh_expire_days,
    )
    new_token_rec = RefreshToken(
        user_id=user.id,
        token_hash=new_hash,
        expires_at=new_exp,
    )
    db.add(new_token_rec)
    await db.commit()

    return TokenResponse(
        access_token=new_access,
        refresh_token=new_refresh,
        token_type="bearer",
        user=UserOut.model_validate(user),
    )


async def logout_user(
    db: AsyncSession,
    current_user: User,
    refresh_token_str: str | None,
) -> None:
    now = datetime.now(UTC)
    if refresh_token_str:
        t_hash = hash_token(refresh_token_str)
        result = await db.execute(
            select(RefreshToken).where(
                RefreshToken.user_id == current_user.id,
                RefreshToken.token_hash == t_hash,
            )
        )
        token_record = result.scalar_one_or_none()
        if token_record is not None:
            token_record.revoked_at = now
    else:
        result = await db.execute(
            select(RefreshToken).where(
                RefreshToken.user_id == current_user.id,
                RefreshToken.revoked_at.is_(None),
            )
        )
        for tok in result.scalars().all():
            tok.revoked_at = now
    await db.commit()
