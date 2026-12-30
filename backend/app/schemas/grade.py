import math
from datetime import date
from decimal import Decimal
from typing import Annotated, Literal

from pydantic import AfterValidator, BaseModel, Field, StringConstraints

MAX_COMPONENTS = 12


def _two_decimals(value: float) -> float:
    return round(value, 2)


def _plain_minus(value: str) -> str:
    return value.replace("\N{MINUS SIGN}", "-").replace("\N{EN DASH}", "-")


# Which letters there are is up to the scale of the user.
Letter = Annotated[
    str,
    StringConstraints(strip_whitespace=True, to_upper=True, pattern=r"^\S+$", max_length=3),
    AfterValidator(_plain_minus),
]
TwoDecimals = Annotated[float, Field(allow_inf_nan=False), AfterValidator(_two_decimals)]

Course = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=100)]
Name = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=40)]
# Some courses have no credits, and do not count.
Credits = Annotated[int, Field(ge=0, le=24)]
Score = Annotated[float, Field(ge=0, le=100, allow_inf_nan=False), AfterValidator(_two_decimals)]
Weight = Annotated[
    float, Field(ge=0.01, le=100, allow_inf_nan=False), AfterValidator(_two_decimals)
]
Average = Annotated[Decimal, Field(ge=0, le=4, decimal_places=2)]


class ScaleLetter(BaseModel):
    """A letter with what it is worth, and the lowest score that gives it."""

    letter: Letter
    points: TwoDecimals
    min_score: TwoDecimals


# The best letter first. Counts until the user stores another scale.
DEFAULT_SCALE = [
    ScaleLetter(letter=letter, points=points, min_score=min_score)
    for letter, points, min_score in (
        ("A", 4, 85),
        ("A-", 3.75, 80),
        ("B+", 3.5, 75),
        ("B", 3, 70),
        ("B-", 2.75, 65),
        ("C", 2, 50),
        ("D", 1, 40),
        ("E", 0, 0),
    )
]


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
    # Weighted by credits. Null while nothing counts. Of a course in several semesters,
    # the best letter counts, once.
    average: float | None
    credits: int
    # Credits of the courses that have no letter yet, also of those that are taken again.
    open_credits: int
    has_repeated_courses: bool
    # The latest first.
    terms: list[Term]
    # The best letter first.
    scale: list[ScaleLetter]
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


class ScaleIn(BaseModel):
    # The best letter first. Null for the usual scale.
    scale: Annotated[list[ScaleLetter], Field(max_length=20)] | None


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
