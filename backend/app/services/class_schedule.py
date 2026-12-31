from datetime import date

from fastapi import HTTPException, status
from sqlalchemy import and_, delete, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.class_schedule import Semester, WeeklyClass
from app.schemas.class_schedule import (
    ClassCreate,
    ClassListResponse,
    ClassOut,
    ClassUpdate,
    SemesterFields,
    SemesterOut,
)
from app.services.audit import record_audit_log
from app.services.common import store
from app.services.reminder import get_user_zone

_CAN_BE_EMPTIED = {"place", "note", "remind_minutes", "until", "semester_id"}


def _error(code: str, message: str, status_code: int) -> HTTPException:
    return HTTPException(
        status_code=status_code, detail={"code": code, "message": message, "details": {}}
    )


def check_order(start_time: str, end_time: str) -> None:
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


async def _find_semester(db: AsyncSession, user_id: str, semester_id: str) -> Semester:
    query = select(Semester).where(Semester.id == semester_id, Semester.user_id == user_id)
    found = (await db.execute(query)).scalar_one_or_none()
    if found is None:
        raise _error("SEMESTER_NOT_FOUND", "Semester not found", status.HTTP_404_NOT_FOUND)
    return found


def _class_out(item: WeeklyClass, semester: Semester | None) -> ClassOut:
    follows = semester is not None and item.follows_semester
    return ClassOut(
        id=item.id,
        course=item.course,
        weekday=item.weekday,
        start_time=item.start_time,
        end_time=item.end_time,
        place=item.place,
        note=item.note,
        remind_minutes=semester.remind_minutes if semester and follows else item.remind_minutes,
        since=semester.start_day if semester else None,
        until=semester.end_day if semester else item.until,
        semester_id=item.semester_id,
        follows_semester=follows,
    )


async def _response(
    db: AsyncSession, user_id: str, classes: list[WeeklyClass]
) -> ClassListResponse:
    query = (
        select(Semester)
        .where(Semester.user_id == user_id)
        .order_by(Semester.start_day.desc(), Semester.created_at.desc(), Semester.id)
    )
    semesters = list((await db.execute(query)).scalars().all())
    by_id = {semester.id: semester for semester in semesters}
    return ClassListResponse(
        timezone=str(await get_user_zone(db, user_id)),
        semesters=[SemesterOut.model_validate(semester) for semester in semesters],
        items=[_class_out(item, by_id.get(item.semester_id or "")) for item in classes],
    )


async def list_classes(
    db: AsyncSession, user_id: str, *, day: date | None = None
) -> ClassListResponse:
    """The classes in the order of the week, or only those that take place on a day."""
    query = select(WeeklyClass).where(WeeklyClass.user_id == user_id)
    if day is not None:
        query = query.outerjoin(Semester, WeeklyClass.semester_id == Semester.id).where(
            WeeklyClass.weekday == day.isoweekday(),
            or_(
                and_(Semester.start_day <= day, Semester.end_day >= day),
                and_(
                    WeeklyClass.semester_id.is_(None),
                    or_(WeeklyClass.until.is_(None), WeeklyClass.until >= day),
                ),
            ),
        )
    query = query.order_by(
        WeeklyClass.weekday, WeeklyClass.start_time, WeeklyClass.created_at, WeeklyClass.id
    )
    return await _response(db, user_id, list((await db.execute(query)).scalars().all()))


async def create_classes(
    db: AsyncSession, user_id: str, req: ClassCreate, *, is_tool: bool = False
) -> ClassListResponse:
    check_order(req.start_time, req.end_time)
    if req.semester_id is not None:
        await _find_semester(db, user_id, req.semester_id)
    fields = req.model_dump(exclude={"weekdays"})
    classes = [WeeklyClass(user_id=user_id, weekday=day, **fields) for day in req.weekdays]
    db.add_all(classes)
    await db.flush()
    for item in classes:
        if not is_tool:
            await _audit(db, user_id, "create_class", item)
    await store(db, is_tool=is_tool)
    return await _response(db, user_id, classes)


async def update_class(
    db: AsyncSession, user_id: str, class_id: str, req: ClassUpdate, *, is_tool: bool = False
) -> ClassOut:
    found = await _find_class(db, user_id, class_id)
    check_order(req.start_time or found.start_time, req.end_time or found.end_time)
    if req.semester_id is not None:
        await _find_semester(db, user_id, req.semester_id)
    for field in req.model_fields_set:
        value = getattr(req, field)
        if value is not None or field in _CAN_BE_EMPTIED:
            setattr(found, field, value)
    if not is_tool:
        await _audit(db, user_id, "update_class", found)
    await store(db, is_tool=is_tool)
    semester = await _find_semester(db, user_id, found.semester_id) if found.semester_id else None
    return _class_out(found, semester)


async def delete_class(
    db: AsyncSession, user_id: str, class_id: str, *, is_tool: bool = False
) -> None:
    found = await _find_class(db, user_id, class_id)
    if not is_tool:
        await _audit(db, user_id, "delete_class", found)
    await db.delete(found)
    await store(db, is_tool=is_tool)


async def create_semester(db: AsyncSession, user_id: str, req: SemesterFields) -> SemesterOut:
    semester = Semester(user_id=user_id, **req.model_dump())
    db.add(semester)
    await db.flush()
    await _audit_semester(db, user_id, "create_semester", semester)
    await db.commit()
    return SemesterOut.model_validate(semester)


async def update_semester(
    db: AsyncSession, user_id: str, semester_id: str, req: SemesterFields
) -> SemesterOut:
    semester = await _find_semester(db, user_id, semester_id)
    for field, value in req.model_dump().items():
        setattr(semester, field, value)
    await _audit_semester(db, user_id, "update_semester", semester)
    await db.commit()
    return SemesterOut.model_validate(semester)


async def delete_semester(db: AsyncSession, user_id: str, semester_id: str) -> None:
    """Deletes a semester and its classes."""
    semester = await _find_semester(db, user_id, semester_id)
    of_semester = WeeklyClass.semester_id == semester.id
    count = await db.scalar(select(func.count()).select_from(WeeklyClass).where(of_semester))
    await _audit_semester(db, user_id, "delete_semester", semester, classes=count or 0)
    await db.execute(delete(WeeklyClass).where(of_semester))
    await db.delete(semester)
    await db.commit()


async def _audit_semester(
    db: AsyncSession, user_id: str, action_type: str, semester: Semester, **details: int
) -> None:
    await record_audit_log(
        db,
        user_id,
        actor="user",
        action_type=action_type,
        target_type="semester",
        target_id=semester.id,
        status="success",
        details={"name": semester.name, **details},
        commit=False,
    )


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
