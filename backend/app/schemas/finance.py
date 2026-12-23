import math
from datetime import datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

TransactionType = Literal["expense", "income"]
GoalStatus = Literal["active", "completed", "paused"]


def _reject_bool_input(value: object) -> object:
    if isinstance(value, bool):
        raise ValueError("Amount must be a number, not a boolean")
    return value


def _validate_positive_amount(value: float) -> float:
    if isinstance(value, bool) or not math.isfinite(value) or value <= 0:
        raise ValueError("Amount must be a finite number greater than 0")
    rounded = round(float(value), 2)
    if rounded <= 0:
        raise ValueError("Amount must be greater than 0 after rounding to 2 decimals")
    return rounded


def _validate_non_negative_amount(value: float) -> float:
    if isinstance(value, bool) or not math.isfinite(value) or value < 0:
        raise ValueError("Amount must be a finite number >= 0")
    return round(float(value), 2)


def _validate_finite_amount(value: float) -> float:
    if isinstance(value, bool) or not math.isfinite(value):
        raise ValueError("Amount must be a finite number")
    return round(float(value), 2)


def _validate_currency(value: str) -> str:
    cleaned = value.strip().upper()
    if not cleaned:
        raise ValueError("Currency must not be empty or whitespace")
    if len(cleaned) > 8:
        raise ValueError("Currency must be at most 8 characters")
    return cleaned


def _validate_non_blank(value: str, field_label: str) -> str:
    cleaned = value.strip()
    if not cleaned:
        raise ValueError(f"{field_label} must not be empty or whitespace")
    return cleaned


class TransactionCreate(BaseModel):
    tx_type: TransactionType
    amount: float
    currency: str = Field(default="IDR", max_length=8)
    category: str | None = Field(default=None, max_length=64)
    description: str = Field(..., max_length=500)
    occurred_at: datetime | None = None
    notes: str | None = None

    @field_validator("amount", mode="before")
    @classmethod
    def reject_bool_amount(cls, v: object) -> object:
        return _reject_bool_input(v)

    @field_validator("amount")
    @classmethod
    def validate_amount(cls, v: float) -> float:
        return _validate_positive_amount(v)

    @field_validator("currency")
    @classmethod
    def validate_currency(cls, v: str) -> str:
        return _validate_currency(v)

    @field_validator("category")
    @classmethod
    def validate_category(cls, v: str | None) -> str | None:
        if v is None:
            return None
        cleaned = v.strip().lower()
        return cleaned or None

    @field_validator("description")
    @classmethod
    def validate_description(cls, v: str) -> str:
        return _validate_non_blank(v, "Description")


class TransactionUpdate(BaseModel):
    tx_type: TransactionType | None = None
    amount: float | None = None
    currency: str | None = Field(default=None, max_length=8)
    category: str | None = Field(default=None, max_length=64)
    description: str | None = Field(default=None, max_length=500)
    occurred_at: datetime | None = None
    notes: str | None = None

    @field_validator("amount", mode="before")
    @classmethod
    def reject_bool_amount(cls, v: object) -> object:
        return _reject_bool_input(v)

    @field_validator("amount")
    @classmethod
    def validate_amount(cls, v: float | None) -> float | None:
        if v is None:
            return None
        return _validate_positive_amount(v)

    @field_validator("currency")
    @classmethod
    def validate_currency(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return _validate_currency(v)

    @field_validator("category")
    @classmethod
    def validate_category(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return _validate_non_blank(v, "Category").lower()

    @field_validator("description")
    @classmethod
    def validate_description(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return _validate_non_blank(v, "Description")


class TransactionOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    user_id: str
    tx_type: TransactionType
    amount: float
    currency: str
    category: str
    description: str
    occurred_at: datetime
    notes: str | None
    created_at: datetime
    updated_at: datetime


class TransactionListResponse(BaseModel):
    items: list[TransactionOut]
    total: int


class BudgetUpsert(BaseModel):
    category: str = Field(..., max_length=64)
    monthly_limit: float
    currency: str = Field(default="IDR", max_length=8)

    @field_validator("category")
    @classmethod
    def validate_category(cls, v: str) -> str:
        return _validate_non_blank(v, "Category").lower()

    @field_validator("monthly_limit", mode="before")
    @classmethod
    def reject_bool_monthly_limit(cls, v: object) -> object:
        return _reject_bool_input(v)

    @field_validator("monthly_limit")
    @classmethod
    def validate_monthly_limit(cls, v: float) -> float:
        return _validate_positive_amount(v)

    @field_validator("currency")
    @classmethod
    def validate_currency(cls, v: str) -> str:
        return _validate_currency(v)


class BudgetOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    user_id: str
    category: str
    monthly_limit: float
    currency: str
    created_at: datetime
    updated_at: datetime


class BudgetStatusOut(BaseModel):
    id: str
    category: str
    monthly_limit: float
    currency: str
    spent: float
    remaining: float
    percent_used: float
    is_over_budget: bool


class BudgetListResponse(BaseModel):
    items: list[BudgetOut]
    total: int


class SavingsGoalCreate(BaseModel):
    name: str = Field(..., max_length=120)
    target_amount: float
    current_amount: float = 0.0
    currency: str = Field(default="IDR", max_length=8)
    target_date: datetime | None = None

    @field_validator("name")
    @classmethod
    def validate_name(cls, v: str) -> str:
        return _validate_non_blank(v, "Name")

    @field_validator("target_amount", "current_amount", mode="before")
    @classmethod
    def reject_bool_goal_amounts(cls, v: object) -> object:
        return _reject_bool_input(v)

    @field_validator("target_amount")
    @classmethod
    def validate_target_amount(cls, v: float) -> float:
        return _validate_positive_amount(v)

    @field_validator("current_amount")
    @classmethod
    def validate_current_amount(cls, v: float) -> float:
        return _validate_non_negative_amount(v)

    @field_validator("currency")
    @classmethod
    def validate_currency(cls, v: str) -> str:
        return _validate_currency(v)


class SavingsGoalUpdate(BaseModel):
    name: str | None = Field(default=None, max_length=120)
    target_amount: float | None = None
    current_amount: float | None = None
    add_amount: float | None = None
    target_date: datetime | None = None
    status: GoalStatus | None = None

    @field_validator("name")
    @classmethod
    def validate_name(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return _validate_non_blank(v, "Name")

    @field_validator("target_amount", "current_amount", mode="before")
    @classmethod
    def reject_bool_goal_amounts(cls, v: object) -> object:
        return _reject_bool_input(v)

    @field_validator("target_amount")
    @classmethod
    def validate_target_amount(cls, v: float | None) -> float | None:
        if v is None:
            return None
        return _validate_positive_amount(v)

    @field_validator("current_amount")
    @classmethod
    def validate_current_amount(cls, v: float | None) -> float | None:
        if v is None:
            return None
        return _validate_non_negative_amount(v)

    @field_validator("add_amount", mode="before")
    @classmethod
    def reject_bool_add_amount(cls, v: object) -> object:
        return _reject_bool_input(v)

    @field_validator("add_amount")
    @classmethod
    def validate_add_amount(cls, v: float | None) -> float | None:
        if v is None:
            return None
        return _validate_finite_amount(v)


class SavingsGoalOut(BaseModel):
    id: str
    user_id: str
    name: str
    target_amount: float
    current_amount: float
    currency: str
    target_date: datetime | None
    status: GoalStatus
    progress_percent: float
    created_at: datetime
    updated_at: datetime


class SavingsGoalListResponse(BaseModel):
    items: list[SavingsGoalOut]
    total: int


class CategorySpendingItem(BaseModel):
    category: str
    total: float
    count: int
    share_percent: float


class FinanceSummaryResponse(BaseModel):
    period_start: datetime
    period_end: datetime
    currency: str
    total_income: float
    total_expense: float
    net_cashflow: float
    by_category: list[CategorySpendingItem]
    budgets: list[BudgetStatusOut]
    goals: list[SavingsGoalOut]
