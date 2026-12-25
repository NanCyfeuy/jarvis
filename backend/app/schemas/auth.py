from datetime import datetime

from pydantic import BaseModel, ConfigDict, Field, field_validator


def _strip_non_empty(value: str, field_name: str) -> str:
    cleaned = value.strip()
    if not cleaned:
        raise ValueError(f"{field_name} must not be blank")
    return cleaned


def _validate_email(value: str) -> str:
    cleaned = _strip_non_empty(value, "Email")
    if any(ch.isspace() for ch in cleaned) or cleaned.count("@") != 1:
        raise ValueError("Invalid email address")
    local, domain = cleaned.split("@", 1)
    if (
        not local
        or not domain
        or "." not in domain
        or domain.startswith(".")
        or domain.endswith(".")
        or ".." in domain
    ):
        raise ValueError("Invalid email address")
    return cleaned


class AuthStatusResponse(BaseModel):
    needs_setup: bool
    allow_signup: bool


class UserOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    email: str
    username: str
    role: str
    is_active: bool
    created_at: datetime


class SetupRequest(BaseModel):
    email: str = Field(min_length=3, max_length=255)
    username: str = Field(min_length=1, max_length=100)
    password: str = Field(min_length=8)

    @field_validator("email")
    @classmethod
    def validate_email(cls, v: str) -> str:
        return _validate_email(v)

    @field_validator("username")
    @classmethod
    def validate_username(cls, v: str) -> str:
        return _strip_non_empty(v, "Username")


class RegisterRequest(BaseModel):
    email: str = Field(min_length=3, max_length=255)
    username: str = Field(min_length=1, max_length=100)
    password: str = Field(min_length=8)

    @field_validator("email")
    @classmethod
    def validate_email(cls, v: str) -> str:
        return _validate_email(v)

    @field_validator("username")
    @classmethod
    def validate_username(cls, v: str) -> str:
        return _strip_non_empty(v, "Username")


class OnDeviceSignInRequest(BaseModel):
    """The name is used when the owner is created, and renames an existing owner."""

    username: str | None = Field(default=None, min_length=1, max_length=100)

    @field_validator("username")
    @classmethod
    def validate_username(cls, v: str | None) -> str | None:
        return None if v is None else _strip_non_empty(v, "Username")


class LoginRequest(BaseModel):
    identifier: str = Field(min_length=1)
    password: str = Field(min_length=1)

    @field_validator("identifier")
    @classmethod
    def validate_identifier(cls, v: str) -> str:
        return _strip_non_empty(v, "Identifier")


class PasswordChangeRequest(BaseModel):
    current_password: str = Field(min_length=1)
    new_password: str = Field(min_length=8)


class AccountUpdateRequest(BaseModel):
    """Partial update: an omitted field stays as it is, `null` is rejected."""

    model_config = ConfigDict(extra="forbid")

    username: str | None = Field(default=None, min_length=1, max_length=100)
    email: str | None = Field(default=None, min_length=3, max_length=255)
    current_password: str = Field(min_length=1)

    # Validators do not run for defaults, so None here means an explicit null.
    @field_validator("email")
    @classmethod
    def validate_email(cls, v: str | None) -> str:
        if v is None:
            raise ValueError("Email must not be null")
        return _validate_email(v)

    @field_validator("username")
    @classmethod
    def validate_username(cls, v: str | None) -> str:
        if v is None:
            raise ValueError("Username must not be null")
        return _strip_non_empty(v, "Username")


class RefreshTokenRequest(BaseModel):
    refresh_token: str = Field(min_length=1)


class LogoutRequest(BaseModel):
    refresh_token: str | None = None


class TokenResponse(BaseModel):
    access_token: str
    refresh_token: str
    token_type: str = "bearer"
    user: UserOut | None = None


class LogoutResponse(BaseModel):
    status: str = "logged_out"
