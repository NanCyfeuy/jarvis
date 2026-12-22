from fastapi import APIRouter, Query

from app.api.deps import CurrentUserDep, DbSessionDep, SettingsDep
from app.schemas.autonomy import (
    ActionApproveRequest,
    ActionProposalListResponse,
    ActionProposalOut,
    ActionRejectRequest,
    ProposalStatus,
)
from app.services.autonomy import (
    approve_action_proposal,
    list_action_proposals,
    reject_action_proposal,
    undo_action_proposal,
)

router = APIRouter(prefix="/actions", tags=["actions"])


@router.get("", response_model=ActionProposalListResponse)
async def get_actions(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    status: ProposalStatus | None = None,
    action_type: str | None = None,
    limit: int = Query(default=100, ge=1, le=500),
) -> ActionProposalListResponse:
    return await list_action_proposals(
        db,
        current_user.id,
        status_filter=status,
        action_type=action_type,
        limit=limit,
    )


@router.post("/{proposal_id}/approve", response_model=ActionProposalOut)
async def post_approve_action(
    proposal_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
    req: ActionApproveRequest | None = None,
) -> ActionProposalOut:
    payload_override = req.payload_override if req else None
    return await approve_action_proposal(
        db,
        current_user.id,
        proposal_id,
        payload_override=payload_override,
        settings=settings,
    )


@router.post("/{proposal_id}/reject", response_model=ActionProposalOut)
async def post_reject_action(
    proposal_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    req: ActionRejectRequest | None = None,
) -> ActionProposalOut:
    reason = req.reason if req else None
    return await reject_action_proposal(
        db,
        current_user.id,
        proposal_id,
        reason=reason,
    )


@router.post("/{proposal_id}/undo", response_model=ActionProposalOut)
async def post_undo_action(
    proposal_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> ActionProposalOut:
    return await undo_action_proposal(
        db,
        current_user.id,
        proposal_id,
    )
