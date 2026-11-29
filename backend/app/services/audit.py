from typing import Any

from fastapi.encoders import jsonable_encoder
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.autonomy import AuditLog
from app.schemas.autonomy import AuditLogListResponse, AuditLogOut


def to_audit_log_out(row: AuditLog) -> AuditLogOut:
    raw_details = row.details_json
    details = raw_details if isinstance(raw_details, dict) else {}
    return AuditLogOut(
        id=row.id,
        user_id=row.user_id,
        actor=row.actor,
        action_type=row.action_type,
        target_type=row.target_type,
        target_id=row.target_id,
        status=row.status,
        details=details,
        created_at=row.created_at,
    )


async def record_audit_log(
    db: AsyncSession,
    user_id: str,
    *,
    actor: str,
    action_type: str,
    target_type: str,
    target_id: str | None = None,
    status: str = "success",
    details: dict[str, Any] | None = None,
    commit: bool = False,
) -> AuditLog:
    clean_details: dict[str, Any] | None = None
    if details is not None:
        clean_details = jsonable_encoder(details)

    log_entry = AuditLog(
        user_id=user_id,
        actor=actor,
        action_type=action_type,
        target_type=target_type,
        target_id=target_id,
        status=status,
        details_json=clean_details,
    )
    db.add(log_entry)
    if commit:
        await db.commit()
        await db.refresh(log_entry)
    return log_entry


async def list_audit_logs(
    db: AsyncSession,
    user_id: str,
    *,
    actor: str | None = None,
    action_type: str | None = None,
    target_type: str | None = None,
    limit: int = 50,
    offset: int = 0,
) -> AuditLogListResponse:
    query = select(AuditLog).where(AuditLog.user_id == user_id)
    count_query = select(func.count()).select_from(AuditLog).where(AuditLog.user_id == user_id)

    if actor is not None:
        query = query.where(AuditLog.actor == actor)
        count_query = count_query.where(AuditLog.actor == actor)
    if action_type is not None:
        query = query.where(AuditLog.action_type == action_type)
        count_query = count_query.where(AuditLog.action_type == action_type)
    if target_type is not None:
        query = query.where(AuditLog.target_type == target_type)
        count_query = count_query.where(AuditLog.target_type == target_type)

    total_result = await db.execute(count_query)
    total = total_result.scalar() or 0

    query = (
        query.order_by(AuditLog.created_at.desc(), AuditLog.id.desc()).offset(offset).limit(limit)
    )
    rows = (await db.execute(query)).scalars().all()
    items = [to_audit_log_out(r) for r in rows]
    return AuditLogListResponse(items=items, total=total, limit=limit, offset=offset)
