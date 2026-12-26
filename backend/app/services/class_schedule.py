from datetime import date

from fastapi import HTTPException, status
from sqlalchemy import or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.class_schedule import WeeklyClass
from app.schemas.class_schedule import ClassCreate, ClassListResponse, ClassOut, ClassUpdate
from app.services.audit import record_audit_log
from app.services.reminder import get_user_zone

_CAN_BE_EMPTIED = {"place", "note", "remind_minutes", "until"}


def _error(code: str, message: str, status_code: int) -> HTTPException:
    return HTTPException(
        status_code=status_code, detail={"code": code, "message": message, "details": {}}
    )


def _check_order(start_time: str, end_time: str) -> None:
    if end_time <= start_time:
        raise _error(
            "CLASS_END_BEFORE_START",
            "The class must end after it starts",
            status.HTTP_422_UNPROCESSABLE_CONTENT,
        )


async def _find_class(db: AsyncSession, user_id: str, class_id: str) -> WeeklyClass:
    query = select(WeeklyClass).where(WeeklyClass.id == class_id, WeeklyClass.user_id == user_id)
    found = (await db.execute(query)).scalar_one_or_none()
    if found is None:
        raise _error("CLASS_NOT_FOUND", "Class not found", status.HTTP_404_NOT_FOUND)
    return found


async def _response(
    db: AsyncSession, user_id: str, classes: list[WeeklyClass]
) -> ClassListResponse:
    return ClassListResponse(
        timezone=str(await get_user_zone(db, user_id)),
        items=[ClassOut.model_validate(item) for item in classes],
    )


async def list_classes(
    db: AsyncSession, user_id: str, *, day: date | None = None
) -> ClassListResponse:
    """The classes in the order of the week, or only those that take place on a day."""
    query = select(WeeklyClass).where(WeeklyClass.user_id == user_id)
    if day is not None:
        query = query.where(
            WeeklyClass.weekday == day.isoweekday(),
            or_(WeeklyClass.until.is_(None), WeeklyClass.until >= day),
        )
    query = query.order_by(
        WeeklyClass.weekday, WeeklyClass.start_time, WeeklyClass.created_at, WeeklyClass.id
    )
    return await _response(db, user_id, list((await db.execute(query)).scalars().all()))


async def create_classes(db: AsyncSession, user_id: str, req: ClassCreate) -> ClassListResponse:
    _check_order(req.start_time, req.end_time)
    fields = req.model_dump(exclude={"weekdays"})
    classes = [WeeklyClass(user_id=user_id, weekday=day, **fields) for day in req.weekdays]
    db.add_all(classes)
    await db.flush()
    for item in classes:
        await _audit(db, user_id, "create_class", item)
    await db.commit()
    return await _response(db, user_id, classes)


async def update_class(db: AsyncSession, user_id: str, class_id: str, req: ClassUpdate) -> ClassOut:
    found = await _find_class(db, user_id, class_id)
    _check_order(req.start_time or found.start_time, req.end_time or found.end_time)
    for field in req.model_fields_set:
        value = getattr(req, field)
        if value is not None or field in _CAN_BE_EMPTIED:
            setattr(found, field, value)
    await _audit(db, user_id, "update_class", found)
    await db.commit()
    return ClassOut.model_validate(found)


async def delete_class(db: AsyncSession, user_id: str, class_id: str) -> None:
    found = await _find_class(db, user_id, class_id)
    await _audit(db, user_id, "delete_class", found)
    await db.delete(found)
    await db.commit()


async def _audit(db: AsyncSession, user_id: str, action_type: str, item: WeeklyClass) -> None:
    await record_audit_log(
        db,
        user_id,
        actor="user",
        action_type=action_type,
        target_type="class",
        target_id=item.id,
        status="success",
        details={"course": item.course, "weekday": item.weekday},
        commit=False,
    )
