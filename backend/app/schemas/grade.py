import math
from datetime import date
from decimal import Decimal
from typing import Annotated, Literal

from pydantic import AfterValidator, BaseModel, Field, StringConstraints

Letter = Literal["A", "B+", "B", "C+", "C", "D", "E"]

POINTS: dict[str, Decimal] = {
    "A": Decimal("4"),
    "B+": Decimal("3.5"),
    "B": Decimal("3"),
    "C+": Decimal("2.5"),
    "C": Decimal("2"),
    "D": Decimal("1"),
    "E": Decimal("0"),
}
DEFAULT_LIMITS: dict[str, float] = {"A": 85, "B+": 80, "B": 70, "C+": 65, "C": 55, "D": 40}
MAX_COMPONENTS = 12


def _check_limits(value: dict[str, float]) -> dict[str, float]:
    if set(value) != set(DEFAULT_LIMITS):
        raise ValueError(f"limits must have exactly the letters {', '.join(DEFAULT_LIMITS)}")
    scores = [value[letter] for letter in DEFAULT_LIMITS]
    if not all(0 < score <= 100 for score in scores):
        raise ValueError("Each limit must be above 0 and at most 100")
    if any(higher <= lower for higher, lower in zip(scores, scores[1:], strict=False)):
        raise ValueError("Each limit must be lower than the one of the letter above it")
    return dict(zip(DEFAULT_LIMITS, scores, strict=True))


def _two_decimals(value: float) -> float:
    return round(value, 2)


Course = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=100)]
Name = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=40)]
# Some courses have no credits, and do not count.
Credits = Annotated[int, Field(ge=0, le=24)]
Score = Annotated[float, Field(ge=0, le=100, allow_inf_nan=False), AfterValidator(_two_decimals)]
Weight = Annotated[
    float, Field(ge=0.01, le=100, allow_inf_nan=False), AfterValidator(_two_decimals)
]
Average = Annotated[Decimal, Field(ge=0, le=4, decimal_places=2)]


class Component(BaseModel):
    """A part of the grade of a course, such as an exam."""

    name: Name
    # In percent of the whole grade.
    weight: Weight
    # Null while it is unknown.
    score: Score | None = None


def _check_weights(value: list[Component]) -> list[Component]:
    total = math.fsum(item.weight for item in value)
    if value and abs(total - 100) > 0.001:
        raise ValueError(f"The weights add up to {total:g}, not to 100")
    return value


# Empty while the user has entered none.
Components = Annotated[
    list[Component], Field(max_length=MAX_COMPONENTS), AfterValidator(_check_weights)
]


class GradeCreate(BaseModel):
    course: Course
    credits: Credits
    semester_id: str | None = Field(default=None, max_length=36)
    # Null while the course has no grade yet.
    letter: Letter | None = None
    target_letter: Letter | None = None
    components: Components = Field(default_factory=list)


class GradeUpdate(BaseModel):
    course: Course | None = None
    credits: Credits | None = None
    semester_id: str | None = Field(default=None, max_length=36)
    letter: Letter | None = None
    target_letter: Letter | None = None
    components: Components | None = None


class NeededScore(BaseModel):
    """What the open components need, on average, for a letter."""

    letter: Letter
    state: Literal["possible", "unreachable", "safe"]
    # Rounded up to one decimal place.
    score: float


class GradeOut(BaseModel):
    id: str
    semester_id: str | None
    course: str
    credits: int
    letter: Letter | None
    points: float | None
    target_letter: Letter | None
    components: list[Component]
    # The weighted average of the known components, and null without one.
    known_average: float | None
    # The best letter first. Empty when nothing is open.
    needed: list[NeededScore]
    # The whole score and its letter once every component is known.
    final_score: float | None
    final_letter: Letter | None


class Term(BaseModel):
    """A semester with its courses, or an earlier one with only its average."""

    # Neither id: the courses without a semester.
    semester_id: str | None
    earlier_id: str | None
    # Null for an earlier semester, which has a number instead.
    name: str | None
    number: int | None
    start_day: date | None
    # Null while no course with credits has a letter.
    average: float | None
    # Those that count for the average.
    credits: int
    grades: list[GradeOut]


class GradeTarget(BaseModel):
    average: float
    # In how many coming credits, and whether these are the courses without a letter.
    credits: int
    follows_open_courses: bool
    state: Literal["possible", "unreachable", "safe", "reached", "no_credits"]
    # The average that these credits need, rounded up. Null without coming credits.
    needed: float | None


class GradesOut(BaseModel):
    # Weighted by credits. Null while nothing counts.
    average: float | None
    credits: int
    # Credits of the courses that have no letter yet.
    open_credits: int
    # The latest first.
    terms: list[Term]
    limits: dict[str, float]
    target: GradeTarget | None


class EarlierSemesterFields(BaseModel):
    number: int = Field(ge=1, le=20)
    average: Average
    credits: int = Field(ge=1, le=60)


class EarlierSemesterOut(BaseModel):
    id: str
    number: int
    average: float
    credits: int


class LimitsIn(BaseModel):
    # Null for the usual limits.
    limits: Annotated[dict[str, float], AfterValidator(_check_limits)] | None


class TargetIn(BaseModel):
    average: Annotated[Average, Field(gt=0)]
    # Null for the courses that have no letter yet.
    credits: int | None = Field(default=None, ge=1, le=200)


class SetGradePayload(BaseModel):
    """What the assistant stores: the letter of a course, found by its name."""

    course: Course
    letter: Letter
    # Needed for a course that is not entered yet.
    credits: Credits | None = None
    # Name of the semester. Left out, it is the present one, or that of an open course.
    semester: str | None = Field(default=None, max_length=60)
