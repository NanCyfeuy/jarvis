from datetime import date
from typing import Annotated, Literal

from pydantic import BaseModel, BeforeValidator, Field
from pydantic.functional_validators import AfterValidator

from app.schemas.class_schedule import _check_time
from app.schemas.finance import _reject_bool_input
from app.schemas.journal import Day

MAX_GLASSES = 99

ClockTime = Annotated[str, AfterValidator(_check_time)]
Kilograms = Annotated[
    float,
    BeforeValidator(_reject_bool_input),
    Field(ge=20, le=500),
    AfterValidator(lambda value: round(value, 2)),
]


class SleepWrite(BaseModel):
    start: ClockTime
    end: ClockTime


class SleepOut(BaseModel):
    # The day on which the user woke up.
    day: date
    start: str
    end: str
    minutes: int


class WaterChange(BaseModel):
    # Glasses that are added, or taken off with a minus.
    change: Annotated[
        int, BeforeValidator(_reject_bool_input), Field(ge=-MAX_GLASSES, le=MAX_GLASSES)
    ] = 1
    day: Day | None = None


class WaterOut(BaseModel):
    day: date
    glasses: int
    goal: int


class WeightWrite(BaseModel):
    kg: Kilograms


class WeightOut(BaseModel):
    day: date
    kg: float


class WeightChange(BaseModel):
    """The latest weight against the one of about a month before it."""

    since: date
    kg: float


class HealthSettingsUpdate(BaseModel):
    water_goal: Annotated[int | None, BeforeValidator(_reject_bool_input), Field(ge=1, le=30)] = (
        None
    )
    weight_target: Kilograms | None = None


class HealthOut(BaseModel):
    today: date
    # The nights of the last 30 days, the latest first.
    sleep: list[SleepOut]
    water: WaterOut
    # The weights of the last 365 days, the latest first.
    weights: list[WeightOut]
    weight_change: WeightChange | None
    weight_target: float | None


class HealthHit(BaseModel):
    kind: Literal["sleep", "water", "weight"]
    day: date
    # Minutes, glasses or kilograms.
    value: float


class LogWaterPayload(BaseModel):
    glasses: Annotated[int, BeforeValidator(_reject_bool_input), Field(ge=1, le=MAX_GLASSES)] = 1


class LogSleepPayload(SleepWrite):
    day: Day | None = None


class LogWeightPayload(WeightWrite):
    day: Day | None = None
