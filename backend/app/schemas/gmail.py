from typing import Literal

from pydantic import BaseModel, Field, field_validator

from app.schemas.autonomy import ActionProposalOut


def _reject_crlf(value: str | None) -> str | None:
    if value is None:
        return None
    if "\r" in value or "\n" in value:
        raise ValueError("Email header fields must not contain CR or LF characters")
    return value


class EmailMessageSummary(BaseModel):
    id: str
    thread_id: str | None = None
    sender: str = ""
    to: str | None = None
    subject: str = "(No subject)"
    date: str | None = None
    snippet: str = ""
    is_unread: bool = False
    labels: list[str] = Field(default_factory=list)


class EmailMessageDetail(EmailMessageSummary):
    body_text: str = ""


class EmailListResponse(BaseModel):
    connected: bool
    items: list[EmailMessageSummary] = Field(default_factory=list)
    total: int = 0


class EmailSummarizeRequest(BaseModel):
    q: str = Field(default="", max_length=500)
    max_results: int = Field(default=5, ge=1, le=20)


class EmailSummaryResponse(BaseModel):
    connected: bool
    query: str = ""
    message_count: int = 0
    summary_text: str
    generated_by: Literal["llm", "deterministic"] = "deterministic"
    items: list[EmailMessageSummary] = Field(default_factory=list)


class EmailExtractActionsResponse(BaseModel):
    message_id: str
    proposals: list[ActionProposalOut] = Field(default_factory=list)


class EmailDraftPayload(BaseModel):
    to: str = Field(min_length=1, max_length=1000)
    subject: str = Field(min_length=1, max_length=500)
    body: str = Field(default="", max_length=50000)
    cc: str | None = Field(default=None, max_length=1000)
    bcc: str | None = Field(default=None, max_length=1000)
    thread_id: str | None = Field(default=None, max_length=255)

    @field_validator("to", "subject", "cc", "bcc")
    @classmethod
    def _validate_no_crlf(cls, v: str | None) -> str | None:
        return _reject_crlf(v)

    @field_validator("to", "subject")
    @classmethod
    def _validate_non_blank(cls, v: str) -> str:
        cleaned = v.strip()
        if not cleaned:
            raise ValueError("Field must not be empty or whitespace")
        return cleaned


class EmailSendPayload(EmailDraftPayload):
    pass
