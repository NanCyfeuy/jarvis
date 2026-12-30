import re
from datetime import date, datetime
from typing import Annotated, Literal

from pydantic import AfterValidator, BaseModel, ConfigDict, Field, StringConstraints

_HHMM_RE = re.compile(r"^([01]\d|2[0-3]):[0-5]\d$")
MAX_CARDS_AT_ONCE = 50


def _check_time(value: str) -> str:
    if not _HHMM_RE.fullmatch(value):
        raise ValueError("remind_time must match HH:MM (00:00-23:59)")
    return value


Name = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=100)]
Course = Annotated[
    str | None,
    Field(max_length=100),
    AfterValidator(lambda value: (value or "").strip() or None),
]
Side = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=4_000)]
CardRating = Literal["again", "hard", "good", "easy"]


class CardText(BaseModel):
    question: Side
    answer: Side


class DeckCreate(BaseModel):
    name: Name
    course: Course = None


class DeckUpdate(BaseModel):
    name: Name | None = None
    course: Course = None


class DeckOut(BaseModel):
    id: str
    name: str
    course: str | None
    cards: int
    # Cards to ask today, new ones too.
    due: int


class DueDay(BaseModel):
    day: date
    # Cards that wait on this day if none is answered before.
    due: int


class CardOverview(BaseModel):
    today: date
    # Name of the zone in which days and the reminder are meant.
    timezone: str
    # HH:MM, or null without a reminder.
    remind_time: str | None
    due: int
    # Today and the days after it, for the reminder.
    days: list[DueDay]
    items: list[DeckOut]


class CardOut(CardText):
    model_config = ConfigDict(from_attributes=True)

    id: str
    deck_id: str
    note_id: str | None
    due_at: datetime
    reviews: int


class DeckCards(BaseModel):
    deck: DeckOut
    items: list[CardOut]


class CardsCreate(BaseModel):
    """Cards are stored together or not at all."""

    items: list[CardText] = Field(min_length=1, max_length=MAX_CARDS_AT_ONCE)
    note_id: str | None = Field(default=None, max_length=36)


class CardUpdate(BaseModel):
    question: Side | None = None
    answer: Side | None = None


class Answer(BaseModel):
    """What an answer does. One of the two is set."""

    rating: CardRating
    minutes: int | None = None
    days: int | None = None


class ReviewCard(CardOut):
    # The name of the note it was made from.
    note: str | None
    # One for each rating, from "again" to "easy".
    answers: list[Answer]


class ReviewOut(BaseModel):
    # When the answers were computed. It goes back with the answer.
    asked_at: datetime
    # All cards to ask today. The first of them are in items.
    due: int
    items: list[ReviewCard]


class AnswerCard(BaseModel):
    rating: CardRating
    asked_at: datetime
    # As the card came, so that an answer that is sent twice counts once.
    reviews: int = Field(ge=0)


class CardSettingsUpdate(BaseModel):
    remind_time: Annotated[str, AfterValidator(_check_time)] | None


class SuggestedCards(BaseModel):
    """Cards made by the AI model. Nothing is stored yet."""

    items: list[CardText]
    provider: str
    model_name: str


class AddCardsPayload(BaseModel):
    """The deck is the one with this name; without one it is made."""

    deck: Name
    course: Course = None
    cards: list[CardText] = Field(min_length=1, max_length=MAX_CARDS_AT_ONCE)
    note_id: str | None = Field(default=None, max_length=36)
