"""What the assistant can do with workouts: planning them, and writing down what was done."""

from collections.abc import Sequence
from datetime import date
from typing import Annotated, Any, Self

from pydantic import BaseModel, ConfigDict, Field, StringConstraints, model_validator
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.workout import (
    Exercise,
    Workout,
    WorkoutEntry,
    WorkoutExercise,
    WorkoutSession,
)
from app.schemas.workout import (
    MAX_EXERCISES,
    MAX_MOVES,
    Amount,
    EntryIn,
    EntryNote,
    ExerciseCreate,
    ExerciseName,
    Load,
    Note,
    RestSeconds,
    Sets,
    Target,
    Unit,
    WorkoutCreate,
    WorkoutExerciseIn,
    WorkoutUpdate,
)
from app.services import workout as workouts
from app.services.habit import today_for
from app.services.habit_tools import REMIND_TIME, WEEKDAYS
from app.services.kept_rows import KeptRow, changed, deleted, made, undo_rows
from app.services.preference import get_user_preferences
from app.services.tool_targets import (
    fits_name,
    given_fields,
    new_values,
    nothing_to_change,
    only_changes,
    pick,
    same_name,
    tool_error,
)

_RECENT_TRAININGS = 10
_MOST_ENTRIES = MAX_EXERCISES * 2
# A training without a workout, in the languages of the app.
_FREE_TRAINING = {True: "Latihan bebas", False: "Free training"}

_IS_NEW = {
    "type": "boolean",
    "description": "True once the user said that it is none of the similar ones",
}
_WORKOUT = {"type": "string", "description": "Name or ID"}


def _moves(part: str) -> dict[str, Any]:
    return {
        "type": "array",
        "description": (
            f"The whole {part}: timed moves in order, at most {MAX_MOVES}. "
            "An empty list takes it away"
        ),
        "items": {
            "type": "object",
            "properties": {
                "name": {"type": "string"},
                "seconds": {"type": "integer", "description": "5 to 600"},
                "per_side": {"type": "boolean", "description": "The time is for each side"},
                "note": {"type": "string"},
            },
            "required": ["name", "seconds"],
        },
    }


_PARTS = {"warm_up": _moves("warm-up"), "cool_down": _moves("cool-down")}


def _exercises(description: str, *, is_done: bool) -> dict[str, Any]:
    fields: dict[str, Any] = {
        "name": {"type": "string"},
        "sets": {"type": "integer"},
        "amount": {"type": "integer", "description": "Repetitions or seconds of one set"},
        "unit": {"type": "string", "enum": ["reps", "seconds"]},
    }
    if is_done:
        fields["note"] = {"type": "string", "description": "Weight, distance and the like"}
    else:
        fields["amount_max"] = {"type": "integer", "description": "For a range such as 8 to 12"}
        fields["rest_seconds"] = {
            "type": "integer",
            "description": "Rest after a set of a new exercise, 0 to 900",
        }
    return {
        "type": "array",
        "description": description,
        "items": {
            "type": "object",
            "properties": {**fields, "is_new": _IS_NEW},
            "required": ["name", "sets", "amount"] if is_done else ["name"],
        },
    }


WORKOUT_TOOLS: list[dict[str, Any]] = [
    {
        "name": "list_workouts",
        "description": (
            "Read the workouts with their exercises, targets, warm-up and cool-down, the "
            "library of exercises, and the last trainings."
        ),
        "parameters": {"type": "object", "properties": {}},
    },
    {
        "name": "set_exercise_load",
        "description": (
            "Set what is lifted in an exercise: body (no weight), weight, or added to the "
            "weight of the body."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "exercise": {"type": "string", "description": "Name or ID"},
                "load": {"type": "string", "enum": ["body", "weight", "added"]},
            },
            "required": ["exercise", "load"],
        },
    },
    {
        "name": "record_workout",
        "description": (
            "Write down exercises that the user did. They are added to what is there for that "
            "day. Give a workout without exercises only when all of it was done as planned."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "workout": {
                    "type": "string",
                    "description": "Name or ID, only if the user names it",
                },
                "exercises": _exercises("What was done", is_done=True),
                "day": {"type": "string", "description": "YYYY-MM-DD, today if left out"},
                "note": {"type": "string", "description": "About the whole training"},
            },
        },
    },
    {
        "name": "create_workout",
        "description": (
            "Plan a workout with its days, reminder, exercises, warm-up and cool-down."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "name": {"type": "string"},
                "weekdays": WEEKDAYS,
                "remind_time": REMIND_TIME,
                "exercises": _exercises("In the order of the training", is_done=False),
                **_PARTS,
            },
            "required": ["name"],
        },
    },
    {
        "name": "update_workout",
        "description": "Change a workout. Exercises that are not named stay as they are.",
        "parameters": {
            "type": "object",
            "properties": {
                "workout": _WORKOUT,
                "name": {"type": "string", "description": "New name"},
                "weekdays": WEEKDAYS,
                "remind_time": REMIND_TIME,
                "exercises": _exercises("To add, or with a new target", is_done=False),
                "remove_exercises": {"type": "array", "items": {"type": "string"}},
                **_PARTS,
            },
            "required": ["workout"],
        },
    },
]


class _Spoken(BaseModel):
    """An exercise as the assistant names it."""

    name: ExerciseName
    unit: Unit | None = None
    is_new: bool | None = None


class _Done(_Spoken):
    sets: Sets
    amount: Amount
    note: EntryNote = None


class _LoadChange(BaseModel):
    load: Load


class _Training(BaseModel):
    day: date | None = None
    note: Note = None


class _Planned(_Spoken):
    sets: Sets | None = None
    amount: Amount | None = None
    amount_max: Amount | None = None
    rest_seconds: RestSeconds | None = None

    @model_validator(mode="after")
    def check_target(self) -> Self:
        if self.amount is None and self.amount_max is not None:
            raise ValueError("amount_max needs an amount")
        return self


class _ShownExercise(BaseModel):
    """An exercise in the payload, as the card shows it. A new one has no ID yet."""

    model_config = ConfigDict(extra="ignore")

    exercise_id: str | None = None
    name: ExerciseName
    unit: Unit = "reps"
    per_side: bool = False


class _ShownEntry(_ShownExercise):
    sets: Sets
    amount: Amount
    note: EntryNote = None


class _ShownPlan(_ShownExercise):
    target: Target | None = None
    rest_seconds: RestSeconds | None = None


class _RecordPayload(BaseModel):
    workout_id: str | None = None
    session_id: str | None = None
    workout_name: Annotated[str, StringConstraints(min_length=1, max_length=60)]
    day: date
    note: Note = None
    exercises: list[_ShownEntry] = Field(min_length=1, max_length=_MOST_ENTRIES)


async def _library(db: AsyncSession, user_id: str) -> list[Exercise]:
    rows = await db.scalars(
        select(Exercise)
        .where(Exercise.user_id == user_id)
        .order_by(func.lower(Exercise.name), Exercise.id)
    )
    return list(rows)


async def _find_workout(db: AsyncSession, user_id: str, ref: Any) -> Workout:
    rows = await workouts.workouts_of(db, user_id)
    return pick(ref, rows, "workout", name_of=lambda workout: workout.name)


async def _plan_of(db: AsyncSession, workout_id: str) -> list[WorkoutExercise]:
    rows = await db.scalars(
        select(WorkoutExercise)
        .where(WorkoutExercise.workout_id == workout_id)
        .order_by(WorkoutExercise.position)
    )
    return list(rows)


def _match(spoken: Sequence[_Spoken], library: Sequence[Exercise]) -> list[Exercise | None]:
    """The exercises of the library that are meant, with None for new ones."""
    matches: list[Exercise | None] = []
    doubts: list[str] = []
    for item in spoken:
        found = next((other for other in library if same_name(other.name, item.name)), None)
        matches.append(found)
        if found is None and not item.is_new:
            # "Push up" next to "Incline push-up" may be either of them.
            similar = [
                other.name
                for other in library
                if fits_name(item.name, other.name) or fits_name(other.name, item.name)
            ]
            if similar:
                doubts.append(f"'{item.name}' may be {' or '.join(similar[:10])}")
        if found is not None and item.unit not in (None, found.unit):
            raise tool_error(
                "EXERCISE_OTHER_UNIT",
                f"'{found.name}' is counted in {found.unit}, not {item.unit}",
            )
    if doubts:
        raise tool_error(
            "SEVERAL_FIT",
            f"{'; '.join(doubts)}. Ask the user whether one of them is meant or a new "
            "exercise (is_new)",
            409,
        )
    return matches


def _shown(spoken: _Spoken, found: Exercise | None) -> dict[str, Any]:
    return {
        "exercise_id": found.id if found else None,
        "name": found.name if found else spoken.name,
        "unit": found.unit if found else spoken.unit or "reps",
        "per_side": found.per_side if found else False,
    }


def _shown_plan(
    spoken: _Planned, found: Exercise | None, present: Target | None
) -> dict[str, Any]:
    shown = _shown(spoken, found)
    # The rest of an exercise that exists is changed in the app.
    if found is None and spoken.rest_seconds is not None:
        shown["rest_seconds"] = spoken.rest_seconds
    if found is not None and spoken.sets is None and spoken.amount is None:
        # The target of the exercise itself counts.
        return shown
    usual = present or Target(sets=3, min=30 if shown["unit"] == "seconds" else 10)
    if spoken.amount is None:
        least, most = usual.min, usual.max
    else:
        least, most = spoken.amount, spoken.amount_max
    target = Target(sets=spoken.sets or usual.sets, min=least, max=most)
    return {**shown, "target": target.model_dump()}


def _list(value: Any, name: str) -> list[Any]:
    if value is None:
        return []
    if not isinstance(value, list) or len(value) > MAX_EXERCISES:
        raise tool_error("INVALID_PAYLOAD", f"{name} must be a list of at most {MAX_EXERCISES}")
    return value


def _planned(
    payload: dict[str, Any],
    library: Sequence[Exercise],
    targets: dict[str, Target | None] | None = None,
) -> list[dict[str, Any]]:
    spoken = [
        _Planned.model_validate(item) for item in _list(payload.get("exercises"), "exercises")
    ]
    for place, item in enumerate(spoken):
        if any(same_name(item.name, other.name) for other in spoken[:place]):
            raise tool_error("INVALID_PAYLOAD", f"'{item.name}' is there twice")
    shown = []
    for item, found in zip(spoken, _match(spoken, library), strict=True):
        present = None
        if found is not None:
            present = (targets or {}).get(found.id) or workouts.target_of(found)
        shown.append(_shown_plan(item, found, present))
    return shown


async def read_workouts(db: AsyncSession, user_id: str) -> dict[str, Any]:
    library = await workouts.list_exercises(db, user_id)
    names = {item.id: item for item in library.items}
    found = await workouts.list_workouts(db, user_id)
    last = await workouts.list_sessions(db, user_id, limit=_RECENT_TRAININGS)
    return {
        "today": found.today.isoformat(),
        "workouts": [
            {
                "id": workout.id,
                "name": workout.name,
                "weekdays": workout.weekdays,
                "remind_time": workout.remind_time,
                **workout.model_dump(include={"warm_up", "cool_down"}, exclude_none=True),
                "exercises": [
                    {
                        "name": names[item.exercise_id].name,
                        "target": (item.target or names[item.exercise_id].target).model_dump(
                            exclude_none=True
                        ),
                    }
                    for item in workout.exercises
                ],
            }
            for workout in found.items
        ],
        "exercises": [
            {
                "name": item.name,
                "unit": item.unit,
                "load": item.load,
                "best": item.best.model_dump(mode="json", exclude_none=True)
                if item.best
                else None,
                "rest_seconds": item.rest_seconds,
                "last_result": item.last_result.model_dump(
                    mode="json",
                    include={"day", "sets", "amount", "note", "set_results"},
                    exclude_none=True,
                )
                if item.last_result
                else None,
            }
            for item in library.items[:200]
        ],
        "last_trainings": last.model_dump(
            mode="json",
            include={
                "items": {
                    "__all__": {
                        "day": True,
                        "workout_name": True,
                        "note": True,
                        "entries": {
                            "__all__": {"name", "unit", "sets", "amount", "note", "set_results"}
                        },
                    }
                }
            },
        )["items"],
    }


async def _sessions_on(db: AsyncSession, user_id: str, day: date) -> list[WorkoutSession]:
    rows = await db.scalars(
        select(WorkoutSession)
        .where(WorkoutSession.user_id == user_id, WorkoutSession.day == day)
        .order_by(WorkoutSession.created_at.desc(), WorkoutSession.id)
    )
    return list(rows)


async def _free_session(
    db: AsyncSession, sessions: Sequence[WorkoutSession], entries: list[dict[str, Any]]
) -> tuple[str | None, WorkoutSession | None]:
    """Where exercises without a workout belong: a training of that day that plans them all."""
    wanted = {entry["exercise_id"] for entry in entries}
    for session in sessions:
        if session.workout_id is not None:
            plan = await _plan_of(db, session.workout_id)
            if wanted <= {row.exercise_id for row in plan}:
                return session.workout_id, session
    free = _FREE_TRAINING.values()
    return None, next(
        (item for item in sessions if item.workout_id is None and item.workout_name in free), None
    )


async def _describe_record(
    db: AsyncSession, user_id: str, payload: dict[str, Any]
) -> dict[str, Any]:
    said = _Training.model_validate({key: payload.get(key) or None for key in ("day", "note")})
    today = await today_for(db, user_id)
    day = said.day or today
    if day > today:
        raise tool_error(
            "WORKOUT_DAY_IN_FUTURE", "A day that has not come yet cannot have a workout"
        )
    library = await _library(db, user_id)
    spoken = [
        _Done.model_validate(item) for item in _list(payload.get("exercises"), "exercises")
    ]
    entries: list[dict[str, Any]] = [
        {
            **_shown(item, found),
            **item.model_dump(include={"sets", "amount", "note"}, exclude_none=True),
        }
        for item, found in zip(spoken, _match(spoken, library), strict=True)
    ]
    sessions = await _sessions_on(db, user_id, day)
    if payload.get("workout"):
        workout = await _find_workout(db, user_id, payload["workout"])
        workout_id, name = workout.id, workout.name
        session = next((item for item in sessions if item.workout_id == workout.id), None)
        if not entries:
            if session is not None:
                raise tool_error(
                    "ALREADY_RECORDED",
                    f"'{name}' is already written down for {day}. Name the exercises to add",
                    409,
                )
            entries = await _as_planned(db, workout.id, library)
    else:
        workout_id, session = await _free_session(db, sessions, entries)
        language = (await get_user_preferences(db, user_id)).language or ""
        is_id = language.strip().lower().startswith("id")
        name = session.workout_name if session else _FREE_TRAINING[is_id]
    if not entries:
        raise tool_error("INVALID_PAYLOAD", "Name the exercises that were done, or the workout")
    return {
        "workout_id": workout_id,
        "session_id": session.id if session else None,
        "workout_name": name,
        "day": day.isoformat(),
        "exercises": entries,
        **({"note": said.note} if said.note else {}),
    }


async def _as_planned(
    db: AsyncSession, workout_id: str, library: Sequence[Exercise]
) -> list[dict[str, Any]]:
    by_id = {item.id: item for item in library}
    entries = []
    for row in await _plan_of(db, workout_id):
        exercise = by_id[row.exercise_id]
        target = workouts.target_of(row) or workouts.target_of(exercise)
        assert target is not None
        shown = _shown(_Spoken(name=exercise.name), exercise)
        entries.append({**shown, "sets": target.sets, "amount": target.min})
    return entries


async def describe_workout(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> dict[str, Any]:
    if action_type == "record_workout":
        return await _describe_record(db, user_id, payload)
    if action_type == "create_workout":
        return await _describe_new(db, user_id, payload)
    if action_type == "set_exercise_load":
        return await _describe_load(db, user_id, payload)
    found = await _find_workout(db, user_id, payload.get("workout"))
    shown: dict[str, Any] = {"workout_id": found.id, "workout_name": found.name}
    if action_type == "delete_workout":
        trainings = select(func.count()).where(WorkoutSession.workout_id == found.id)
        return {
            **shown,
            "exercise_count": len(await _plan_of(db, found.id)),
            "training_count": await db.scalar(trainings),
        }
    return {**shown, **await _describe_change(db, user_id, found, payload)}


def _unset_parts(workout: WorkoutCreate) -> set[str]:
    return {part for part in _PARTS if getattr(workout, part) is None}


async def _describe_load(
    db: AsyncSession, user_id: str, payload: dict[str, Any]
) -> dict[str, Any]:
    wanted = _LoadChange.model_validate({"load": payload.get("load")})
    ref = payload.get("exercise") or payload.get("exercise_id")
    found = pick(ref, await _library(db, user_id), "exercise", name_of=lambda item: item.name)
    return {
        "exercise_id": found.id,
        "exercise_name": found.name,
        **only_changes({"load": wanted.load}, {"load": found.load}),
    }


async def _set_load(
    db: AsyncSession, user_id: str, payload: dict[str, Any]
) -> tuple[dict[str, Any], dict[str, Any], str, str]:
    ref = str(payload.get("exercise_id"))
    found = (await workouts.exercises_by_id(db, user_id, [ref]))[ref]
    change = new_values(payload, _LoadChange)
    rows = [changed(found, "load")]
    found.load = change.load
    await db.flush()
    result = {"exercise_id": found.id, "name": found.name, "load": found.load}
    return result, undo_rows(rows, "exercise", found.id), "exercise", found.id


async def _describe_new(
    db: AsyncSession, user_id: str, payload: dict[str, Any]
) -> dict[str, Any]:
    keys = ("name", "weekdays", "remind_time", "warm_up", "cool_down")
    given = {key: payload.get(key) for key in keys}
    workout = WorkoutCreate.model_validate(
        {key: value for key, value in given.items() if value not in (None, "")}
    )
    if any(same_name(item.name, workout.name) for item in await workouts.workouts_of(db, user_id)):
        raise tool_error(
            "ALREADY_THERE", f"There is a workout '{workout.name}' already; change that one", 409
        )
    return {
        **workout.model_dump(exclude={"exercises", *_unset_parts(workout)}),
        "exercises": _planned(payload, await _library(db, user_id)),
    }


async def _describe_change(
    db: AsyncSession, user_id: str, workout: Workout, payload: dict[str, Any]
) -> dict[str, Any]:
    plain = {key: payload.get(key) for key in ("name", "weekdays", "remind_time")}
    given = given_fields(plain, WorkoutUpdate, can_be_emptied={"remind_time"})
    library = await _library(db, user_id)
    plan = await _plan_of(db, workout.id)
    present = {row.exercise_id for row in plan}
    in_plan = [item for item in library if item.id in present]
    # Of similar exercises, the one in the workout is meant.
    exercises = _planned(
        payload,
        [*in_plan, *(item for item in library if item.id not in present)],
        {row.exercise_id: workouts.target_of(row) for row in plan},
    )
    removed = [
        pick(ref, in_plan, "exercise", name_of=lambda item: item.name)
        for ref in _list(payload.get("remove_exercises"), "remove_exercises")
    ]
    exercises = [
        {**item, "is_added": item["exercise_id"] not in present}
        for item in exercises
        # One that is there needs a new target to change anything.
        if item["exercise_id"] not in present or "target" in item
    ]
    if {item["exercise_id"] for item in exercises} & {item.id for item in removed}:
        raise tool_error("INVALID_PAYLOAD", "An exercise cannot be changed and removed at once")
    added = sum(item["is_added"] for item in exercises)
    if len(plan) + added - len(removed) > MAX_EXERCISES:
        raise tool_error("INVALID_PAYLOAD", f"A workout has at most {MAX_EXERCISES} exercises")
    lists: dict[str, Any] = {}
    if exercises:
        lists["exercises"] = exercises
    if removed:
        lists["removed_exercises"] = [
            {"exercise_id": item.id, "name": item.name} for item in removed
        ]
    # A list, also an empty one, replaces the whole part.
    for part in _PARTS:
        if payload.get(part) is not None:
            update_of = WorkoutUpdate.model_validate({part: payload[part]})
            given[part] = update_of.model_dump()[part]
    current = {field: getattr(workout, field) for field in given}
    if given != current:
        return {**only_changes(given, current), **lists}
    if not lists:
        raise nothing_to_change()
    return {"before": {}, **lists}


async def _made_exercises(
    db: AsyncSession, user_id: str, items: Sequence[_ShownExercise], targets: Sequence[Target]
) -> list[KeptRow]:
    """Add the exercises that are not in the library yet, and give each item its ID."""
    present = {item.id: item for item in await _library(db, user_id)}
    kept: list[KeptRow] = []
    for item, target in zip(items, targets, strict=True):
        found = present.get(item.exercise_id or "") or next(
            (other for other in present.values() if same_name(other.name, item.name)), None
        )
        if found is None:
            new = ExerciseCreate(
                name=item.name,
                unit=item.unit,
                target=target,
                rest_seconds=getattr(item, "rest_seconds", None),
            )
            out = await workouts.create_exercise(db, user_id, new, is_tool=True)
            found = (await workouts.exercises_by_id(db, user_id, [out.id]))[out.id]
            present[found.id] = found
            kept.append(made(found, WorkoutEntry.exercise_id, WorkoutExercise.exercise_id))
        item.exercise_id = found.id
    return kept


async def _record(
    db: AsyncSession, user_id: str, payload: dict[str, Any]
) -> tuple[dict[str, Any], dict[str, Any], str, str]:
    done = _RecordPayload.model_validate(payload)
    if done.day > await today_for(db, user_id):
        raise tool_error(
            "WORKOUT_DAY_IN_FUTURE", "A day that has not come yet cannot have a workout"
        )
    if done.workout_id is not None:
        await workouts.find_workout(db, user_id, done.workout_id)
    # The day may have got its training since the card was made.
    session = next(
        (
            item
            for item in await _sessions_on(db, user_id, done.day)
            if (
                item.workout_id == done.workout_id
                if done.workout_id
                else item.id == done.session_id or item.workout_name == done.workout_name
            )
        ),
        None,
    )
    new_exercises = await _made_exercises(
        db,
        user_id,
        done.exercises,
        [Target(sets=item.sets, min=item.amount) for item in done.exercises],
    )
    rows: list[KeptRow] = []
    position = 0
    if session is None:
        session = WorkoutSession(
            user_id=user_id,
            workout_id=done.workout_id,
            workout_name=done.workout_name,
            day=done.day,
            note=done.note,
        )
        db.add(session)
        await db.flush()
    else:
        stored = await db.scalars(
            select(WorkoutEntry.position).where(WorkoutEntry.session_id == session.id)
        )
        positions = stored.all()
        if len(positions) + len(done.exercises) > _MOST_ENTRIES:
            raise tool_error("INVALID_PAYLOAD", f"A day has at most {_MOST_ENTRIES} entries")
        position = max(positions, default=-1) + 1
        if done.note:
            rows.append(changed(session, "note"))
            note = f"{session.note}\n{done.note}" if session.note else done.note
            if len(note) > 1000:
                raise tool_error("INVALID_PAYLOAD", "The note of this training is full")
            session.note = note
    library = {item.id: item for item in await _library(db, user_id)}
    entries = [
        workouts.new_entry(
            session.id, position + index, EntryIn.model_validate(item.model_dump()), library
        )
        for index, item in enumerate(done.exercises)
    ]
    db.add_all(entries)
    await db.flush()
    kept = [*(made(entry) for entry in entries), *rows, *new_exercises]
    # Saving the training in the app stores its entries anew, and then these are not known.
    undo = undo_rows(kept, "workout_session", session.id, first_must_exist=True)
    result = {
        "session_id": session.id,
        "workout_name": session.workout_name,
        "day": session.day.isoformat(),
        "recorded": [
            item.model_dump(include={"name", "sets", "amount", "unit", "note"}, exclude_none=True)
            for item in done.exercises
        ],
    }
    return result, undo, "workout_session", session.id


async def run_workout_action(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> tuple[dict[str, Any], dict[str, Any], str, str]:
    if action_type == "record_workout":
        return await _record(db, user_id, payload)
    if action_type == "set_exercise_load":
        return await _set_load(db, user_id, payload)
    items = [_ShownPlan.model_validate(item) for item in payload.get("exercises") or []]
    if action_type == "create_workout":
        new = WorkoutCreate.model_validate({**payload, "exercises": []})
        new_exercises = await _made_exercises(db, user_id, items, _targets(items))
        new.exercises = [_plan_item(item) for item in items]
        out = await workouts.create_workout(db, user_id, new, is_tool=True)
        workout = await workouts.find_workout(db, user_id, out.id)
        rows = [made(workout), *new_exercises]
    else:
        workout = await workouts.find_workout(db, user_id, str(payload.get("workout_id")))
        if action_type == "delete_workout":
            rows = await _delete(db, user_id, workout)
        else:
            rows = await _change(db, user_id, workout, payload, items)
    result = {"workout_id": workout.id, "name": workout.name}
    return result, undo_rows(rows, "workout", workout.id), "workout", workout.id


def _targets(items: Sequence[_ShownPlan]) -> list[Target]:
    return [item.target or Target(sets=3, min=10) for item in items]


def _plan_item(item: _ShownPlan) -> WorkoutExerciseIn:
    assert item.exercise_id is not None
    return WorkoutExerciseIn(exercise_id=item.exercise_id, target=item.target)


async def drop_empty_session(db: AsyncSession, user_id: str, session_id: str) -> None:
    """A training whose last exercise was taken back goes too."""
    session = await db.get(WorkoutSession, session_id)
    left = select(WorkoutEntry.id).where(WorkoutEntry.session_id == session_id).limit(1)
    if session is not None and session.user_id == user_id and await db.scalar(left) is None:
        await db.delete(session)
        await db.flush()


async def _delete(db: AsyncSession, user_id: str, workout: Workout) -> list[KeptRow]:
    trainings = await db.scalars(
        select(WorkoutSession).where(WorkoutSession.workout_id == workout.id)
    )
    rows = [
        deleted(workout),
        *(deleted(row) for row in await _plan_of(db, workout.id)),
        *(changed(session, "workout_id") for session in trainings),
    ]
    await workouts.delete_workout(db, user_id, workout.id, is_tool=True)
    return rows


async def _change(
    db: AsyncSession,
    user_id: str,
    workout: Workout,
    payload: dict[str, Any],
    items: list[_ShownPlan],
) -> list[KeptRow]:
    change = new_values(payload, WorkoutUpdate)
    rows = [changed(workout, *change.model_fields_set)]
    gone = {str(item.get("exercise_id")) for item in payload.get("removed_exercises") or []}
    if items or gone:
        new_exercises = await _made_exercises(db, user_id, items, _targets(items))
        plan = await _plan_of(db, workout.id)
        targets = {row.exercise_id: workouts.target_of(row) for row in plan}
        for row in plan:
            kept = deleted(row) if row.exercise_id in gone else changed(row, *_PLAN_FIELDS)
            rows.append(kept)
        for item in items:
            assert item.exercise_id is not None
            targets[item.exercise_id] = item.target or targets.get(item.exercise_id)
        change = WorkoutUpdate.model_validate(
            {
                **change.model_dump(exclude_unset=True),
                "exercises": [
                    {"exercise_id": id_, "target": target.model_dump() if target else None}
                    for id_, target in targets.items()
                    if id_ not in gone
                ],
            }
        )
        await workouts.update_workout(db, user_id, workout.id, change, is_tool=True)
        before = {row.exercise_id for row in plan}
        rows += [
            made(row)
            for row in await _plan_of(db, workout.id)
            if row.exercise_id not in before
        ]
        return [*rows, *new_exercises]
    await workouts.update_workout(db, user_id, workout.id, change, is_tool=True)
    return rows


_PLAN_FIELDS = ("position", "target_sets", "target_min", "target_max")
