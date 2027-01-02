from datetime import datetime
from typing import Literal

from pydantic import BaseModel, Field, field_validator

MAX_BODY_LENGTH = 100_000
# The hues of the app.
NoteColor = Literal["orange", "blue", "cyan", "violet", "green", "grey", "red"]


def _strip(value: str | None) -> str | None:
    return None if value is None else value.strip()


def _clean_body(value: str | None) -> str | None:
    return None if value is None else value.replace("\r\n", "\n").replace("\r", "\n")


def _clean_course(value: str | None) -> str | None:
    return (value or "").strip() or None


class NoteCreate(BaseModel):
    title: str = Field(default="", max_length=255)
    body: str = Field(default="", max_length=MAX_BODY_LENGTH)
    course: str | None = Field(default=None, max_length=100)
    is_pinned: bool = False
    color: NoteColor | None = None
    is_archived: bool = False

    _title = field_validator("title")(_strip)
    _body = field_validator("body")(_clean_body)
    _course = field_validator("course")(_clean_course)


class NoteUpdate(BaseModel):
    title: str | None = Field(default=None, max_length=255)
    body: str | None = Field(default=None, max_length=MAX_BODY_LENGTH)
    course: str | None = Field(default=None, max_length=100)
    is_pinned: bool | None = None
    # Sent as null, the colour goes.
    color: NoteColor | None = None
    is_archived: bool | None = None

    _title = field_validator("title")(_strip)
    _body = field_validator("body")(_clean_body)
    _course = field_validator("course")(_clean_course)


class NoteSummary(BaseModel):
    """A note as a line of a list."""

    id: str
    title: str
    # What to call the note: its title, or else its first line. Empty without both.
    name: str
    course: str | None
    is_pinned: bool
    color: str | None
    is_archived: bool
    # The start of its text without the lines to tick; in a search, the text around the hit.
    preview: str
    ticks_done: int
    ticks_total: int
    # Oldest first.
    photo_ids: list[str]
    created_at: datetime
    updated_at: datetime


class NoteOut(NoteSummary):
    body: str


class NoteListResponse(BaseModel):
    items: list[NoteSummary]
    total: int


class NotePhotoOut(BaseModel):
    id: str


class NoteAiSummary(BaseModel):
    summary: str
    provider: str
    model_name: str


class UpdateNotePayload(BaseModel):
    """What the assistant may change: it adds text and never replaces what the user wrote."""

    note_id: str
    title: str | None = Field(default=None, max_length=255)
    course: str | None = Field(default=None, max_length=100)
    is_pinned: bool | None = None
    add_text: str | None = Field(default=None, max_length=MAX_BODY_LENGTH)
