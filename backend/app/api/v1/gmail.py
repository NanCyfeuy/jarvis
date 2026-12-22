from fastapi import APIRouter, Query

from app.api.deps import CurrentUserDep, DbSessionDep, SettingsDep
from app.schemas.gmail import (
    EmailExtractActionsResponse,
    EmailListResponse,
    EmailMessageDetail,
    EmailSummarizeRequest,
    EmailSummaryResponse,
)
from app.services.gmail import (
    extract_email_action_proposals,
    get_gmail_message,
    list_gmail_messages,
    summarize_gmail_messages,
)

router = APIRouter(prefix="/gmail", tags=["gmail"])


@router.get("/messages", response_model=EmailListResponse)
async def get_gmail_messages(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
    q: str = Query(default="", max_length=500),
    max_results: int = Query(default=10, ge=1, le=50),
    unread_only: bool = Query(default=False),
) -> EmailListResponse:
    return await list_gmail_messages(
        db,
        current_user.id,
        settings,
        query=q,
        max_results=max_results,
        unread_only=unread_only,
    )


@router.get("/messages/{message_id}", response_model=EmailMessageDetail)
async def get_gmail_message_detail(
    message_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> EmailMessageDetail:
    return await get_gmail_message(db, current_user.id, settings, message_id)


@router.post("/summarize", response_model=EmailSummaryResponse)
async def post_gmail_summarize(
    req: EmailSummarizeRequest,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> EmailSummaryResponse:
    return await summarize_gmail_messages(
        db,
        current_user.id,
        settings,
        query=req.q,
        max_results=req.max_results,
    )


@router.post(
    "/messages/{message_id}/extract-actions",
    response_model=EmailExtractActionsResponse,
)
async def post_gmail_extract_actions(
    message_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> EmailExtractActionsResponse:
    return await extract_email_action_proposals(
        db,
        current_user.id,
        settings,
        message_id,
    )
