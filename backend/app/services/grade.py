from datetime import datetime
from decimal import ROUND_CEILING, ROUND_HALF_UP, Decimal
from typing import Any

from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.class_schedule import Semester
from app.models.grade import CourseGrade, EarlierSemester, GradeSettings
from app.schemas.grade import (
    DEFAULT_LIMITS,
    POINTS,
    Component,
    EarlierSemesterFields,
    EarlierSemesterOut,
    GradeCreate,
    GradeOut,
    GradesOut,
    GradeTarget,
    GradeUpdate,
    LimitsIn,
    NeededScore,
    SetGradePayload,
    TargetIn,
    Term,
)
from app.services.audit import record_audit_log
from app.services.reminder import get_user_zone

_CAN_BE_EMPTIED = {"semester_id", "letter", "target_letter"}
_BEST = POINTS["A"]
_CENT = Decimal("0.01")
_TENTH = Decimal("0.1")


def _error(code: str, message: str, status_code: int) -> HTTPException:
    return HTTPException(
        status_code=status_code, detail={"code": code, "message": message, "details": {}}
    )


def _average(points: Decimal, credits: int) -> float | None:
    if credits == 0:
        return None
    return float((points / credits).quantize(_CENT, ROUND_HALF_UP))


def _exact(value: float) -> Decimal:
    return Decimal(str(value))


def _letter_for(score: Decimal, limits: dict[str, float]) -> str:
    return next((letter for letter, limit in limits.items() if score >= _exact(limit)), "E")


def simulate(components: list[Component], limits: dict[str, float]) -> dict[str, Any]:
    """What the known components say about the whole score."""
    known = [item for item in components if item.score is not None]
    known_weight = sum((_exact(item.weight) for item in known), Decimal(0))
    reached = sum((_exact(item.weight) * _exact(item.score or 0) for item in known), Decimal(0))
    open_weight = sum(
        (_exact(item.weight) for item in components if item.score is None), Decimal(0)
    )
    result: dict[str, Any] = {
        "known_average": float((reached / known_weight).quantize(_TENTH, ROUND_HALF_UP))
        if known
        else None,
        "needed": [],
        "final_score": None,
        "final_letter": None,
    }
    if not components:
        return result
    if open_weight == 0:
        score = reached / 100
        result["final_score"] = float(score.quantize(_CENT, ROUND_HALF_UP))
        result["final_letter"] = _letter_for(score, limits)
        return result
    for letter, limit in limits.items():
        needed = (_exact(limit) * 100 - reached) / open_weight
        result["needed"].append(
            NeededScore(
                letter=letter,  # type: ignore[arg-type]
                state="safe" if needed <= 0 else "unreachable" if needed > 100 else "possible",
                score=float(needed.quantize(_TENTH, ROUND_CEILING)),
            )
        )
    return result


def _grade_out(grade: CourseGrade, limits: dict[str, float]) -> GradeOut:
    components = [Component.model_validate(item) for item in grade.components]
    return GradeOut.model_validate(
        {
            "id": grade.id,
            "semester_id": grade.semester_id,
            "course": grade.course,
            "credits": grade.credits,
            "letter": grade.letter,
            "points": float(POINTS[grade.letter]) if grade.letter else None,
            "target_letter": grade.target_letter,
            "components": components,
            **simulate(components, limits),
        }
    )


def _target_out(
    settings: GradeSettings | None, points: Decimal, credits: int, open_credits: int
) -> GradeTarget | None:
    if settings is None or settings.target_average is None:
        return None
    target = settings.target_average
    follows = settings.target_credits is None
    coming = open_credits if settings.target_credits is None else settings.target_credits
    needed: Decimal | None = None
    if coming == 0:
        is_reached = credits > 0 and points >= target * credits
        state = "reached" if is_reached else "no_credits"
    else:
        needed = (target * (credits + coming) - points) / coming
        state = "safe" if needed <= 0 else "unreachable" if needed > _BEST else "possible"
    return GradeTarget(
        average=float(target),
        credits=coming,
        follows_open_courses=follows,
        state=state,  # type: ignore[arg-type]
        needed=None if needed is None else float(needed.quantize(_CENT, ROUND_CEILING)),
    )


async def _of_user[T: (CourseGrade, EarlierSemester, Semester)](
    db: AsyncSession, model: type[T], user_id: str
) -> list[T]:
    query = select(model).where(model.user_id == user_id).order_by(model.created_at, model.id)
    return list((await db.execute(query)).scalars())


def _limits(settings: GradeSettings | None) -> dict[str, float]:
    # The keys of a stored JSON object can come back in another order.
    stored = settings.limits if settings and settings.limits else DEFAULT_LIMITS
    return {letter: stored[letter] for letter in DEFAULT_LIMITS}


async def get_grades(db: AsyncSession, user_id: str) -> GradesOut:
    settings = await db.get(GradeSettings, user_id)
    limits = _limits(settings)
    grades = await _of_user(db, CourseGrade, user_id)
    semesters = sorted(
        await _of_user(db, Semester, user_id), key=lambda item: item.start_day, reverse=True
    )
    earlier = sorted(
        await _of_user(db, EarlierSemester, user_id), key=lambda item: item.number, reverse=True
    )

    terms: list[Term] = []
    points, credits = Decimal(0), 0
    for semester in [*semesters, None]:
        own = [item for item in grades if item.semester_id == (semester.id if semester else None)]
        if not own:
            continue
        own_points = sum((POINTS[i.letter] * i.credits for i in own if i.letter), Decimal(0))
        own_credits = sum(item.credits for item in own if item.letter)
        points += own_points
        credits += own_credits
        terms.append(
            Term(
                semester_id=semester.id if semester else None,
                earlier_id=None,
                name=semester.name if semester else None,
                number=None,
                start_day=semester.start_day if semester else None,
                average=_average(own_points, own_credits),
                credits=own_credits,
                grades=[_grade_out(item, limits) for item in own],
            )
        )
    for item in earlier:
        points += item.average * item.credits
        credits += item.credits
        terms.append(
            Term(
                semester_id=None,
                earlier_id=item.id,
                name=None,
                number=item.number,
                start_day=None,
                average=float(item.average),
                credits=item.credits,
                grades=[],
            )
        )
    open_credits = sum(item.credits for item in grades if item.letter is None)
    return GradesOut(
        average=_average(points, credits),
        credits=credits,
        open_credits=open_credits,
        terms=terms,
        limits=limits,
        target=_target_out(settings, points, credits, open_credits),
    )


async def _find_grade(db: AsyncSession, user_id: str, grade_id: str) -> CourseGrade:
    query = select(CourseGrade).where(CourseGrade.id == grade_id, CourseGrade.user_id == user_id)
    grade = (await db.execute(query)).scalar_one_or_none()
    if grade is None:
        raise _error("GRADE_NOT_FOUND", "Grade not found", status.HTTP_404_NOT_FOUND)
    return grade


async def _check_semester(db: AsyncSession, user_id: str, semester_id: str) -> None:
    query = select(Semester.id).where(Semester.id == semester_id, Semester.user_id == user_id)
    if (await db.execute(query)).scalar_one_or_none() is None:
        raise _error("SEMESTER_NOT_FOUND", "Semester not found", status.HTTP_404_NOT_FOUND)


async def _same_course(
    db: AsyncSession, user_id: str, semester_id: str | None, course: str
) -> CourseGrade | None:
    name = course.strip().lower()
    return next(
        (
            item
            for item in await _of_user(db, CourseGrade, user_id)
            if item.semester_id == semester_id and item.course.lower() == name
        ),
        None,
    )


async def _check_course_is_new(
    db: AsyncSession,
    user_id: str,
    semester_id: str | None,
    course: str,
    *,
    except_id: str | None = None,
) -> None:
    same = await _same_course(db, user_id, semester_id, course)
    if same is not None and same.id != except_id:
        raise _error(
            "GRADE_EXISTS",
            "This course is already in this semester",
            status.HTTP_409_CONFLICT,
        )


async def create_grade(db: AsyncSession, user_id: str, req: GradeCreate) -> GradeOut:
    if req.semester_id is not None:
        await _check_semester(db, user_id, req.semester_id)
    await _check_course_is_new(db, user_id, req.semester_id, req.course)
    grade = CourseGrade(user_id=user_id, **req.model_dump())
    db.add(grade)
    await db.flush()
    await _audit(db, user_id, "create_grade", grade)
    await db.commit()
    return _grade_out(grade, _limits(await db.get(GradeSettings, user_id)))


async def update_grade(db: AsyncSession, user_id: str, grade_id: str, req: GradeUpdate) -> GradeOut:
    grade = await _find_grade(db, user_id, grade_id)
    if req.semester_id is not None:
        await _check_semester(db, user_id, req.semester_id)
    changes = {
        field: value
        for field, value in req.model_dump(exclude_unset=True).items()
        if value is not None or field in _CAN_BE_EMPTIED
    }
    if {"course", "semester_id"} & set(changes):
        await _check_course_is_new(
            db,
            user_id,
            changes.get("semester_id", grade.semester_id),
            changes.get("course", grade.course),
            except_id=grade.id,
        )
    for field, value in changes.items():
        setattr(grade, field, value)
    await _audit(db, user_id, "update_grade", grade)
    await db.commit()
    return _grade_out(grade, _limits(await db.get(GradeSettings, user_id)))


async def delete_grade(db: AsyncSession, user_id: str, grade_id: str) -> None:
    grade = await _find_grade(db, user_id, grade_id)
    await _audit(db, user_id, "delete_grade", grade)
    await db.delete(grade)
    await db.commit()


async def set_grade(
    db: AsyncSession, user_id: str, payload: SetGradePayload
) -> tuple[CourseGrade, dict[str, Any] | None]:
    """Stores the letter of a course. Returns it with what it was before, or None if it is new.

    The caller commits.
    """
    semester = await _semester_for(db, user_id, payload.semester)
    semester_id = semester.id if semester else None
    grade = await _same_course(db, user_id, semester_id, payload.course)
    if grade is None and not payload.semester:
        # A graded one of another semester stays: the course may be taken again.
        name = payload.course.lower()
        grade = next(
            (
                item
                for item in reversed(await _of_user(db, CourseGrade, user_id))
                if item.letter is None and item.course.lower() == name
            ),
            None,
        )
    if grade is None:
        if payload.credits is None:
            raise _error(
                "GRADE_NEEDS_CREDITS",
                f"{payload.course} is not entered in this semester yet, so its credits are needed",
                status.HTTP_400_BAD_REQUEST,
            )
        grade = CourseGrade(
            user_id=user_id,
            semester_id=semester_id,
            course=payload.course,
            credits=payload.credits,
            letter=payload.letter,
            components=[],
        )
        db.add(grade)
        await db.flush()
        return grade, None
    before = {"letter": grade.letter, "credits": grade.credits}
    grade.letter = payload.letter
    if payload.credits is not None:
        grade.credits = payload.credits
    await db.flush()
    return grade, before


async def _semester_for(db: AsyncSession, user_id: str, name: str | None) -> Semester | None:
    """The semester with a name, or else the one that runs or ended last."""
    semesters = sorted(
        await _of_user(db, Semester, user_id), key=lambda item: item.start_day, reverse=True
    )
    if name and name.strip():
        wanted = name.strip().lower()
        found = next((item for item in semesters if item.name.lower() == wanted), None)
        if found is None:
            names = ", ".join(item.name for item in semesters) or "none"
            raise _error(
                "SEMESTER_NOT_FOUND",
                f"No semester has this name. Semesters: {names}",
                status.HTTP_404_NOT_FOUND,
            )
        return found
    today = datetime.now(await get_user_zone(db, user_id)).date()
    return next((item for item in semesters if item.start_day <= today), None)


async def restore_grade(
    db: AsyncSession, user_id: str, grade_id: str, before: dict[str, Any] | None
) -> None:
    """Takes back set_grade. The caller commits."""
    grade = await _find_grade(db, user_id, grade_id)
    if before is None:
        await db.delete(grade)
    else:
        grade.letter = before["letter"]
        grade.credits = before["credits"]
    await db.flush()


def _earlier_out(item: EarlierSemester) -> EarlierSemesterOut:
    return EarlierSemesterOut(
        id=item.id, number=item.number, average=float(item.average), credits=item.credits
    )


async def save_earlier_semester(
    db: AsyncSession,
    user_id: str,
    req: EarlierSemesterFields,
    earlier_id: str | None = None,
) -> EarlierSemesterOut:
    earlier = await _of_user(db, EarlierSemester, user_id)
    item = next((item for item in earlier if item.id == earlier_id), None)
    if earlier_id is not None and item is None:
        raise _error("SEMESTER_NOT_FOUND", "Semester not found", status.HTTP_404_NOT_FOUND)
    if any(other.number == req.number and other is not item for other in earlier):
        raise _error(
            "EARLIER_SEMESTER_EXISTS",
            "This semester is already entered",
            status.HTTP_409_CONFLICT,
        )
    is_new = item is None
    if item is None:
        item = EarlierSemester(user_id=user_id, **req.model_dump())
        db.add(item)
    else:
        for field, value in req.model_dump().items():
            setattr(item, field, value)
    await db.flush()
    await _audit_earlier(
        db, user_id, "create_earlier_semester" if is_new else "update_earlier_semester", item
    )
    await db.commit()
    return _earlier_out(item)


async def delete_earlier_semester(db: AsyncSession, user_id: str, earlier_id: str) -> None:
    earlier = await _of_user(db, EarlierSemester, user_id)
    item = next((item for item in earlier if item.id == earlier_id), None)
    if item is None:
        raise _error("SEMESTER_NOT_FOUND", "Semester not found", status.HTTP_404_NOT_FOUND)
    await _audit_earlier(db, user_id, "delete_earlier_semester", item)
    await db.delete(item)
    await db.commit()


async def _settings(db: AsyncSession, user_id: str) -> GradeSettings:
    settings = await db.get(GradeSettings, user_id)
    if settings is None:
        settings = GradeSettings(user_id=user_id)
        db.add(settings)
    return settings


async def set_limits(db: AsyncSession, user_id: str, req: LimitsIn) -> None:
    (await _settings(db, user_id)).limits = req.limits
    await db.commit()


async def set_target(db: AsyncSession, user_id: str, req: TargetIn | None) -> None:
    settings = await _settings(db, user_id)
    settings.target_average = req.average if req else None
    settings.target_credits = req.credits if req else None
    await db.commit()


async def _audit(db: AsyncSession, user_id: str, action_type: str, grade: CourseGrade) -> None:
    await record_audit_log(
        db,
        user_id,
        actor="user",
        action_type=action_type,
        target_type="grade",
        target_id=grade.id,
        status="success",
        details={"course": grade.course},
        commit=False,
    )


async def _audit_earlier(
    db: AsyncSession, user_id: str, action_type: str, item: EarlierSemester
) -> None:
    await record_audit_log(
        db,
        user_id,
        actor="user",
        action_type=action_type,
        target_type="semester",
        target_id=item.id,
        status="success",
        details={"number": item.number},
        commit=False,
    )
