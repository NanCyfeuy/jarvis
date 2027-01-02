from collections.abc import Iterable, Sequence
from datetime import date, datetime
from typing import Any

from fastapi import HTTPException, status
from sqlalchemy import delete, func, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.workout import (
    Exercise,
    Workout,
    WorkoutEntry,
    WorkoutExercise,
    WorkoutSession,
)
from app.schemas.workout import (
    Best,
    EntryIn,
    EntryOut,
    ExerciseCreate,
    ExerciseListResponse,
    ExerciseOut,
    ExerciseResult,
    ExerciseResultsResponse,
    ExerciseUpdate,
    SessionListResponse,
    SessionOut,
    SessionSave,
    Target,
    WorkoutCreate,
    WorkoutExerciseIn,
    WorkoutExerciseOut,
    WorkoutListResponse,
    WorkoutOrder,
    WorkoutOut,
    WorkoutPlan,
    WorkoutUpdate,
)
from app.services.audit import record_audit_log
from app.services.common import store
from app.services.habit import today_for
from app.services.reminder import get_user_zone
from app.services.workout_sets import (
    bests,
    compare,
    keep_sets,
    result_of,
    sets_of,
    stored_sets,
)


def _error(code: str, message: str, status_code: int) -> HTTPException:
    return HTTPException(
        status_code=status_code, detail={"code": code, "message": message, "details": {}}
    )


def _not_found(code: str, message: str) -> HTTPException:
    return _error(code, message, status.HTTP_404_NOT_FOUND)


def _columns_of(target: Target | None) -> dict[str, int | None]:
    return {
        "target_sets": target.sets if target else None,
        "target_min": target.min if target else None,
        "target_max": target.max if target else None,
    }


def target_of(row: Exercise | WorkoutExercise) -> Target | None:
    if row.target_sets is None or row.target_min is None:
        return None
    return Target(sets=row.target_sets, min=row.target_min, max=row.target_max)


async def _audit(
    db: AsyncSession, user_id: str, action: str, kind: str, target_id: str | None, name: str
) -> None:
    await record_audit_log(
        db,
        user_id,
        actor="user",
        action_type=f"{action}_{kind}",
        target_type=kind,
        target_id=target_id,
        status="success",
        details={"name": name},
        commit=False,
    )


# Exercises


async def _find_exercise(db: AsyncSession, user_id: str, exercise_id: str) -> Exercise:
    exercise = (
        await db.execute(
            select(Exercise).where(Exercise.id == exercise_id, Exercise.user_id == user_id)
        )
    ).scalar_one_or_none()
    if exercise is None:
        raise _not_found("EXERCISE_NOT_FOUND", "Exercise not found")
    return exercise


async def exercises_by_id(
    db: AsyncSession, user_id: str, ids: Iterable[str]
) -> dict[str, Exercise]:
    """The exercises with these ids, or an error when one of them does not exist."""
    wanted = set(ids)
    rows = await db.execute(
        select(Exercise).where(Exercise.user_id == user_id, Exercise.id.in_(wanted))
    )
    found = {exercise.id: exercise for exercise in rows.scalars()}
    if len(found) != len(wanted):
        raise _not_found("EXERCISE_NOT_FOUND", "Exercise not found")
    return found


async def _last_results(
    db: AsyncSession, user_id: str, exercise_id: str | None = None
) -> dict[str, ExerciseResult]:
    newest_first = (
        func.row_number()
        .over(
            partition_by=WorkoutEntry.exercise_id,
            order_by=(WorkoutSession.day.desc(), WorkoutSession.created_at.desc()),
        )
        .label("place")
    )
    ranked = (
        select(WorkoutEntry.id, newest_first)
        .join(WorkoutSession, WorkoutSession.id == WorkoutEntry.session_id)
        .where(WorkoutSession.user_id == user_id, WorkoutEntry.exercise_id.is_not(None))
    )
    if exercise_id is not None:
        ranked = ranked.where(WorkoutEntry.exercise_id == exercise_id)
    places = ranked.subquery()
    rows = await db.execute(
        select(WorkoutEntry, WorkoutSession)
        .join(WorkoutSession, WorkoutSession.id == WorkoutEntry.session_id)
        .join(places, places.c.id == WorkoutEntry.id)
        .where(places.c.place == 1)
    )
    return {entry.exercise_id: result_of(entry, session) for entry, session in rows}


def _exercise_out(
    exercise: Exercise, last: ExerciseResult | None, best: Best | None = None
) -> ExerciseOut:
    target = target_of(exercise)
    assert target is not None
    return ExerciseOut(
        id=exercise.id,
        name=exercise.name,
        muscles=exercise.muscles,
        unit=exercise.unit,
        load=exercise.load,
        per_side=exercise.per_side,
        target=target,
        note=exercise.note,
        rest_seconds=exercise.rest_seconds,
        last_result=last,
        best=best,
    )


async def list_exercises(db: AsyncSession, user_id: str) -> ExerciseListResponse:
    exercises = (
        await db.execute(
            select(Exercise)
            .where(Exercise.user_id == user_id)
            .order_by(func.lower(Exercise.name), Exercise.id)
        )
    ).scalars()
    last = await _last_results(db, user_id)
    best = await bests(db, user_id)
    return ExerciseListResponse(
        items=[
            _exercise_out(exercise, last.get(exercise.id), best.get(exercise.id))
            for exercise in exercises
        ]
    )


def _new_exercise(user_id: str, req: ExerciseCreate) -> Exercise:
    return Exercise(
        user_id=user_id, **req.model_dump(exclude={"target"}), **_columns_of(req.target)
    )


async def create_exercise(
    db: AsyncSession, user_id: str, req: ExerciseCreate, *, is_tool: bool = False
) -> ExerciseOut:
    exercise = _new_exercise(user_id, req)
    db.add(exercise)
    await db.flush()
    if not is_tool:
        await _audit(db, user_id, "create", "exercise", exercise.id, exercise.name)
    await store(db, is_tool=is_tool)
    return _exercise_out(exercise, None)


async def update_exercise(
    db: AsyncSession, user_id: str, exercise_id: str, req: ExerciseUpdate
) -> ExerciseOut:
    exercise = await _find_exercise(db, user_id, exercise_id)
    changes: dict[str, Any] = {
        field: getattr(req, field)
        for field in req.model_fields_set - {"target"}
        if getattr(req, field) is not None or field in ("note", "rest_seconds")
    }
    if req.target is not None:
        changes.update(_columns_of(req.target))
    for field, value in changes.items():
        setattr(exercise, field, value)
    if "name" in changes:
        await db.execute(
            update(WorkoutEntry)
            .where(WorkoutEntry.exercise_id == exercise.id)
            .values(name=exercise.name)
        )
    await _audit(db, user_id, "update", "exercise", exercise.id, exercise.name)
    await db.commit()
    last = await _last_results(db, user_id, exercise.id)
    best = await bests(db, user_id, exercise.id)
    return _exercise_out(exercise, last.get(exercise.id), best.get(exercise.id))


async def delete_exercise(db: AsyncSession, user_id: str, exercise_id: str) -> None:
    """Delete an exercise and take it out of the workouts. What was done of it stays."""
    exercise = await _find_exercise(db, user_id, exercise_id)
    await _audit(db, user_id, "delete", "exercise", exercise.id, exercise.name)
    await db.delete(exercise)
    await db.commit()


async def list_results(
    db: AsyncSession, user_id: str, exercise_id: str, limit: int
) -> ExerciseResultsResponse:
    await _find_exercise(db, user_id, exercise_id)
    rows = await db.execute(
        select(WorkoutEntry, WorkoutSession)
        .join(WorkoutSession, WorkoutSession.id == WorkoutEntry.session_id)
        .where(WorkoutSession.user_id == user_id, WorkoutEntry.exercise_id == exercise_id)
        .order_by(WorkoutSession.day.desc(), WorkoutSession.created_at.desc())
        .limit(limit)
    )
    return ExerciseResultsResponse(items=[result_of(entry, session) for entry, session in rows])


# Workouts


async def find_workout(db: AsyncSession, user_id: str, workout_id: str) -> Workout:
    workout = (
        await db.execute(
            select(Workout).where(Workout.id == workout_id, Workout.user_id == user_id)
        )
    ).scalar_one_or_none()
    if workout is None:
        raise _not_found("WORKOUT_NOT_FOUND", "Workout not found")
    return workout


async def workouts_of(db: AsyncSession, user_id: str) -> list[Workout]:
    rows = await db.execute(
        select(Workout)
        .where(Workout.user_id == user_id)
        .order_by(Workout.position, Workout.created_at, Workout.id)
    )
    return list(rows.scalars())


async def _workouts_out(db: AsyncSession, workouts: Sequence[Workout]) -> list[WorkoutOut]:
    exercises: dict[str, list[WorkoutExerciseOut]] = {workout.id: [] for workout in workouts}
    rows = await db.execute(
        select(WorkoutExercise)
        .where(WorkoutExercise.workout_id.in_(exercises))
        .order_by(WorkoutExercise.position)
    )
    for row in rows.scalars():
        exercises[row.workout_id].append(
            WorkoutExerciseOut(exercise_id=row.exercise_id, target=target_of(row))
        )
    return [
        WorkoutOut(
            id=workout.id,
            name=workout.name,
            weekdays=workout.weekdays,
            remind_time=workout.remind_time,
            exercises=exercises[workout.id],
            warm_up=workout.warm_up,
            cool_down=workout.cool_down,
        )
        for workout in workouts
    ]


async def list_workouts(db: AsyncSession, user_id: str) -> WorkoutListResponse:
    zone = await get_user_zone(db, user_id)
    return WorkoutListResponse(
        today=datetime.now(zone).date(),
        timezone=str(zone),
        items=await _workouts_out(db, await workouts_of(db, user_id)),
    )


async def _set_exercises(
    db: AsyncSession, workout_id: str, exercises: Iterable[WorkoutExerciseIn]
) -> None:
    await db.execute(delete(WorkoutExercise).where(WorkoutExercise.workout_id == workout_id))
    db.add_all(
        WorkoutExercise(
            workout_id=workout_id,
            exercise_id=item.exercise_id,
            position=position,
            **_columns_of(item.target),
        )
        for position, item in enumerate(exercises)
    )


async def _next_position(db: AsyncSession, user_id: str) -> int:
    last = await db.scalar(select(func.max(Workout.position)).where(Workout.user_id == user_id))
    return 0 if last is None else last + 1


async def create_workout(
    db: AsyncSession, user_id: str, req: WorkoutCreate, *, is_tool: bool = False
) -> WorkoutOut:
    await exercises_by_id(db, user_id, (item.exercise_id for item in req.exercises))
    workout = Workout(
        user_id=user_id,
        position=await _next_position(db, user_id),
        **req.model_dump(exclude={"exercises"}),
    )
    db.add(workout)
    await db.flush()
    await _set_exercises(db, workout.id, req.exercises)
    if not is_tool:
        await _audit(db, user_id, "create", "workout", workout.id, workout.name)
    await store(db, is_tool=is_tool)
    return (await _workouts_out(db, [workout]))[0]


async def name_sessions(db: AsyncSession, workout: Workout) -> None:
    """The sessions carry the name that their workout has now."""
    await db.execute(
        update(WorkoutSession)
        .where(WorkoutSession.workout_id == workout.id)
        .values(workout_name=workout.name)
    )


async def update_workout(
    db: AsyncSession, user_id: str, workout_id: str, req: WorkoutUpdate, *, is_tool: bool = False
) -> WorkoutOut:
    workout = await find_workout(db, user_id, workout_id)
    for field in req.model_fields_set - {"exercises"}:
        value = getattr(req, field)
        if field in ("warm_up", "cool_down"):
            setattr(workout, field, None if value is None else [m.model_dump() for m in value])
        elif value is not None or field == "remind_time":
            setattr(workout, field, value)
    if req.name is not None:
        await name_sessions(db, workout)
    if req.exercises is not None:
        await exercises_by_id(db, user_id, (item.exercise_id for item in req.exercises))
        await _set_exercises(db, workout.id, req.exercises)
    if not is_tool:
        await _audit(db, user_id, "update", "workout", workout.id, workout.name)
    await store(db, is_tool=is_tool)
    return (await _workouts_out(db, [workout]))[0]


async def delete_workout(
    db: AsyncSession, user_id: str, workout_id: str, *, is_tool: bool = False
) -> None:
    """Delete a workout. Its exercises and its sessions stay."""
    workout = await find_workout(db, user_id, workout_id)
    if not is_tool:
        await _audit(db, user_id, "delete", "workout", workout.id, workout.name)
    await db.delete(workout)
    await store(db, is_tool=is_tool)


async def order_workouts(
    db: AsyncSession, user_id: str, req: WorkoutOrder
) -> WorkoutListResponse:
    workouts = {workout.id: workout for workout in await workouts_of(db, user_id)}
    if not workouts.keys() >= set(req.ids):
        raise _not_found("WORKOUT_NOT_FOUND", "Workout not found")
    for position, workout_id in enumerate(dict.fromkeys([*req.ids, *workouts])):
        workouts[workout_id].position = position
    await db.commit()
    return await list_workouts(db, user_id)


async def add_plan(db: AsyncSession, user_id: str, req: WorkoutPlan) -> WorkoutListResponse:
    """Add all workouts of a plan. An exercise that is there already is used again."""
    rows = await db.execute(select(Exercise).where(Exercise.user_id == user_id))
    present = {exercise.name.casefold(): exercise for exercise in rows.scalars()}
    exercises: list[Exercise] = []
    for item in req.exercises:
        exercise = present.setdefault(item.name.casefold(), _new_exercise(user_id, item))
        db.add(exercise)
        exercises.append(exercise)
    first = await _next_position(db, user_id)
    workouts = [
        Workout(
            user_id=user_id,
            position=first + index,
            **plan.model_dump(exclude={"exercises"}),
        )
        for index, plan in enumerate(req.workouts)
    ]
    db.add_all(workouts)
    await db.flush()
    for workout, plan in zip(workouts, req.workouts, strict=True):
        # Two exercises of the plan can stand for the same one.
        used = {exercises[item.exercise].id: item.target for item in plan.exercises}
        await _set_exercises(
            db,
            workout.id,
            [WorkoutExerciseIn(exercise_id=id_, target=target) for id_, target in used.items()],
        )
        await _audit(db, user_id, "create", "workout", workout.id, workout.name)
    await db.commit()
    return await list_workouts(db, user_id)


# Sessions


async def _sessions_out(
    db: AsyncSession, sessions: Sequence[WorkoutSession]
) -> list[SessionOut]:
    entries: dict[str, list[EntryOut]] = {session.id: [] for session in sessions}
    rows = await db.execute(
        select(WorkoutEntry)
        .where(WorkoutEntry.session_id.in_(entries))
        .order_by(WorkoutEntry.position)
    )
    shown: dict[str, EntryOut] = {}
    for entry in rows.scalars():
        shown[entry.id] = EntryOut(
            exercise_id=entry.exercise_id,
            name=entry.name,
            unit=entry.unit,
            per_side=entry.per_side,
            sets=entry.sets,
            amount=entry.amount,
            note=entry.note,
            set_results=sets_of(entry),
        )
        entries[entry.session_id].append(shown[entry.id])
    if sessions:
        await compare(db, sessions[0].user_id, shown)
    return [
        SessionOut(
            id=session.id,
            workout_id=session.workout_id,
            workout_name=session.workout_name,
            day=session.day,
            note=session.note,
            duration_seconds=session.duration_seconds,
            entries=entries[session.id],
            warm_up_done=session.warm_up_done,
            cool_down_done=session.cool_down_done,
        )
        for session in sessions
    ]


async def list_sessions(
    db: AsyncSession,
    user_id: str,
    *,
    start: date | None = None,
    end: date | None = None,
    limit: int,
) -> SessionListResponse:
    conditions = [WorkoutSession.user_id == user_id]
    if start is not None:
        conditions.append(WorkoutSession.day >= start)
    if end is not None:
        conditions.append(WorkoutSession.day <= end)
    total = await db.scalar(select(func.count(WorkoutSession.id)).where(*conditions))
    sessions = (
        await db.execute(
            select(WorkoutSession)
            .where(*conditions)
            .order_by(WorkoutSession.day.desc(), WorkoutSession.created_at.desc())
            .limit(limit)
        )
    ).scalars()
    return SessionListResponse(
        items=await _sessions_out(db, list(sessions)), total=total or 0
    )


def new_entry(
    session_id: str, position: int, item: EntryIn, exercises: dict[str, Exercise]
) -> WorkoutEntry:
    source: Exercise | EntryIn = exercises[item.exercise_id] if item.exercise_id else item
    return WorkoutEntry(
        session_id=session_id,
        exercise_id=item.exercise_id,
        name=source.name,
        unit=source.unit,
        per_side=source.per_side,
        position=position,
        sets=item.sets,
        amount=item.amount,
        set_results=stored_sets(item),
        note=item.note,
    )


async def _store_session(db: AsyncSession, user_id: str, req: SessionSave) -> WorkoutSession:
    workout = await find_workout(db, user_id, req.workout_id)
    exercises = await exercises_by_id(
        db, user_id, (item.exercise_id for item in req.entries if item.exercise_id)
    )
    rows = await db.execute(
        select(WorkoutSession).where(
            WorkoutSession.workout_id == workout.id,
            WorkoutSession.day.in_({req.day, req.moved_from or req.day}),
        )
    )
    stored = {session.day: session for session in rows.scalars()}
    session = stored.get(req.moved_from or req.day) or stored.get(req.day)
    if session is None:
        session = WorkoutSession(user_id=user_id, workout_id=workout.id, day=req.day)
        db.add(session)
    elif session.day != req.day:
        if req.day in stored:
            await db.delete(stored[req.day])
            await db.flush()
        session.day = req.day
    session.workout_name = workout.name
    session.note = req.note
    for field in ("warm_up_done", "cool_down_done"):
        value = getattr(req, field)
        if value is not None:
            setattr(session, field, value)
    if "duration_seconds" in req.model_fields_set:
        session.duration_seconds = req.duration_seconds
    await db.flush()
    stored_entries = await db.scalars(
        select(WorkoutEntry)
        .where(WorkoutEntry.session_id == session.id)
        .order_by(WorkoutEntry.position)
    )
    # Copies, so that a second try starts from what the client sent.
    items = [item.model_copy() for item in req.entries]
    keep_sets(items, stored_entries.all())
    await db.execute(delete(WorkoutEntry).where(WorkoutEntry.session_id == session.id))
    db.add_all(
        new_entry(session.id, position, item, exercises)
        for position, item in enumerate(items)
    )
    await db.commit()
    return session


async def save_session(db: AsyncSession, user_id: str, req: SessionSave) -> SessionOut:
    """Store what was done of a workout on a day, in place of what was stored for that day."""
    if req.day > await today_for(db, user_id):
        raise _error(
            "WORKOUT_DAY_IN_FUTURE",
            "A day that has not come yet cannot have a workout",
            status.HTTP_400_BAD_REQUEST,
        )
    try:
        session = await _store_session(db, user_id, req)
    except IntegrityError:
        # The same session was stored by another request in the meantime.
        await db.rollback()
        session = await _store_session(db, user_id, req)
    return (await _sessions_out(db, [session]))[0]


async def delete_session(db: AsyncSession, user_id: str, session_id: str) -> None:
    session = (
        await db.execute(
            select(WorkoutSession).where(
                WorkoutSession.id == session_id, WorkoutSession.user_id == user_id
            )
        )
    ).scalar_one_or_none()
    if session is None:
        raise _not_found("WORKOUT_SESSION_NOT_FOUND", "Workout session not found")
    name = f"{session.workout_name} {session.day}"
    await _audit(db, user_id, "delete", "workout_session", session.id, name)
    await db.delete(session)
    await db.commit()
