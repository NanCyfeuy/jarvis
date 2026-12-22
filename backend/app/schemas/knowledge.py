from typing import Literal

from pydantic import BaseModel


class DriveFileSummary(BaseModel):
    id: str
    name: str
    mime_type: str
    modified_time: str | None = None
    web_view_link: str | None = None
    size: int | None = None


class DriveFileListResponse(BaseModel):
    connected: bool
    items: list[DriveFileSummary]
    total: int


class DriveFileContentResponse(BaseModel):
    file: DriveFileSummary
    content_text: str
    truncated: bool = False


class NotionPageSummary(BaseModel):
    id: str
    object_type: Literal["page", "database"]
    title: str
    last_edited_time: str | None = None
    url: str | None = None


class NotionSearchResponse(BaseModel):
    connected: bool
    items: list[NotionPageSummary]
    total: int


class NotionPageDetailResponse(BaseModel):
    page: NotionPageSummary
    content_text: str
    truncated: bool = False
