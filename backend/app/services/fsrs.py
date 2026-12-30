"""When to ask a flash card again: the FSRS-6 schedule.

Formulas and default weights are those of the reference scheduler py-fsrs, version 6
(https://github.com/open-spaced-repetition/py-fsrs, MIT licence), which describes them at
https://github.com/open-spaced-repetition/awesome-fsrs/wiki/The-Algorithm. The learning steps are
its defaults too. Two things differ:
- An interval has no random part, so that the one shown is the one that counts.
- "Hard" on a new card gives six whole minutes instead of five and a half.
"""

import math
from dataclasses import dataclass
from datetime import timedelta
from enum import IntEnum

WEIGHTS = (
    0.212,
    1.2931,
    2.3065,
    8.2956,
    6.4133,
    0.8334,
    3.0194,
    0.001,
    1.8722,
    0.1666,
    0.796,
    1.4835,
    0.0614,
    0.2629,
    1.6483,
    0.6014,
    1.8729,
    0.5425,
    0.0912,
    0.0658,
    0.1542,
)
# The chance to still know a card on the day it is asked again.
RETENTION = 0.9
MAX_DAYS = 36_500
_DECAY = -WEIGHTS[20]
_FACTOR = 0.9 ** (1 / _DECAY) - 1
_LEARNING_STEPS = (timedelta(minutes=1), timedelta(minutes=10))
_RELEARNING_STEP = timedelta(minutes=10)
_HARD_STEP = timedelta(minutes=6)


class Rating(IntEnum):
    AGAIN = 1
    HARD = 2
    GOOD = 3
    EASY = 4


@dataclass(frozen=True)
class CardMemory:
    """What the schedule knows about a card. A new card has no stability yet."""

    # The learning step that comes next. None once the card is asked in days.
    step: int | None = 0
    # The days after which the chance to know the card falls to 90 percent.
    stability: float | None = None
    # From 1 to 10.
    difficulty: float | None = None
    # Whether it learns again after it was forgotten.
    is_relearning: bool = False


def _initial_difficulty(rating: Rating) -> float:
    return WEIGHTS[4] - math.exp(WEIGHTS[5] * (rating - 1)) + 1


def _clamp_difficulty(value: float) -> float:
    return min(max(value, 1.0), 10.0)


def _next_difficulty(difficulty: float, rating: Rating) -> float:
    change = -WEIGHTS[6] * (rating - 3)
    damped = difficulty + (10.0 - difficulty) * change / 9.0
    return _clamp_difficulty(
        WEIGHTS[7] * _initial_difficulty(Rating.EASY) + (1 - WEIGHTS[7]) * damped
    )


def _same_day_stability(stability: float, rating: Rating) -> float:
    growth = math.exp(WEIGHTS[17] * (rating - 3 + WEIGHTS[18])) * stability ** -WEIGHTS[19]
    return stability * (growth if rating == Rating.AGAIN else max(growth, 1.0))


def _later_stability(memory: CardMemory, rating: Rating, days: int) -> float:
    assert memory.stability is not None and memory.difficulty is not None
    stability, difficulty = memory.stability, memory.difficulty
    known = (1 + _FACTOR * days / stability) ** _DECAY
    if rating == Rating.AGAIN:
        return min(
            WEIGHTS[11]
            * difficulty ** -WEIGHTS[12]
            * ((stability + 1) ** WEIGHTS[13] - 1)
            * math.exp((1 - known) * WEIGHTS[14]),
            stability / math.exp(WEIGHTS[17] * WEIGHTS[18]),
        )
    return stability * (
        1
        + math.exp(WEIGHTS[8])
        * (11 - difficulty)
        * stability ** -WEIGHTS[9]
        * (math.exp((1 - known) * WEIGHTS[10]) - 1)
        * (WEIGHTS[15] if rating == Rating.HARD else 1)
        * (WEIGHTS[16] if rating == Rating.EASY else 1)
    )


def _days(stability: float) -> timedelta:
    days = round(stability / _FACTOR * (RETENTION ** (1 / _DECAY) - 1))
    return timedelta(days=min(max(days, 1), MAX_DAYS))


def review(memory: CardMemory, rating: Rating, days: int) -> tuple[CardMemory, timedelta]:
    """The memory after an answer, and the time until the card is asked again.

    days are the ones since the last answer, which matter from the second one on.
    """
    if memory.stability is None or memory.difficulty is None:
        stability = WEIGHTS[rating - 1]
        difficulty = _clamp_difficulty(_initial_difficulty(rating))
    else:
        stability = (
            _same_day_stability(memory.stability, rating)
            if days < 1
            else _later_stability(memory, rating, days)
        )
        difficulty = _next_difficulty(memory.difficulty, rating)
    stability = max(stability, 0.001)

    def learn(step: int, interval: timedelta, *, again: bool) -> tuple[CardMemory, timedelta]:
        return CardMemory(step, stability, difficulty, again), interval

    if memory.step is None:
        if rating == Rating.AGAIN:
            return learn(0, _RELEARNING_STEP, again=True)
    elif rating == Rating.AGAIN:
        first = _RELEARNING_STEP if memory.is_relearning else _LEARNING_STEPS[0]
        return learn(0, first, again=memory.is_relearning)
    elif rating == Rating.HARD:
        if memory.is_relearning:
            # One and a half times the only step.
            return learn(memory.step, _RELEARNING_STEP * 1.5, again=True)
        interval = _HARD_STEP if memory.step == 0 else _LEARNING_STEPS[memory.step]
        return learn(memory.step, interval, again=False)
    elif rating == Rating.GOOD and not memory.is_relearning and memory.step == 0:
        return learn(1, _LEARNING_STEPS[1], again=False)
    return CardMemory(None, stability, difficulty), _days(stability)
