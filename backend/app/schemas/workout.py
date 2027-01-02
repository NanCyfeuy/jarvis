from datetime import date
from typing import Annotated, Literal, Self

from pydantic import AfterValidator, BaseModel, Field, StringConstraints, model_validator

from app.schemas.habit import _check_time

Unit = Literal["reps", "seconds"]
Load = Literal["body", "weight", "added"]
Muscle = Literal["chest", "back", "shoulders", "arms", "core", "legs", "full_body"]

MAX_EXERCISES = 50


def _unique[T](values: list[T]) -> list[T]:
    return list(dict.fromkeys(values))


def _check_weekdays(value: list[int]) -> list[int]:
    if any(day < 1 or day > 7 for day in value):
        raise ValueError("weekdays must be from 1 (Monday) to 7 (Sunday)")
    return sorted(set(value))


def _none_if_blank[T](value: T) -> T | None:
    return value or None


WorkoutName = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=60)]
ExerciseName = Annotated[
    str, StringConstraints(strip_whitespace=True, min_length=1, max_length=100)
]
Note = Annotated[
    Annotated[str, StringConstraints(strip_whitespace=True, max_length=1000)] | None,
    AfterValidator(_none_if_blank),
]
EntryNote = Annotated[
    Annotated[str, StringConstraints(strip_whitespace=True, max_length=500)] | None,
    AfterValidator(_none_if_blank),
]
# May be empty: a workout without a fixed day.
Weekdays = Annotated[list[int], AfterValidator(_check_weekdays)]
RemindTime = Annotated[str | None, AfterValidator(_check_time)]
Muscles = Annotated[list[Muscle], AfterValidator(_unique)]
Sets = Annotated[int, Field(ge=1, le=50)]
# Repetitions or seconds.
Amount = Annotated[int, Field(ge=1, le=3600)]
# Seconds of rest after a set. 0 is none, and null is the usual rest of the app.
RestSeconds = Annotated[int, Field(ge=0, le=900)]


MAX_MOVES = 12


class Move(BaseModel):
    """A timed movement of a warm-up or cool-down."""

    name: ExerciseName
    seconds: int = Field(ge=5, le=600)
    per_side: bool = False
    note: EntryNote = None


# Empty is none.
Moves = Annotated[list[Move], Field(max_length=MAX_MOVES), AfterValidator(_none_if_blank)]


# Whole grams, in steps of half a kilo.
LoadGrams = Annotated[int, Field(ge=0, le=500_000, multiple_of=500)]
# From the first set of a training to saving it.
DurationSeconds = Annotated[int, Field(ge=0, le=86_400)]


class SetResult(BaseModel):
    amount: Amount
    load_g: LoadGrams | None = None


class Best(SetResult):
    """The record of an exercise, and the day it was first reached."""

    day: date


class Target(BaseModel):
    """Such as 3 sets of 8 to 12."""

    sets: Sets
    min: Amount
    max: Amount | None = None

    @model_validator(mode="after")
    def check_range(self) -> Self:
        if self.max is not None and self.max < self.min:
            raise ValueError("max must not be smaller than min")
        return self


class ExerciseCreate(BaseModel):
    name: ExerciseName
    muscles: Muscles = Field(default_factory=list)
    unit: Unit = "reps"
    load: Load = "body"
    per_side: bool = False
    target: Target
    note: Note = None
    rest_seconds: RestSeconds | None = None


class ExerciseUpdate(BaseModel):
    name: ExerciseName | None = None
    muscles: Muscles | None = None
    unit: Unit | None = None
    load: Load | None = None
    per_side: bool | None = None
    target: Target | None = None
    note: Note = None
    rest_seconds: RestSeconds | None = None


class ExerciseResult(BaseModel):
    """What was done of an exercise on a day."""

    day: date
    workout_name: str
    unit: Unit
    per_side: bool
    sets: int
    amount: int
    note: str | None
    set_results: list[SetResult]


class ExerciseOut(BaseModel):
    id: str
    name: str
    muscles: list[Muscle]
    unit: Unit
    load: Load
    per_side: bool
    target: Target
    note: str | None
    rest_seconds: int | None
    last_result: ExerciseResult | None
    best: Best | None


class ExerciseListResponse(BaseModel):
    items: list[ExerciseOut]


class ExerciseResultsResponse(BaseModel):
    # Newest first.
    items: list[ExerciseResult]


class WorkoutExerciseIn(BaseModel):
    exercise_id: str
    # Replaces the target of the exercise in this workout.
    target: Target | None = None


class WorkoutExerciseOut(WorkoutExerciseIn):
    pass


def _check_exercises(value: list[WorkoutExerciseIn]) -> list[WorkoutExerciseIn]:
    if len({item.exercise_id for item in value}) != len(value):
        raise ValueError("An exercise can be in a workout only once")
    return value


# In the order of the training.
WorkoutExercises = Annotated[
    list[WorkoutExerciseIn], Field(max_length=MAX_EXERCISES), AfterValidator(_check_exercises)
]


class WorkoutCreate(BaseModel):
    name: WorkoutName
    weekdays: Weekdays = Field(default_factory=list)
    remind_time: RemindTime = None
    exercises: WorkoutExercises = Field(default_factory=list)
    warm_up: Moves | None = None
    cool_down: Moves | None = None


class WorkoutUpdate(BaseModel):
    name: WorkoutName | None = None
    weekdays: Weekdays | None = None
    remind_time: RemindTime = None
    exercises: WorkoutExercises | None = None
    # Left out keeps them, null or empty takes them away.
    warm_up: Moves | None = None
    cool_down: Moves | None = None


class WorkoutOut(BaseModel):
    id: str
    name: str
    weekdays: list[int]
    remind_time: str | None
    exercises: list[WorkoutExerciseOut]
    warm_up: list[Move] | None
    cool_down: list[Move] | None


class WorkoutListResponse(BaseModel):
    today: date
    # Name of the zone in which days and reminder times are meant.
    timezone: str
    items: list[WorkoutOut]


class WorkoutOrder(BaseModel):
    # Workouts that are left out come last.
    ids: list[str] = Field(max_length=500)


class PlanExercise(BaseModel):
    # Position in the exercises of the plan.
    exercise: int = Field(ge=0)
    target: Target | None = None


class PlanWorkout(BaseModel):
    name: WorkoutName
    weekdays: Weekdays = Field(default_factory=list)
    exercises: list[PlanExercise] = Field(max_length=MAX_EXERCISES)
    warm_up: Moves | None = None
    cool_down: Moves | None = None


class WorkoutPlan(BaseModel):
    """Several workouts that share exercises, added in one step."""

    exercises: list[ExerciseCreate] = Field(max_length=200)
    workouts: list[PlanWorkout] = Field(min_length=1, max_length=20)

    @model_validator(mode="after")
    def check_positions(self) -> Self:
        for workout in self.workouts:
            positions = [item.exercise for item in workout.exercises]
            if any(position >= len(self.exercises) for position in positions):
                raise ValueError("A workout uses an exercise that the plan does not have")
            if len(set(positions)) != len(positions):
                raise ValueError("An exercise can be in a workout only once")
        return self


class EntryIn(BaseModel):
    exercise_id: str | None = None
    # For an exercise that was deleted. Otherwise the exercise tells them.
    name: ExerciseName | None = None
    unit: Unit = "reps"
    per_side: bool = False
    # With set_results these two follow from them.
    sets: Sets | None = None
    amount: Amount | None = None
    set_results: Annotated[list[SetResult], Field(min_length=1, max_length=50)] | None = None
    note: EntryNote = None

    @model_validator(mode="after")
    def check_name(self) -> Self:
        if self.exercise_id is None and self.name is None:
            raise ValueError("An entry needs an exercise_id or a name")
        return self

    @model_validator(mode="after")
    def check_results(self) -> Self:
        if self.set_results is not None:
            self.sets = len(self.set_results)
            self.amount = min(item.amount for item in self.set_results)
        elif self.sets is None or self.amount is None:
            raise ValueError("An entry needs set_results, or sets and amount")
        return self


class SessionSave(BaseModel):
    workout_id: str
    day: date
    # The day of this session before, when it is moved to another one.
    moved_from: date | None = None
    note: Note = None
    # Left out, the stored one stays.
    duration_seconds: DurationSeconds | None = None
    entries: list[EntryIn] = Field(min_length=1, max_length=MAX_EXERCISES * 2)
    # Left out keeps what was stored.
    warm_up_done: bool | None = None
    cool_down_done: bool | None = None


class EntryOut(BaseModel):
    exercise_id: str | None
    name: str
    unit: Unit
    per_side: bool
    sets: int
    amount: int
    note: str | None
    set_results: list[SetResult]
    # The set that beats all trainings before this one.
    record_set: int | None = None
    best_before: Best | None = None
    previous: ExerciseResult | None = None


class SessionOut(BaseModel):
    id: str
    # Null once the workout was deleted.
    workout_id: str | None
    workout_name: str
    day: date
    note: str | None
    duration_seconds: int | None
    entries: list[EntryOut]
    warm_up_done: bool
    cool_down_done: bool


class SessionListResponse(BaseModel):
    # Newest first.
    items: list[SessionOut]
    total: int
