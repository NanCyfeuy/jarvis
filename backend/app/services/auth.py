import secrets
from datetime import UTC, datetime

from fastapi import HTTPException, status
from sqlalchemy import delete, func, or_, select, update
from sqlalchemy.exc import IntegrityError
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
    AccountUpdateRequest,
    AuthStatusResponse,
    LoginRequest,
    OnDeviceSignInRequest,
    PasswordChangeRequest,
    RegisterRequest,
    SetupRequest,
    TokenResponse,
    UserOut,
)
from app.services.audit import record_audit_log


def _user_exists_error() -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_409_CONFLICT,
        detail={
            "code": "USER_ALREADY_EXISTS",
            "message": "A user with this email or username already exists",
            "details": {},
        },
    )


async def _ensure_identifiers_free(
    db: AsyncSession,
    identifiers: list[str],
    *,
    exclude_user_id: str | None = None,
) -> None:
    """Reject a value that is already another user's email or username.

    Login accepts either one as the identifier, so both columns share a namespace.
    """
    if not identifiers:
        return
    lowered = [value.lower() for value in identifiers]
    query = select(User.id).where(
        or_(
            func.lower(User.email).in_(lowered),
            func.lower(User.username).in_(lowered),
        )
    )
    if exclude_user_id is not None:
        query = query.where(User.id != exclude_user_id)
    if (await db.execute(query.limit(1))).first() is not None:
        raise _user_exists_error()


def _require_current_password(user: User, password: str) -> None:
    # Not a 401: clients treat that as an expired session.
    if not verify_password(password, user.password_hash):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "INVALID_CURRENT_PASSWORD",
                "message": "Current password is incorrect",
                "details": {},
            },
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

    await _ensure_identifiers_free(db, [norm_email, norm_username])

    pwd_hash = hash_password(req.password)
    user = User(
        email=norm_email,
        username=norm_username,
        password_hash=pwd_hash,
        role="user",
        is_active=True,
    )
    db.add(user)
    try:
        await db.flush()
    except IntegrityError as err:
        await db.rollback()
        raise _user_exists_error() from err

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


async def sign_in_on_device(
    db: AsyncSession,
    req: OnDeviceSignInRequest,
    settings: Settings,
) -> TokenResponse:
    """Sign the phone's owner in without a password; the app key already proved who asks."""
    if not settings.jarvis_on_device:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "NOT_ON_DEVICE",
                "message": "This server needs a username and password",
                "details": {},
            },
        )

    owners = select(User).where(User.role == "owner").order_by(User.created_at, User.id)
    user = (await db.execute(owners.limit(1))).scalar_one_or_none()
    if user is None:
        return await setup_first_owner(
            db,
            SetupRequest(
                username=req.username or "Owner",
                email="owner@jarvis.local",
                # Nobody types it: this mode has no password form.
                password=secrets.token_urlsafe(32),
            ),
            settings,
        )

    if req.username is not None:
        user.username = req.username
    # Every sign-in adds a session, so the ones that ended are dropped here.
    await db.execute(
        delete(RefreshToken).where(
            RefreshToken.user_id == user.id,
            RefreshToken.expires_at <= datetime.now(UTC),
        )
    )
    raw_refresh, token_hash, expires_at = create_refresh_token(
        user_id=user.id,
        secret=settings.jarvis_jwt_secret,
        expire_days=settings.jarvis_jwt_refresh_expire_days,
    )
    db.add(RefreshToken(user_id=user.id, token_hash=token_hash, expires_at=expires_at))
    await db.commit()
    await db.refresh(user)

    return TokenResponse(
        access_token=create_access_token(
            user_id=user.id,
            role=user.role,
            secret=settings.jarvis_jwt_secret,
            expire_minutes=settings.jarvis_jwt_access_expire_minutes,
        ),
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

    # Same lock order as change_password; the token may have been revoked meanwhile.
    await db.execute(select(User.id).where(User.id == user.id).with_for_update())
    claimed = await db.execute(
        update(RefreshToken)
        .where(RefreshToken.id == token_record.id, RefreshToken.revoked_at.is_(None))
        .values(revoked_at=now)
        .returning(RefreshToken.id)
    )
    if claimed.first() is None:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={
                "code": "INVALID_TOKEN",
                "message": "Refresh token is invalid or revoked",
                "details": {},
            },
        )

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


async def change_password(
    db: AsyncSession,
    current_user: User,
    req: PasswordChangeRequest,
    settings: Settings,
) -> TokenResponse:
    # Locked so that a refresh in progress cannot add a session after the revocation.
    await db.refresh(current_user, with_for_update=True)
    _require_current_password(current_user, req.current_password)
    if req.new_password == req.current_password:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "PASSWORD_UNCHANGED",
                "message": "New password must differ from the current password",
                "details": {},
            },
        )

    current_user.password_hash = hash_password(req.new_password)
    await db.execute(
        update(RefreshToken)
        .where(
            RefreshToken.user_id == current_user.id,
            RefreshToken.revoked_at.is_(None),
        )
        .values(revoked_at=datetime.now(UTC))
    )

    access_token = create_access_token(
        user_id=current_user.id,
        role=current_user.role,
        secret=settings.jarvis_jwt_secret,
        expire_minutes=settings.jarvis_jwt_access_expire_minutes,
    )
    raw_refresh, token_hash, expires_at = create_refresh_token(
        user_id=current_user.id,
        secret=settings.jarvis_jwt_secret,
        expire_days=settings.jarvis_jwt_refresh_expire_days,
    )
    db.add(
        RefreshToken(
            user_id=current_user.id,
            token_hash=token_hash,
            expires_at=expires_at,
        )
    )
    await record_audit_log(
        db,
        current_user.id,
        actor="user",
        action_type="change_password",
        target_type="user",
        target_id=current_user.id,
    )
    await db.commit()
    await db.refresh(current_user)

    return TokenResponse(
        access_token=access_token,
        refresh_token=raw_refresh,
        token_type="bearer",
        user=UserOut.model_validate(current_user),
    )


async def update_account(
    db: AsyncSession,
    current_user: User,
    req: AccountUpdateRequest,
) -> UserOut:
    _require_current_password(current_user, req.current_password)

    changes: dict[str, str] = {}
    if req.email is not None and req.email.strip().lower() != current_user.email:
        changes["email"] = req.email.strip().lower()
    if req.username is not None and req.username.strip() != current_user.username:
        changes["username"] = req.username.strip()
    if not changes:
        return UserOut.model_validate(current_user)

    await _ensure_identifiers_free(db, list(changes.values()), exclude_user_id=current_user.id)

    for field, value in changes.items():
        setattr(current_user, field, value)
    await record_audit_log(
        db,
        current_user.id,
        actor="user",
        action_type="update_account",
        target_type="user",
        target_id=current_user.id,
        details={"changed": sorted(changes)},
    )
    try:
        await db.commit()
    except IntegrityError as err:
        await db.rollback()
        raise _user_exists_error() from err
    await db.refresh(current_user)
    return UserOut.model_validate(current_user)
