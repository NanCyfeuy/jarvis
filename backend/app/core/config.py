import logging
from functools import lru_cache
from pathlib import Path

from pydantic_settings import BaseSettings, SettingsConfigDict

logger = logging.getLogger(__name__)

DEFAULT_DEV_JWT_SECRET = "dev-only-insecure-jwt-secret-change-in-production"


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=(".env", "../.env"),
        env_file_encoding="utf-8",
        extra="ignore",
    )

    jarvis_app_name: str = "JARVIS"
    jarvis_version: str = "0.10.0"
    jarvis_env: str = "development"
    jarvis_host: str = "0.0.0.0"
    jarvis_port: int = 8000
    jarvis_cors_origins: str = "*"

    # Set by app/on_device.py, where the server runs inside the Android app for one user.
    jarvis_on_device: bool = False
    jarvis_app_key: str = ""

    jarvis_routine_scheduler_enabled: bool = True
    jarvis_routine_scheduler_poll_seconds: int = 60

    jarvis_allow_private_ics_urls: bool | None = None
    jarvis_vision_rate_limit_per_minute: int = 10

    database_url: str = "sqlite+aiosqlite:///./data/jarvis.db"

    jarvis_jwt_secret: str = DEFAULT_DEV_JWT_SECRET
    jarvis_jwt_access_expire_minutes: int = 30
    jarvis_jwt_refresh_expire_days: int = 30
    jarvis_encryption_key: str = ""
    allow_signup: bool = False

    jarvis_llm_smart_provider: str = "gemini"
    jarvis_llm_smart_model: str = "gemini-3.5-flash-lite"
    jarvis_llm_smart_api_key: str = ""
    jarvis_llm_smart_base_url: str = ""

    jarvis_llm_fast_provider: str = "gemini"
    jarvis_llm_fast_model: str = "gemini-3.5-flash-lite"
    jarvis_llm_fast_api_key: str = ""
    jarvis_llm_fast_base_url: str = ""

    google_oauth_client_id: str = ""
    google_oauth_client_secret: str = ""
    google_oauth_redirect_uri: str = "http://localhost:8000/api/v1/integrations/google/callback"

    notion_oauth_client_id: str = ""
    notion_oauth_client_secret: str = ""
    notion_oauth_redirect_uri: str = "http://localhost:8000/api/v1/integrations/notion/callback"

    @property
    def allow_private_ics_urls(self) -> bool:
        if self.jarvis_allow_private_ics_urls is not None:
            return self.jarvis_allow_private_ics_urls
        return self.jarvis_env.strip().lower() in {"development", "test"}

    @property
    def cors_origins_list(self) -> list[str]:
        if self.jarvis_cors_origins.strip() == "*":
            return ["*"]
        return [o.strip() for o in self.jarvis_cors_origins.split(",") if o.strip()]

    @property
    def db_dialect(self) -> str:
        url = self.database_url.lower()
        if url.startswith(("postgresql", "postgres://")):
            return "postgresql"
        if url.startswith("sqlite"):
            return "sqlite"
        return url.split(":", 1)[0]

    def ensure_sqlite_dir(self) -> None:
        if not self.database_url.startswith("sqlite"):
            return
        prefix = ":///"
        idx = self.database_url.find(prefix)
        if idx == -1:
            return
        db_path = self.database_url[idx + len(prefix) :]
        if db_path and db_path != ":memory:":
            Path(db_path).parent.mkdir(parents=True, exist_ok=True)

    def validate_runtime_security(self) -> None:
        # Sign-in needs no password in this mode, so the key is never optional.
        if self.jarvis_on_device and len(self.jarvis_app_key) < 32:
            raise RuntimeError("On-device mode needs a JARVIS_APP_KEY of at least 32 characters")

        weak_vars: list[str] = []

        jwt_val = self.jarvis_jwt_secret.strip()
        if (
            not jwt_val
            or len(jwt_val) < 16
            or jwt_val == DEFAULT_DEV_JWT_SECRET
            or jwt_val.lower().startswith("change-me")
        ):
            weak_vars.append("JARVIS_JWT_SECRET")

        enc_val = self.jarvis_encryption_key.strip()
        if not enc_val or enc_val.lower().startswith("change-me"):
            weak_vars.append("JARVIS_ENCRYPTION_KEY")

        if not weak_vars:
            return

        joined = ", ".join(weak_vars)
        if self.jarvis_env.strip().lower() != "development":
            raise RuntimeError(
                f"Insecure runtime configuration for {self.jarvis_env!r} environment: "
                f"configure strong values for {joined}"
            )

        logger.warning(
            "Using weak or default security configuration in development mode for: %s",
            joined,
        )


@lru_cache
def get_settings() -> Settings:
    return Settings()
