from pydantic import BaseModel, Field

from app.services.backup import MIN_PASSWORD_LENGTH


class BackupRequest(BaseModel):
    password: str = Field(min_length=MIN_PASSWORD_LENGTH, max_length=1000)


class RestoreResponse(BaseModel):
    """The data in the backup replaces the current data when the app starts again."""

    status: str = "restart_required"
