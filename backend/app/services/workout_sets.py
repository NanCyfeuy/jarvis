"""The results of a training set by set, and the records that follow from them.

Entries from before there were results per set, or from a client that does not send them, only
have `sets` and `amount`. Everything reads them through `sets_of`.
"""

from collections.abc import Sequence
from datetime import date

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.workout import Exercise, WorkoutEntry, WorkoutSession
from app.schemas.workout import Best, EntryIn, EntryOut, ExerciseResult, SetResult


def sets_of(entry: WorkoutEntry) -> list[SetResult]:
    if entry.set_results:
        return [SetResult.model_validate(item) for item in entry.set_results]
    return [SetResult(amount=entry.amount) for _ in range(entry.sets)]


def result_of(entry: WorkoutEntry, session: WorkoutSession) -> ExerciseResult:
    return ExerciseResult(
        day=session.day,
        workout_name=session.workout_name,
        unit=entry.unit,
        per_side=entry.per_side,
        sets=entry.sets,
        amount=entry.amount,
        note=entry.note,
        set_results=sets_of(entry),
    )


def stored_sets(item: EntryIn) -> list[dict[str, int | None]] | None:
    if item.set_results is None:
        return None
    return [result.model_dump() for result in item.set_results]


def keep_sets(items: Sequence[EntryIn], stored: Sequence[WorkoutEntry]) -> None:
    """Give entries of a client that does not know results per set what is stored of them."""
    left = [entry for entry in stored if entry.set_results]
    for item in items:
        if "set_results" in item.model_fields_set:
            continue
        same = [
            entry
            for entry in left
            if (
                entry.exercise_id == item.exercise_id
                if item.exercise_id
                else entry.exercise_id is None and entry.name == item.name
            )
        ]
        if not same:
            continue
        shown = (item.sets, item.amount)
        old = next((entry for entry in same if (entry.sets, entry.amount) == shown), same[0])
        left.remove(old)
        before = sets_of(old)
        if (old.sets, old.amount) == shown:
            item.set_results = before
        else:
            # The numbers were changed; the loads stay where they were.
            loads = [result.load_g for result in before]
            item.set_results = [
                SetResult(amount=item.amount, load_g=loads[min(place, len(loads) - 1)])
                for place in range(item.sets or 0)
            ]


def _score(load: str, result: SetResult) -> tuple[int, int] | None:
    """What decides between two sets, or None for one that does not count."""
    if load == "body":
        return (0, result.amount)
    if load == "weight" and result.load_g is None:
        return None
    return (result.load_g or 0, result.amount)


class _Record:
    def __init__(self) -> None:
        self.score: tuple[int, int] | None = None
        self.best: Best | None = None

    def take(self, load: str, results: Sequence[SetResult], day: date) -> int | None:
        """Count these sets, and say which of them is now the best, if it is a new one."""
        found = None
        for place, result in enumerate(results):
            score = _score(load, result)
            if score is None or (self.score is not None and score <= self.score):
                continue
            found = place
            self.score = score
            load_g = None if load == "body" else result.load_g
            self.best = Best(amount=result.amount, load_g=load_g, day=day)
        return found


async def _history(
    db: AsyncSession, user_id: str, ids: set[str] | None
) -> list[tuple[WorkoutEntry, WorkoutSession, str, str]]:
    """What was done of the exercises, oldest first, with their present load and unit."""
    query = (
        select(WorkoutEntry, WorkoutSession, Exercise.load, Exercise.unit)
        .join(WorkoutSession, WorkoutSession.id == WorkoutEntry.session_id)
        .join(Exercise, Exercise.id == WorkoutEntry.exercise_id)
        .where(WorkoutSession.user_id == user_id)
        .order_by(
            WorkoutSession.day,
            WorkoutSession.created_at,
            WorkoutSession.id,
            WorkoutEntry.position,
        )
    )
    if ids is not None:
        query = query.where(WorkoutEntry.exercise_id.in_(ids))
    return [tuple(row) for row in await db.execute(query)]


async def bests(
    db: AsyncSession, user_id: str, exercise_id: str | None = None
) -> dict[str, Best]:
    records: dict[str, _Record] = {}
    ids = {exercise_id} if exercise_id else None
    for entry, session, load, unit in await _history(db, user_id, ids):
        # Numbers from before the unit was changed cannot be compared.
        if entry.unit == unit:
            record = records.setdefault(entry.exercise_id, _Record())
            record.take(load, sets_of(entry), session.day)
    return {key: record.best for key, record in records.items() if record.best}


async def compare(db: AsyncSession, user_id: str, entries: dict[str, EntryOut]) -> None:
    """Set records and the last time of these entries, by their ID, from what came before."""
    ids = {entry.exercise_id for entry in entries.values() if entry.exercise_id}
    if not ids:
        return
    records: dict[str, _Record] = {}
    # The last result of each exercise, and the training it is from.
    last: dict[str, tuple[str, ExerciseResult]] = {}
    earlier: dict[str, ExerciseResult | None] = {}
    current: dict[str, str] = {}
    for entry, session, load, unit in await _history(db, user_id, ids):
        key = entry.exercise_id
        if current.get(key) != session.id:
            current[key] = session.id
            earlier[key] = last[key][1] if key in last else None
        record = records.setdefault(key, _Record())
        before = record.best
        found = record.take(load, sets_of(entry), session.day) if entry.unit == unit else None
        shown = entries.get(entry.id)
        if shown is not None:
            shown.best_before = before
            shown.record_set = found if before is not None else None
            shown.previous = earlier[key]
        last[key] = (session.id, result_of(entry, session))
