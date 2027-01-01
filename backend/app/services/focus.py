from datetime import UTC, date, datetime, time, timedelta, tzinfo
from typing import Any

from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.base import utcnow
from app.models.class_schedule import Semester
from app.models.focus import FocusSession, FocusSettings
from app.models.productivity import Task
from app.schemas.focus import (
    CourseTime,
    DoneSession,
    FocusBucket,
    FocusKind,
    FocusLengths,
    FocusOut,
    FocusPeriod,
    FocusSessionOut,
    FocusStart,
    FocusStats,
    FocusStep,
    FocusWork,
)
from app.services.audit import record_audit_log
from app.services.common import store
from app.services.reminder import get_user_zone

ROUNDS = 4
# After a longer time without a session or a break, a new row starts.
_ROW_ENDS_AFTER = timedelta(hours=1)
_FARTHEST = timedelta(days=366)
_RECENT = 10


def _error(code: str, message: str, status_code: int) -> HTTPException:
    return HTTPException(
        status_code=status_code, detail={"code": code, "message": message, "details": {}}
    )


def _state(session: FocusSession, now: datetime) -> str:
    if session.paused_at is not None:
        return "paused"
    return "running" if session.ends_at > now else "over"


async def _lengths(db: AsyncSession, user_id: str) -> FocusLengths:
    stored = await db.get(FocusSettings, user_id)
    if stored is None:
        return FocusLengths()
    return FocusLengths(
        focus_minutes=stored.focus_minutes,
        break_minutes=stored.break_minutes,
        long_break_minutes=stored.long_break_minutes,
    )


async def last_session(db: AsyncSession, user_id: str) -> FocusSession | None:
    query = (
        select(FocusSession)
        .where(FocusSession.user_id == user_id)
        .order_by(FocusSession.started_at.desc(), FocusSession.created_at.desc())
        .limit(1)
    )
    return (await db.execute(query)).scalar_one_or_none()


def _next_step(last: FocusSession | None, lengths: FocusLengths) -> FocusStep:
    if last is None:
        return FocusStep(kind="focus", round=1, minutes=lengths.focus_minutes)
    if last.kind == "break":
        following = last.round % ROUNDS + 1
        return FocusStep(kind="focus", round=following, minutes=lengths.focus_minutes)
    if last.minutes < last.planned_minutes:
        return FocusStep(kind="focus", round=last.round, minutes=lengths.focus_minutes)
    is_long = last.round >= ROUNDS
    return FocusStep(
        kind="break",
        round=last.round,
        minutes=lengths.long_break_minutes if is_long else lengths.break_minutes,
    )


async def _present(db: AsyncSession, user_id: str, now: datetime) -> FocusSession | None:
    """The last session, unless its row has ended."""
    last = await last_session(db, user_id)
    if last is None or (_state(last, now) == "over" and now - last.ends_at > _ROW_ENDS_AFTER):
        return None
    return last


async def get_focus(db: AsyncSession, user_id: str, *, now: datetime | None = None) -> FocusOut:
    now = now or utcnow()
    lengths = await _lengths(db, user_id)
    session = await _present(db, user_id, now)
    return FocusOut(
        now=now,
        lengths=lengths,
        rounds=ROUNDS,
        session=None
        if session is None
        else FocusSessionOut.model_validate(
            {
                **{name: getattr(session, name) for name in _SESSION_FIELDS},
                "state": _state(session, now),
            }
        ),
        next=_next_step(session, lengths),
    )


_SESSION_FIELDS = [name for name in FocusSessionOut.model_fields if name != "state"]


async def _find_task(db: AsyncSession, user_id: str, task_id: str) -> Task:
    query = select(Task).where(Task.id == task_id, Task.user_id == user_id)
    task = (await db.execute(query)).scalar_one_or_none()
    if task is None:
        raise _error("TASK_NOT_FOUND", "Task not found", status.HTTP_404_NOT_FOUND)
    return task


async def open_session(db: AsyncSession, user_id: str, now: datetime) -> FocusSession:
    last = await last_session(db, user_id)
    if last is None or _state(last, now) == "over":
        raise _error("FOCUS_NOT_RUNNING", "No session is running", status.HTTP_409_CONFLICT)
    return last


async def _end(db: AsyncSession, session: FocusSession, now: datetime) -> None:
    """Ends an open session. Less than a minute of focus leaves nothing behind."""
    stopped_at = session.paused_at or now
    left = max(session.ends_at - stopped_at, timedelta())
    done = timedelta(minutes=session.planned_minutes) - left
    session.minutes = max(0, int(done.total_seconds() // 60))
    session.paused_at = None
    session.ends_at = stopped_at
    if session.kind == "focus" and session.minutes == 0:
        await db.delete(session)
    await db.flush()


def _add(
    db: AsyncSession,
    user_id: str,
    step: FocusStep,
    now: datetime,
    *,
    task_id: str | None = None,
    title: str | None = None,
    course: str | None = None,
) -> FocusSession:
    session = FocusSession(
        user_id=user_id,
        kind=step.kind,
        task_id=task_id,
        title=title,
        course=course,
        round=step.round,
        planned_minutes=step.minutes,
        minutes=step.minutes,
        started_at=now,
        ends_at=now + timedelta(minutes=step.minutes),
    )
    db.add(session)
    return session


async def describe_focus_start(
    db: AsyncSession, user_id: str, payload: dict[str, Any]
) -> dict[str, Any]:
    """The payload of a start, with the length and the title that the session will have."""
    req = FocusStart.model_validate(payload)
    described = dict(payload)
    if req.kind != "focus":
        return described
    described["minutes"] = req.minutes or (await _lengths(db, user_id)).focus_minutes
    if req.task_id:
        described["task_title"] = (await _find_task(db, user_id, req.task_id)).title
    return described


async def start_focus(
    db: AsyncSession,
    user_id: str,
    req: FocusStart,
    *,
    now: datetime | None = None,
    commit: bool = True,
) -> FocusSession:
    """Starts to focus, which ends a break, or starts the break that is due."""
    now = now or utcnow()
    task = await _find_task(db, user_id, req.task_id) if req.task_id else None
    present = await _present(db, user_id, now)
    if present is not None and _state(present, now) != "over":
        if present.kind == "focus" or req.kind == "break":
            raise _error(
                "FOCUS_RUNNING", "Another session is still running", status.HTTP_409_CONFLICT
            )
        await _end(db, present, now)
    lengths = await _lengths(db, user_id)
    step = _next_step(present, lengths)
    if req.kind == "break" and step.kind != "break":
        raise _error("FOCUS_NO_BREAK_DUE", "No break is due", status.HTTP_409_CONFLICT)
    if req.kind == "focus" and step.kind == "break":
        # The break is left out.
        following = step.round % ROUNDS + 1
        step = FocusStep(kind="focus", round=following, minutes=lengths.focus_minutes)
    is_focus = req.kind == "focus"
    if is_focus and req.minutes:
        step.minutes = req.minutes
    session = _add(
        db,
        user_id,
        step,
        now,
        task_id=task.id if task and is_focus else None,
        title=(task.title if task else req.title) if is_focus else None,
        course=(req.course or (task.project_tag if task else None)) if is_focus else None,
    )
    await db.flush()
    if commit:
        await db.commit()
    return session


async def pause_focus(
    db: AsyncSession, user_id: str, *, now: datetime | None = None, is_tool: bool = False
) -> None:
    now = now or utcnow()
    session = await open_session(db, user_id, now)
    if session.paused_at is None:
        session.paused_at = now
        await store(db, is_tool=is_tool)


async def resume_focus(
    db: AsyncSession, user_id: str, *, now: datetime | None = None, is_tool: bool = False
) -> None:
    now = now or utcnow()
    session = await open_session(db, user_id, now)
    if session.paused_at is not None:
        session.ends_at += now - session.paused_at
        session.paused_at = None
        await store(db, is_tool=is_tool)


async def stop_focus(
    db: AsyncSession, user_id: str, *, now: datetime | None = None, is_tool: bool = False
) -> None:
    now = now or utcnow()
    await _end(db, await open_session(db, user_id, now), now)
    await store(db, is_tool=is_tool)


async def restart_focus(db: AsyncSession, user_id: str, *, now: datetime | None = None) -> None:
    """Starts the same session from the beginning. The minutes done so far count."""
    now = now or utcnow()
    session = await open_session(db, user_id, now)
    lengths = await _lengths(db, user_id)
    minutes = (
        lengths.focus_minutes
        if session.kind == "focus"
        else lengths.long_break_minutes
        if session.round >= ROUNDS
        else lengths.break_minutes
    )
    kind: FocusKind = "focus" if session.kind == "focus" else "break"
    step = FocusStep(kind=kind, round=session.round, minutes=minutes)
    work = {"task_id": session.task_id, "title": session.title, "course": session.course}
    await _end(db, session, now)
    _add(db, user_id, step, now, **work)
    await db.commit()


async def remove_session(db: AsyncSession, user_id: str, session_id: str) -> None:
    """Takes back a start. The caller commits."""
    query = select(FocusSession).where(
        FocusSession.id == session_id, FocusSession.user_id == user_id
    )
    session = (await db.execute(query)).scalar_one_or_none()
    if session is not None:
        await db.delete(session)
        await db.flush()


async def delete_session(
    db: AsyncSession, user_id: str, session_id: str, *, now: datetime | None = None
) -> None:
    """Deletes a session that is over, so that its time no longer counts."""
    query = select(FocusSession).where(
        FocusSession.id == session_id,
        FocusSession.user_id == user_id,
        FocusSession.kind == "focus",
    )
    session = (await db.execute(query)).scalar_one_or_none()
    if session is None or _state(session, now or utcnow()) != "over":
        raise _error(
            "FOCUS_SESSION_NOT_FOUND",
            "No finished session has this id",
            status.HTTP_404_NOT_FOUND,
        )
    await record_audit_log(
        db,
        user_id,
        actor="user",
        action_type="delete_focus_session",
        target_type="focus_session",
        target_id=session.id,
        status="success",
        details={"minutes": session.minutes},
        commit=False,
    )
    await db.delete(session)
    await db.commit()


async def set_lengths(db: AsyncSession, user_id: str, req: FocusLengths) -> None:
    """Counts from the next session on."""
    stored = await db.get(FocusSettings, user_id)
    if stored is None:
        db.add(FocusSettings(user_id=user_id, **req.model_dump()))
    else:
        for field, value in req.model_dump().items():
            setattr(stored, field, value)
    await db.commit()


async def started_semester(db: AsyncSession, user_id: str, today: date) -> Semester | None:
    """The semester that runs, or else the last one."""
    query = (
        select(Semester)
        .where(Semester.user_id == user_id, Semester.start_day <= today)
        .order_by(Semester.start_day.desc(), Semester.created_at.desc())
    )
    started = list((await db.execute(query)).scalars())
    running = [semester for semester in started if semester.end_day >= today]
    return next(iter(running or started), None)


def _month_end(day: date) -> date:
    return (day.replace(day=28) + timedelta(days=4)).replace(day=1) - timedelta(days=1)


def _buckets(period: FocusPeriod, start: date, end: date) -> list[FocusBucket]:
    buckets: list[FocusBucket] = []
    day = start
    while day <= end:
        last = (
            day
            if period == "week"
            else min(day + timedelta(days=6), end)
            if period == "month"
            else min(_month_end(day), end)
        )
        buckets.append(FocusBucket(start=day, end=last, minutes=0))
        day = last + timedelta(days=1)
    return buckets


def _midnight(day: date, zone: tzinfo) -> datetime:
    return datetime.combine(day, time(), tzinfo=zone).astimezone(UTC)


async def get_focus_stats(
    db: AsyncSession, user_id: str, period: FocusPeriod, *, now: datetime | None = None
) -> FocusStats:
    """The time of the sessions that are over. Each counts for the day on which it started."""
    now = now or utcnow()
    zone = await get_user_zone(db, user_id)
    today = now.astimezone(zone).date()
    semester: Semester | None = None
    if period == "week":
        start = today - timedelta(days=today.weekday())
        end = start + timedelta(days=6)
    elif period == "month":
        start, end = today.replace(day=1), _month_end(today)
    else:
        semester = await started_semester(db, user_id, today)
        if semester is None:
            return FocusStats(
                period=period,
                start=None,
                end=None,
                semester=None,
                minutes=0,
                buckets=[],
                courses=[],
                recent=[],
            )
        # Days far away would only add empty months.
        start = max(semester.start_day, today - _FARTHEST)
        end = min(semester.end_day, today + _FARTHEST)

    query = (
        select(FocusSession)
        .where(
            FocusSession.user_id == user_id,
            FocusSession.kind == "focus",
            FocusSession.paused_at.is_(None),
            FocusSession.ends_at <= now,
            FocusSession.started_at >= _midnight(start, zone),
            FocusSession.started_at < _midnight(end + timedelta(days=1), zone),
        )
        .order_by(FocusSession.started_at.desc())
    )
    buckets = _buckets(period, start, end)
    # The same name in other letters is the same course.
    courses: dict[str, CourseTime] = {}
    work: dict[tuple[date, str | None, str], FocusWork] = {}
    for session in (await db.execute(query)).scalars():
        day = session.started_at.astimezone(zone).date()
        for bucket in buckets:
            if bucket.start <= day <= bucket.end:
                bucket.minutes += session.minutes
        key = (session.course or "").lower()
        course = courses.setdefault(key, CourseTime(course=session.course, minutes=0))
        course.minutes += session.minutes
        done = work.setdefault(
            (day, session.title, key),
            FocusWork(day=day, title=session.title, course=course.course, sessions=[], minutes=0),
        )
        done.sessions.append(
            DoneSession(id=session.id, started_at=session.started_at, minutes=session.minutes)
        )
        done.minutes += session.minutes
    return FocusStats(
        period=period,
        start=start,
        end=end,
        semester=semester.name if semester else None,
        minutes=sum(bucket.minutes for bucket in buckets),
        buckets=buckets,
        courses=sorted(courses.values(), key=lambda item: -item.minutes),
        recent=list(work.values())[:_RECENT],
    )
