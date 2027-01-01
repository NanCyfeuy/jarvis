from datetime import datetime
from typing import Literal
from urllib.parse import urlparse

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

IntegrationProvider = Literal["google_calendar", "gmail", "google_drive", "notion"]
IntegrationAuthType = Literal["oauth2", "ics_url", "api_token", "device"]
IntegrationStatus = Literal["connected", "needs_reauth", "disconnected"]


class IntegrationConnectionOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    provider: IntegrationProvider
    auth_type: IntegrationAuthType
    status: IntegrationStatus
    account_label: str | None = None
    scopes: list[str] = Field(default_factory=list)
    has_refresh_token: bool = False
    expires_at: datetime | None = None
    last_error: str | None = None
    created_at: datetime
    updated_at: datetime


class IntegrationCatalogItem(BaseModel):
    provider: IntegrationProvider
    display_name: str
    description: str
    oauth_family: str
    supported_auth_types: list[IntegrationAuthType]
    oauth_configured: bool
    oauth_client_editable: bool = False
    connection: IntegrationConnectionOut | None = None


class IntegrationListResponse(BaseModel):
    items: list[IntegrationCatalogItem]


class OAuthClientRequest(BaseModel):
    """The owner's own Google OAuth client of the type Desktop app."""

    client_id: str = Field(max_length=255, pattern=r"^\s*[\w.-]+\.apps\.googleusercontent\.com\s*$")
    client_secret: str = Field(min_length=1, max_length=255)

    @field_validator("client_id", "client_secret")
    @classmethod
    def strip_value(cls, v: str) -> str:
        cleaned = v.strip()
        if not cleaned:
            raise ValueError("value must not be empty")
        return cleaned


class OAuthAuthorizeResponse(BaseModel):
    provider: IntegrationProvider
    authorization_url: str
    state: str
    expires_in: int


class IntegrationDirectConnectRequest(BaseModel):
    auth_type: IntegrationAuthType
    credential: str = Field(..., min_length=1, max_length=4096)
    account_label: str | None = Field(default=None, max_length=255)

    @field_validator("credential")
    @classmethod
    def validate_credential(cls, v: str) -> str:
        cleaned = v.strip()
        if not cleaned:
            raise ValueError("credential must not be empty")
        return cleaned

    @field_validator("account_label")
    @classmethod
    def validate_account_label(cls, v: str | None) -> str | None:
        if v is None:
            return None
        cleaned = v.strip()
        return cleaned or None

    @model_validator(mode="after")
    def validate_credential_for_auth_type(self) -> "IntegrationDirectConnectRequest":
        if self.auth_type == "ics_url":
            parsed = urlparse(self.credential)
            if parsed.scheme not in ("http", "https") or not parsed.netloc:
                raise ValueError("ics_url must be a valid http:// or https:// URL")
        return self


class IntegrationDisconnectResponse(BaseModel):
    provider: IntegrationProvider
    status: Literal["disconnected"] = "disconnected"
