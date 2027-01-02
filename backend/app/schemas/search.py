from pydantic import BaseModel

from app.schemas.card import CardOut, DeckOut
from app.schemas.class_schedule import ClassOut
from app.schemas.debt import DebtOut
from app.schemas.event import EventOut
from app.schemas.finance import TransactionOut
from app.schemas.grade import Letter
from app.schemas.health import HealthHit
from app.schemas.journal import JournalHit
from app.schemas.note import NoteSummary
from app.schemas.subscription import SubscriptionOut
from app.schemas.task import TaskOut


class SearchGroup[T](BaseModel):
    items: list[T]
    # All that were found, also those that are not among the items.
    total: int


class HabitHit(BaseModel):
    id: str
    name: str
    icon: str
    color: str | None
    weekdays: list[int]


class GradeHit(BaseModel):
    id: str
    course: str
    # Null for a course without a semester, or without a letter.
    semester: str | None
    letter: Letter | None


class TransactionHit(TransactionOut):
    wallet_name: str


class CardHit(CardOut):
    # The name of its deck.
    deck: str
    # The part of the answer around the words.
    preview: str


class SearchResponse(BaseModel):
    tasks: SearchGroup[TaskOut]
    notes: SearchGroup[NoteSummary]
    events: SearchGroup[EventOut]
    classes: SearchGroup[ClassOut]
    grades: SearchGroup[GradeHit]
    transactions: SearchGroup[TransactionHit]
    habits: SearchGroup[HabitHit]
    debts: SearchGroup[DebtOut]
    subscriptions: SearchGroup[SubscriptionOut]
    journal: SearchGroup[JournalHit]
    health: SearchGroup[HealthHit]
    decks: SearchGroup[DeckOut]
    cards: SearchGroup[CardHit]
