from datetime import date, datetime
from typing import Annotated, Literal
from uuid import UUID

from pydantic import BaseModel, BeforeValidator, Field, model_validator
from pydantic.functional_validators import AfterValidator

from app.schemas.finance import (
    _reject_bool_input,
    _validate_calendar_date,
    _validate_non_blank,
    _validate_non_negative_amount,
    _validate_positive_amount,
)

Direction = Literal["lent", "borrowed"]
Amount = Annotated[
    float, BeforeValidator(_reject_bool_input), AfterValidator(_validate_positive_amount)
]
PartOfBill = Annotated[
    float, BeforeValidator(_reject_bool_input), AfterValidator(_validate_non_negative_amount)
]
Day = Annotated[date, AfterValidator(lambda v: _validate_calendar_date(v, "Date"))]
Person = Annotated[
    str, Field(max_length=100), AfterValidator(lambda v: _validate_non_blank(v, "Name"))
]
Note = Annotated[str, Field(max_length=500), AfterValidator(lambda v: v.strip())]

MAX_PEOPLE = 50


class DebtCreate(BaseModel):
    person: Person
    direction: Direction
    amount: Amount
    note: Note | None = None
    # Today without one.
    occurred_on: Day | None = None
    promised_on: Day | None = None
    # The wallet in which the money moves. Without one only the debt is written down.
    wallet_id: str | None = None
    # Two requests with the same id are one debt.
    id: UUID | None = None


class DebtUpdate(BaseModel):
    person: Person | None = None
    amount: Amount | None = None
    note: Note | None = None
    occurred_on: Day | None = None
    promised_on: Day | None = None


class PaymentCreate(BaseModel):
    # Everything that is left without one.
    amount: Amount | None = None
    paid_on: Day | None = None
    wallet_id: str | None = None
    # Two requests with the same id are one payment.
    id: UUID | None = None


class BillShare(BaseModel):
    person: Person
    # Only when the parts are not equal.
    amount: Amount | None = None


class BillCreate(BaseModel):
    title: Annotated[
        str, Field(max_length=120), AfterValidator(lambda v: _validate_non_blank(v, "Title"))
    ]
    total: Amount
    # The other people. The user, who paid, is not among them.
    shares: list[BillShare] = Field(min_length=1, max_length=MAX_PEOPLE)
    # The part of the user, when the parts are not equal.
    own_amount: PartOfBill | None = None
    occurred_on: Day | None = None
    wallet_id: str | None = None
    # Two requests with the same id are one bill.
    id: UUID | None = None

    @model_validator(mode="after")
    def validate_parts(self) -> "BillCreate":
        given = [share.amount is not None for share in self.shares]
        given.append(self.own_amount is not None)
        if any(given) and not all(given):
            raise ValueError("Give the amount of everybody, own_amount included, or of nobody")
        return self


class PaymentOut(BaseModel):
    id: str
    amount: float
    paid_on: date
    transaction_id: str | None


class DebtOut(BaseModel):
    id: str
    person: str
    direction: Direction
    amount: float
    paid: float
    remaining: float
    currency: str
    note: str | None
    occurred_on: date
    promised_on: date | None
    bill_id: str | None
    transaction_id: str | None
    payments: list[PaymentOut]
    created_at: datetime


class BillOut(BaseModel):
    id: str
    title: str
    total: float
    own_amount: float
    currency: str
    occurred_on: date
    transaction_id: str | None
    created_at: datetime


class DebtTotals(BaseModel):
    currency: str
    # What is still to come back to the user, and what the user still has to give back.
    lent: float
    borrowed: float


class DebtListResponse(BaseModel):
    today: date
    # Open ones first, those with the nearest promised day at the top; then the settled ones.
    items: list[DebtOut]
    bills: list[BillOut]
    # The currency with the most open debts first.
    totals: list[DebtTotals]


class BillWithShares(BillOut):
    shares: list[DebtOut]


class RecordPaymentPayload(BaseModel):
    debt_id: str
    amount: Amount | None = None
    paid_on: Day | None = None
    wallet_id: str | None = None


class DeleteDebtPayload(BaseModel):
    debt_id: str
    delete_transactions: bool | None = None
