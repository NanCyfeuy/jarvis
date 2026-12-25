from fastapi import APIRouter, Query

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.autonomy import AuditActor, AuditLogListResponse
from app.services.audit import list_audit_logs

router = APIRouter(prefix="/audit-logs", tags=["audit-logs"])


@router.get("", response_model=AuditLogListResponse)
async def get_audit_logs(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    actor: AuditActor | None = None,
    action_type: str | None = None,
    target_type: str | None = None,
    limit: int = Query(default=50, ge=1, le=200),
    offset: int = Query(default=0, ge=0, le=1_000_000_000),
) -> AuditLogListResponse:
    return await list_audit_logs(
        db,
        current_user.id,
        actor=actor,
        action_type=action_type,
        target_type=target_type,
        limit=limit,
        offset=offset,
    )
