import math
import re
from datetime import date, datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

TransactionType = Literal["expense", "income"]
GoalStatus = Literal["active", "completed", "paused"]
WalletType = Literal["cash", "bank", "ewallet", "savings", "investment", "other"]
CategoryKind = Literal["expense", "income", "both"]
CategoryFilterKind = Literal["expense", "income"]
StatsBucket = Literal["day", "month"]
StatsBucketParam = Literal["day", "month", "auto"]
RecurringFrequency = Literal["daily", "weekly", "monthly", "yearly"]

_ICON_RE = re.compile(r"^[a-z0-9_]{1,32}$")
_COLOR_RE = re.compile(r"^#[0-9A-Fa-f]{6}$")
_MIN_DATE_YEAR = 1900
_MAX_DATE_YEAR = 2199


def _reject_bool_input(value: object) -> object:
    if isinstance(value, bool):
        raise ValueError("Amount must be a number, not a boolean")
    return value


_MAX_AMOUNT = 1_000_000_000_000.0


def _validate_positive_amount(value: float) -> float:
    if isinstance(value, bool) or not math.isfinite(value) or value <= 0:
        raise ValueError("Amount must be a finite number greater than 0")
    if abs(value) >= _MAX_AMOUNT:
        raise ValueError("Amount magnitude must be less than 1e12")
    rounded = round(float(value), 2)
    if rounded <= 0:
        raise ValueError("Amount must be greater than 0 after rounding to 2 decimals")
    if abs(rounded) >= _MAX_AMOUNT:
        raise ValueError("Amount magnitude must be less than 1e12")
    return rounded


def _validate_non_negative_amount(value: float) -> float:
    if isinstance(value, bool) or not math.isfinite(value) or value < 0:
        raise ValueError("Amount must be a finite number >= 0")
    if abs(value) >= _MAX_AMOUNT:
        raise ValueError("Amount magnitude must be less than 1e12")
    rounded = round(float(value), 2)
    if abs(rounded) >= _MAX_AMOUNT:
        raise ValueError("Amount magnitude must be less than 1e12")
    return rounded


def _validate_finite_amount(value: float) -> float:
    if isinstance(value, bool) or not math.isfinite(value):
        raise ValueError("Amount must be a finite number")
    if abs(value) >= _MAX_AMOUNT:
        raise ValueError("Amount magnitude must be less than 1e12")
    rounded = round(float(value), 2)
    if abs(rounded) >= _MAX_AMOUNT:
        raise ValueError("Amount magnitude must be less than 1e12")
    return rounded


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


def _validate_wallet_name(value: str) -> str:
    cleaned = _validate_non_blank(value, "Name")
    if len(cleaned) > 60:
        raise ValueError("Name must be at most 60 characters")
    return cleaned


def _normalize_category_key(value: str) -> str:
    # Lowercasing can lengthen some characters, so the limit applies to the result.
    key = value.strip().lower()
    if len(key) > 64:
        raise ValueError("Category must be at most 64 characters")
    return key


def _validate_category_name(value: str) -> str:
    cleaned = _validate_non_blank(value, "Name")
    if len(cleaned) > 64:
        raise ValueError("Name must be at most 64 characters")
    _normalize_category_key(cleaned)
    return cleaned


def _validate_icon(value: str) -> str:
    if not _ICON_RE.fullmatch(value):
        raise ValueError("Icon must match ^[a-z0-9_]{1,32}$")
    return value


def _validate_color(value: str) -> str:
    if not _COLOR_RE.fullmatch(value):
        raise ValueError("Color must match #RRGGBB")
    return value.upper()


def _validate_calendar_date(value: date, field_label: str) -> date:
    if not _MIN_DATE_YEAR <= value.year <= _MAX_DATE_YEAR:
        raise ValueError(
            f"{field_label} must be between {_MIN_DATE_YEAR} and {_MAX_DATE_YEAR}"
        )
    return value


def _validate_recurring_interval(value: int) -> int:
    if isinstance(value, bool) or value < 1 or value > 365:
        raise ValueError("Interval must be an integer between 1 and 365")
    return value


class WalletCreate(BaseModel):
    name: str
    wallet_type: WalletType = "cash"
    icon: str = "wallet"
    color: str = "#2563EB"
    currency: str = Field(default="IDR", max_length=8)
    initial_balance: float = 0.0
    target_amount: float | None = None
    target_date: date | None = None

    @field_validator("name")
    @classmethod
    def validate_name(cls, v: str) -> str:
        return _validate_wallet_name(v)

    @field_validator("icon")
    @classmethod
    def validate_icon(cls, v: str) -> str:
        return _validate_icon(v)

    @field_validator("color")
    @classmethod
    def validate_color(cls, v: str) -> str:
        return _validate_color(v)

    @field_validator("currency")
    @classmethod
    def validate_currency(cls, v: str) -> str:
        return _validate_currency(v)

    @field_validator("initial_balance", mode="before")
    @classmethod
    def reject_bool_initial_balance(cls, v: object) -> object:
        return _reject_bool_input(v)

    @field_validator("initial_balance")
    @classmethod
    def validate_initial_balance(cls, v: float) -> float:
        return _validate_finite_amount(v)

    @field_validator("target_amount", mode="before")
    @classmethod
    def reject_bool_target_amount(cls, v: object) -> object:
        return _reject_bool_input(v)

    @field_validator("target_amount")
    @classmethod
    def validate_target_amount(cls, v: float | None) -> float | None:
        return None if v is None else _validate_positive_amount(v)

    @field_validator("target_date")
    @classmethod
    def validate_target_date(cls, v: date | None) -> date | None:
        return None if v is None else _validate_calendar_date(v, "Target date")


class WalletUpdate(BaseModel):
    name: str | None = None
    wallet_type: WalletType | None = None
    icon: str | None = None
    color: str | None = None
    currency: str | None = Field(default=None, max_length=8)
    initial_balance: float | None = None
    target_amount: float | None = None
    target_date: date | None = None
    is_archived: bool | None = None
    is_default: bool | None = None

    @field_validator("name")
    @classmethod
    def validate_name(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return _validate_wallet_name(v)

    @field_validator("icon")
    @classmethod
    def validate_icon(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return _validate_icon(v)

    @field_validator("color")
    @classmethod
    def validate_color(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return _validate_color(v)

    @field_validator("currency")
    @classmethod
    def validate_currency(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return _validate_currency(v)

    @field_validator("initial_balance", mode="before")
    @classmethod
    def reject_bool_initial_balance(cls, v: object) -> object:
        return _reject_bool_input(v)

    @field_validator("initial_balance")
    @classmethod
    def validate_initial_balance(cls, v: float | None) -> float | None:
        if v is None:
            return None
        return _validate_finite_amount(v)

    @field_validator("target_amount", mode="before")
    @classmethod
    def reject_bool_target_amount(cls, v: object) -> object:
        return _reject_bool_input(v)

    @field_validator("target_amount")
    @classmethod
    def validate_target_amount(cls, v: float | None) -> float | None:
        return None if v is None else _validate_positive_amount(v)

    @field_validator("target_date")
    @classmethod
    def validate_target_date(cls, v: date | None) -> date | None:
        return None if v is None else _validate_calendar_date(v, "Target date")


class WalletOrderUpdate(BaseModel):
    wallet_ids: list[str]


class WalletOut(BaseModel):
    id: str
    name: str
    wallet_type: WalletType
    icon: str
    color: str
    currency: str
    initial_balance: float
    balance: float
    target_amount: float | None = None
    target_date: date | None = None
    sort_order: int
    is_default: bool
    is_archived: bool
    created_at: datetime
    updated_at: datetime


class WalletCurrencyTotal(BaseModel):
    currency: str
    balance: float


class WalletListResponse(BaseModel):
    items: list[WalletOut]
    total: int
    totals: list[WalletCurrencyTotal]


class TransferCreate(BaseModel):
    from_wallet_id: str
    to_wallet_id: str
    amount: float
    occurred_at: datetime | None = None
    notes: str | None = None

    @field_validator("from_wallet_id", "to_wallet_id")
    @classmethod
    def validate_wallet_ids(cls, v: str) -> str:
        return _validate_non_blank(v, "Wallet ID")

    @field_validator("amount", mode="before")
    @classmethod
    def reject_bool_amount(cls, v: object) -> object:
        return _reject_bool_input(v)

    @field_validator("amount")
    @classmethod
    def validate_amount(cls, v: float) -> float:
        return _validate_positive_amount(v)


class TransferUpdate(BaseModel):
    from_wallet_id: str | None = None
    to_wallet_id: str | None = None
    amount: float | None = None
    occurred_at: datetime | None = None
    notes: str | None = None

    @field_validator("from_wallet_id", "to_wallet_id")
    @classmethod
    def validate_wallet_ids(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return _validate_non_blank(v, "Wallet ID")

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


class TransferOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    from_wallet_id: str
    to_wallet_id: str
    amount: float
    currency: str
    occurred_at: datetime
    notes: str | None
    created_at: datetime
    updated_at: datetime


class TransferListResponse(BaseModel):
    items: list[TransferOut]
    total: int


class TransactionCreate(BaseModel):
    tx_type: TransactionType
    amount: float
    wallet_id: str | None = None
    currency: str = Field(default="IDR", max_length=8)
    category: str | None = Field(default=None, max_length=64)
    description: str = Field(..., max_length=500)
    occurred_at: datetime | None = None
    notes: str | None = None

    @field_validator("wallet_id")
    @classmethod
    def validate_wallet_id(cls, v: str | None) -> str | None:
        if v is None:
            return None
        cleaned = v.strip()
        if not cleaned:
            raise ValueError("wallet_id must not be empty or whitespace")
        return cleaned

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
        return _normalize_category_key(v) or None

    @field_validator("description")
    @classmethod
    def validate_description(cls, v: str) -> str:
        return _validate_non_blank(v, "Description")


class TransactionUpdate(BaseModel):
    tx_type: TransactionType | None = None
    amount: float | None = None
    wallet_id: str | None = None
    currency: str | None = Field(default=None, max_length=8)
    category: str | None = Field(default=None, max_length=64)
    description: str | None = Field(default=None, max_length=500)
    occurred_at: datetime | None = None
    notes: str | None = None

    @field_validator("wallet_id")
    @classmethod
    def validate_wallet_id(cls, v: str | None) -> str | None:
        if v is None:
            return None
        cleaned = v.strip()
        if not cleaned:
            raise ValueError("wallet_id must not be empty or whitespace")
        return cleaned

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
        return _normalize_category_key(_validate_non_blank(v, "Category"))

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
    wallet_id: str
    recurring_id: str | None = None
    tx_type: TransactionType
    amount: float
    currency: str
    category: str
    description: str
    occurred_at: datetime
    notes: str | None
    # Money lent, borrowed or paid back: no income and no spending.
    is_loan: bool = False
    created_at: datetime
    updated_at: datetime


class TransactionListResponse(BaseModel):
    items: list[TransactionOut]
    total: int


class BudgetUpsert(BaseModel):
    category: str = Field(..., max_length=64)
    wallet_id: str | None = None
    monthly_limit: float
    currency: str = Field(default="IDR", max_length=8)

    @field_validator("category")
    @classmethod
    def validate_category(cls, v: str) -> str:
        return _normalize_category_key(_validate_non_blank(v, "Category"))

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
    wallet_id: str | None = None
    monthly_limit: float
    currency: str
    created_at: datetime
    updated_at: datetime


class BudgetStatusOut(BaseModel):
    id: str
    category: str
    wallet_id: str | None = None
    wallet_name: str | None = None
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


class CategoryCreate(BaseModel):
    name: str
    kind: CategoryKind = "expense"
    icon: str = "category"
    color: str = "#64748B"

    @field_validator("name")
    @classmethod
    def validate_name(cls, v: str) -> str:
        return _validate_category_name(v)

    @field_validator("icon")
    @classmethod
    def validate_icon(cls, v: str) -> str:
        return _validate_icon(v)

    @field_validator("color")
    @classmethod
    def validate_color(cls, v: str) -> str:
        return _validate_color(v)


class CategoryUpdate(BaseModel):
    name: str | None = None
    kind: CategoryKind | None = None
    icon: str | None = None
    color: str | None = None

    @field_validator("name")
    @classmethod
    def validate_name(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return _validate_category_name(v)

    @field_validator("icon")
    @classmethod
    def validate_icon(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return _validate_icon(v)

    @field_validator("color")
    @classmethod
    def validate_color(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return _validate_color(v)


class CategoryOut(BaseModel):
    id: str | None
    key: str
    name: str
    kind: CategoryKind
    icon: str
    color: str
    is_builtin: bool


class CategoryListResponse(BaseModel):
    items: list[CategoryOut]
    total: int


class StatsPreviousPeriod(BaseModel):
    start_date: date
    end_date: date
    total_income: float
    total_expense: float
    net: float


class StatsCategoryItem(BaseModel):
    category: str
    name: str
    icon: str
    color: str
    total: float
    count: int
    share_percent: float


class StatsTrendItem(BaseModel):
    bucket: str
    income: float
    expense: float
    net: float


class StatsWalletItem(BaseModel):
    wallet_id: str
    name: str
    icon: str
    color: str
    income: float
    expense: float


class FinanceStatsResponse(BaseModel):
    start_date: date
    end_date: date
    currency: str
    wallet_id: str | None
    bucket: StatsBucket
    total_income: float
    total_expense: float
    net: float
    transaction_count: int
    average_daily_expense: float
    previous: StatsPreviousPeriod
    expense_by_category: list[StatsCategoryItem]
    income_by_category: list[StatsCategoryItem]
    trend: list[StatsTrendItem]
    by_wallet: list[StatsWalletItem]


class FinanceCalendarDayItem(BaseModel):
    date: date
    income: float
    expense: float
    net: float
    count: int


class FinanceCalendarResponse(BaseModel):
    month: str
    currency: str
    wallet_id: str | None
    total_income: float
    total_expense: float
    net: float
    days: list[FinanceCalendarDayItem]


class RecurringCreate(BaseModel):
    tx_type: TransactionType
    amount: float
    description: str = Field(..., max_length=500)
    frequency: RecurringFrequency
    start_date: date
    interval: int = 1
    end_date: date | None = None
    wallet_id: str | None = None
    category: str | None = Field(default=None, max_length=64)
    notes: str | None = None

    @field_validator("wallet_id")
    @classmethod
    def validate_wallet_id(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return _validate_non_blank(v, "wallet_id")

    @field_validator("amount", mode="before")
    @classmethod
    def reject_bool_amount(cls, v: object) -> object:
        return _reject_bool_input(v)

    @field_validator("amount")
    @classmethod
    def validate_amount(cls, v: float) -> float:
        return _validate_positive_amount(v)

    @field_validator("description")
    @classmethod
    def validate_description(cls, v: str) -> str:
        return _validate_non_blank(v, "Description")

    @field_validator("interval", mode="before")
    @classmethod
    def reject_bool_interval(cls, v: object) -> object:
        return _reject_bool_input(v)

    @field_validator("interval")
    @classmethod
    def validate_interval(cls, v: int) -> int:
        return _validate_recurring_interval(v)

    @field_validator("start_date")
    @classmethod
    def validate_start_date(cls, v: date) -> date:
        return _validate_calendar_date(v, "start_date")

    @field_validator("end_date")
    @classmethod
    def validate_end_date(cls, v: date | None) -> date | None:
        if v is None:
            return None
        return _validate_calendar_date(v, "end_date")

    @field_validator("category")
    @classmethod
    def validate_category(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return _normalize_category_key(v) or None

    @model_validator(mode="after")
    def validate_date_order(self) -> "RecurringCreate":
        if self.end_date is not None and self.end_date < self.start_date:
            raise ValueError("end_date must be on or after start_date")
        return self


class RecurringUpdate(BaseModel):
    tx_type: TransactionType | None = None
    amount: float | None = None
    description: str | None = Field(default=None, max_length=500)
    frequency: RecurringFrequency | None = None
    start_date: date | None = None
    interval: int | None = None
    end_date: date | None = None
    wallet_id: str | None = None
    category: str | None = Field(default=None, max_length=64)
    notes: str | None = None
    is_active: bool | None = None

    @field_validator("wallet_id")
    @classmethod
    def validate_wallet_id(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return _validate_non_blank(v, "wallet_id")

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

    @field_validator("description")
    @classmethod
    def validate_description(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return _validate_non_blank(v, "Description")

    @field_validator("interval", mode="before")
    @classmethod
    def reject_bool_interval(cls, v: object) -> object:
        return _reject_bool_input(v)

    @field_validator("interval")
    @classmethod
    def validate_interval(cls, v: int | None) -> int | None:
        if v is None:
            return None
        return _validate_recurring_interval(v)

    @field_validator("start_date")
    @classmethod
    def validate_start_date(cls, v: date | None) -> date | None:
        if v is None:
            return None
        return _validate_calendar_date(v, "start_date")

    @field_validator("end_date")
    @classmethod
    def validate_end_date(cls, v: date | None) -> date | None:
        if v is None:
            return None
        return _validate_calendar_date(v, "end_date")

    @field_validator("category")
    @classmethod
    def validate_category(cls, v: str | None) -> str | None:
        if v is None:
            return None
        return _normalize_category_key(_validate_non_blank(v, "Category"))

    @model_validator(mode="after")
    def validate_date_order(self) -> "RecurringUpdate":
        if (
            self.start_date is not None
            and self.end_date is not None
            and self.end_date < self.start_date
        ):
            raise ValueError("end_date must be on or after start_date")
        return self


class RecurringOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    tx_type: TransactionType
    amount: float
    currency: str
    wallet_id: str
    category: str
    description: str
    notes: str | None
    frequency: RecurringFrequency
    interval: int
    start_date: date
    end_date: date | None
    next_due_date: date | None
    last_run_date: date | None
    is_active: bool
    created_at: datetime
    updated_at: datetime


class RecurringListResponse(BaseModel):
    items: list[RecurringOut]
    total: int


class RecurringRunResponse(BaseModel):
    created: int
    transactions: list[TransactionOut]
