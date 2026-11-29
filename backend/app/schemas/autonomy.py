from datetime import datetime
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field

ProposalStatus = Literal["pending", "approved", "rejected", "executed", "undone", "failed"]
AuditActor = Literal["user", "assistant"]


class ActionApproveRequest(BaseModel):
    payload_override: dict[str, Any] | None = None


class ActionRejectRequest(BaseModel):
    reason: str | None = Field(default=None, max_length=500)


class ActionProposalOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    user_id: str
    conversation_id: str | None
    action_type: str
    risk_level: str
    payload: dict[str, Any]
    status: ProposalStatus
    result: dict[str, Any] | None
    can_undo: bool
    created_at: datetime
    updated_at: datetime


class ActionProposalListResponse(BaseModel):
    items: list[ActionProposalOut]
    total: int


class AuditLogOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    user_id: str
    actor: str
    action_type: str
    target_type: str
    target_id: str | None
    status: str
    details: dict[str, Any]
    created_at: datetime


class AuditLogListResponse(BaseModel):
    items: list[AuditLogOut]
    total: int
    limit: int
    offset: int
