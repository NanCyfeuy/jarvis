from datetime import date
from typing import Annotated, Literal
from uuid import UUID

from pydantic import BaseModel, BeforeValidator, Field
from pydantic.functional_validators import AfterValidator

from app.schemas.finance import (
    RecurringFrequency,
    _reject_bool_input,
    _validate_calendar_date,
    _validate_non_blank,
    _validate_positive_amount,
    _validate_recurring_interval,
)

Name = Annotated[
    str, Field(max_length=120), AfterValidator(lambda v: _validate_non_blank(v, "Name"))
]
Amount = Annotated[
    float, BeforeValidator(_reject_bool_input), AfterValidator(_validate_positive_amount)
]
Interval = Annotated[
    int, BeforeValidator(_reject_bool_input), AfterValidator(_validate_recurring_interval)
]
Day = Annotated[date, AfterValidator(lambda v: _validate_calendar_date(v, "Date"))]
RemindDays = Annotated[int, BeforeValidator(_reject_bool_input), Field(ge=0, le=30)]


class SubscriptionCreate(BaseModel):
    name: Name
    amount: Amount
    frequency: RecurringFrequency = "monthly"
    interval: Interval = 1
    next_due_on: Day
    wallet_id: str | None = None
    category: str | None = Field(default=None, max_length=64)
    # Days before the date on which a reminder rings. Null for none.
    remind_days: RemindDays | None = None
    # Two requests with the same id are one subscription.
    id: UUID | None = None


class SubscriptionUpdate(BaseModel):
    name: Name | None = None
    amount: Amount | None = None
    frequency: RecurringFrequency | None = None
    interval: Interval | None = None
    next_due_on: Day | None = None
    wallet_id: str | None = None
    category: str | None = Field(default=None, max_length=64)
    remind_days: RemindDays | None = None
    # False pauses it: no date, no reminder, and it is left out of the totals.
    is_active: bool | None = None


class SubscriptionAdopt(BaseModel):
    recurring_id: str
    remind_days: RemindDays | None = None


class PeriodRef(BaseModel):
    # The date that is paid or skipped, so that a second tap does not take the next one as well.
    due_on: Day


class SubscriptionOut(BaseModel):
    id: str
    name: str
    amount: float
    currency: str
    wallet_id: str
    category: str
    frequency: RecurringFrequency
    interval: int
    next_due_on: date | None
    is_active: bool
    remind_days: int | None
    last_used_on: date | None
    created_on: date
    # Whether to ask if it is still needed.
    needs_look: bool
    per_month: float
    # Transactions in the wallets that paid for it.
    payment_count: int


class SubscriptionCandidate(BaseModel):
    """A recurring expense that can become a subscription."""

    id: str
    name: str
    amount: float
    currency: str
    frequency: RecurringFrequency
    interval: int
    next_due_on: date | None


class SubscriptionTotals(BaseModel):
    currency: str
    per_month: float
    per_year: float
    count: int


class SubscriptionListResponse(BaseModel):
    today: date
    # The next date first, paused ones last.
    items: list[SubscriptionOut]
    # The currency with the most subscriptions first.
    totals: list[SubscriptionTotals]
    candidates: list[SubscriptionCandidate]


class MarkSubscriptionPayload(BaseModel):
    subscription_id: str
    action: Literal["paid", "skipped", "used", "paused", "resumed"]
    due_on: Day | None = None
