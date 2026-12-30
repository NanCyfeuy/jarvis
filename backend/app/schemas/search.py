from pydantic import BaseModel

from app.schemas.class_schedule import ClassOut
from app.schemas.finance import TransactionOut
from app.schemas.note import NoteSummary
from app.schemas.task import TaskOut


class SearchGroup[T](BaseModel):
    items: list[T]
    # All that were found, also those that are not among the items.
    total: int


class HabitHit(BaseModel):
    id: str
    name: str
    icon: str
    weekdays: list[int]


class TransactionHit(TransactionOut):
    wallet_name: str


class SearchResponse(BaseModel):
    tasks: SearchGroup[TaskOut]
    notes: SearchGroup[NoteSummary]
    classes: SearchGroup[ClassOut]
    transactions: SearchGroup[TransactionHit]
    habits: SearchGroup[HabitHit]
