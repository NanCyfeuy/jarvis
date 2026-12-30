import calendar
import re
from datetime import UTC, date, datetime, timedelta, tzinfo
from decimal import ROUND_HALF_UP, Decimal

from fastapi import HTTPException, status
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.base import utcnow
from app.models.finance import FinanceCategory, FinanceTransaction, FinanceWallet
from app.schemas.finance import (
    FinanceCalendarDayItem,
    FinanceCalendarResponse,
    FinanceStatsResponse,
    StatsBucket,
    StatsBucketParam,
    StatsCategoryItem,
    StatsPreviousPeriod,
    StatsTrendItem,
    StatsWalletItem,
)
from app.services.common import ensure_utc, resolve_timezone
from app.services.finance import _resolve_month_bounds
from app.services.finance_categories import (
    BUILTIN_CATEGORY_MAP,
    DEFAULT_CATEGORY_COLOR,
    DEFAULT_CATEGORY_ICON,
)
from app.services.finance_wallets import _to_decimal
from app.services.preference import get_or_create_preference

_ISO_DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
_MAX_DAY_BUCKET_DAYS = 366
_AUTO_DAY_BUCKET_MAX_DAYS = 62
_MAX_RANGE_DAYS = 3660
_MIN_YEAR = 1900
_MAX_YEAR = 2199


def _invalid_period(message: str, details: dict[str, object] | None = None) -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_400_BAD_REQUEST,
        detail={
            "code": "INVALID_PERIOD",
            "message": message,
            "details": details or {},
        },
    )


def _parse_local_date(raw: str, field_name: str) -> date:
    cleaned = raw.strip()
    if not _ISO_DATE_RE.fullmatch(cleaned):
        raise _invalid_period(
            f"{field_name} must follow YYYY-MM-DD format",
            {field_name: raw},
        )
    try:
        parsed = date.fromisoformat(cleaned)
    except ValueError as exc:
        raise _invalid_period(
            f"{field_name} is not a valid calendar date",
            {field_name: raw},
        ) from exc
    if not _MIN_YEAR <= parsed.year <= _MAX_YEAR:
        raise _invalid_period(
            f"{field_name} must be between {_MIN_YEAR} and {_MAX_YEAR}",
            {field_name: raw},
        )
    return parsed


def _local_date_range_to_utc(
    start_date: date,
    end_date: date,
    zone: tzinfo,
) -> tuple[datetime, datetime]:
    start_local = datetime(start_date.year, start_date.month, start_date.day, 0, 0, 0, tzinfo=zone)
    next_day = end_date + timedelta(days=1)
    end_local = datetime(next_day.year, next_day.month, next_day.day, 0, 0, 0, tzinfo=zone)
    return start_local.astimezone(UTC), end_local.astimezone(UTC)


def _month_date_bounds(year: int, month_num: int) -> tuple[date, date]:
    last_day = calendar.monthrange(year, month_num)[1]
    return date(year, month_num, 1), date(year, month_num, last_day)


def _is_full_calendar_month(start_date: date, end_date: date) -> bool:
    if start_date.day != 1:
        return False
    if start_date.year != end_date.year or start_date.month != end_date.month:
        return False
    return (end_date + timedelta(days=1)).day == 1


def _compute_previous_period(start_date: date, end_date: date) -> tuple[date, date]:
    if _is_full_calendar_month(start_date, end_date):
        prev_year = start_date.year - 1 if start_date.month == 1 else start_date.year
        prev_month = 12 if start_date.month == 1 else start_date.month - 1
        return _month_date_bounds(prev_year, prev_month)
    day_count = (end_date - start_date).days + 1
    prev_end = start_date - timedelta(days=1)
    prev_start = prev_end - timedelta(days=day_count - 1)
    return prev_start, prev_end


def _resolve_stats_period(
    *,
    month: str | None,
    start_date_raw: str | None,
    end_date_raw: str | None,
    bucket_param: StatsBucketParam,
    zone: tzinfo,
) -> tuple[date, date, StatsBucket]:
    start_clean = start_date_raw.strip() if start_date_raw is not None else ""
    end_clean = end_date_raw.strip() if end_date_raw is not None else ""
    has_start = bool(start_clean)
    has_end = bool(end_clean)

    if month is not None and (has_start or has_end):
        raise _invalid_period("month cannot be combined with start_date or end_date")

    if has_start != has_end:
        raise _invalid_period("Both start_date and end_date must be provided together")

    if month is not None:
        # Validate month format using shared helper (raises 400 INVALID_MONTH)
        _resolve_month_bounds(month, zone)
        year_str, mon_str = month.strip().split("-")
        start_d, end_d = _month_date_bounds(int(year_str), int(mon_str))
    elif has_start and has_end:
        start_d = _parse_local_date(start_clean, "start_date")
        end_d = _parse_local_date(end_clean, "end_date")
        if end_d < start_d:
            raise _invalid_period(
                "end_date must be on or after start_date",
                {"start_date": start_d.isoformat(), "end_date": end_d.isoformat()},
            )
    else:
        now_local = utcnow().astimezone(zone)
        start_d, end_d = _month_date_bounds(now_local.year, now_local.month)

    day_count = (end_d - start_d).days + 1
    if day_count > _MAX_RANGE_DAYS:
        raise _invalid_period(
            f"Period cannot exceed {_MAX_RANGE_DAYS} days",
            {"days": day_count},
        )
    if bucket_param == "day" and day_count > _MAX_DAY_BUCKET_DAYS:
        raise _invalid_period(
            f"day bucket cannot exceed {_MAX_DAY_BUCKET_DAYS} days",
            {"days": day_count},
        )

    if bucket_param == "auto":
        resolved_bucket: StatsBucket = (
            "day" if day_count <= _AUTO_DAY_BUCKET_MAX_DAYS else "month"
        )
    else:
        resolved_bucket = bucket_param

    return start_d, end_d, resolved_bucket


async def _resolve_wallet_and_currency(
    db: AsyncSession,
    user_id: str,
    *,
    wallet_id: str | None,
    currency: str | None,
) -> tuple[str | None, str]:
    wid = wallet_id.strip() if wallet_id is not None and wallet_id.strip() else None
    cur = currency.strip().upper() if currency is not None and currency.strip() else None

    if wid is not None:
        wallet = (
            await db.execute(
                select(FinanceWallet).where(
                    FinanceWallet.id == wid,
                    FinanceWallet.user_id == user_id,
                )
            )
        ).scalar_one_or_none()
        if wallet is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={
                    "code": "WALLET_NOT_FOUND",
                    "message": "Wallet not found",
                    "details": {},
                },
            )
        if cur is not None and cur != wallet.currency:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "WALLET_CURRENCY_MISMATCH",
                    "message": (
                        f"Currency '{cur}' does not match wallet currency '{wallet.currency}'"
                    ),
                    "details": {"requested": cur, "wallet_currency": wallet.currency},
                },
            )
        return wallet.id, wallet.currency

    if cur is not None:
        return None, cur

    default_currency = (
        await db.execute(
            select(FinanceWallet.currency).where(
                FinanceWallet.user_id == user_id,
                FinanceWallet.is_default.is_(True),
            )
        )
    ).scalar_one_or_none()
    return None, default_currency or "IDR"


def _build_bucket_keys(start_d: date, end_d: date, bucket: StatsBucket) -> list[str]:
    if bucket == "day":
        keys: list[str] = []
        cursor = start_d
        while cursor <= end_d:
            keys.append(cursor.isoformat())
            cursor += timedelta(days=1)
        return keys

    keys = []
    year, mon = start_d.year, start_d.month
    while (year, mon) <= (end_d.year, end_d.month):
        keys.append(f"{year:04d}-{mon:02d}")
        if mon == 12:
            year += 1
            mon = 1
        else:
            mon += 1
    return keys


def _category_meta(
    cat_key: str,
    custom_map: dict[str, FinanceCategory],
) -> tuple[str, str, str]:
    builtin = BUILTIN_CATEGORY_MAP.get(cat_key)
    if builtin is not None:
        return builtin.name, builtin.icon, builtin.color
    custom = custom_map.get(cat_key)
    if custom is not None:
        return custom.name, custom.icon, custom.color
    return cat_key.title(), DEFAULT_CATEGORY_ICON, DEFAULT_CATEGORY_COLOR


def _build_category_breakdown(
    totals: dict[str, Decimal],
    counts: dict[str, int],
    grand_total: Decimal,
    custom_map: dict[str, FinanceCategory],
) -> list[StatsCategoryItem]:
    items: list[StatsCategoryItem] = []
    for cat_key, amt_dec in sorted(totals.items(), key=lambda kv: (-kv[1], kv[0])):
        name, icon, color = _category_meta(cat_key, custom_map)
        if grand_total > Decimal("0.00"):
            share = float(
                (amt_dec * Decimal("100") / grand_total).quantize(
                    Decimal("0.1"), rounding=ROUND_HALF_UP
                )
            )
        else:
            share = 0.0
        items.append(
            StatsCategoryItem(
                category=cat_key,
                name=name,
                icon=icon,
                color=color,
                total=float(amt_dec),
                count=counts[cat_key],
                share_percent=share,
            )
        )
    return items


async def get_finance_stats(
    db: AsyncSession,
    user_id: str,
    *,
    month: str | None = None,
    start_date: str | None = None,
    end_date: str | None = None,
    wallet_id: str | None = None,
    currency: str | None = None,
    bucket: StatsBucketParam = "auto",
) -> FinanceStatsResponse:
    pref = await get_or_create_preference(db, user_id)
    zone, _ = resolve_timezone(pref.timezone)

    start_d, end_d, resolved_bucket = _resolve_stats_period(
        month=month,
        start_date_raw=start_date,
        end_date_raw=end_date,
        bucket_param=bucket,
        zone=zone,
    )
    resolved_wallet_id, resolved_currency = await _resolve_wallet_and_currency(
        db,
        user_id,
        wallet_id=wallet_id,
        currency=currency,
    )

    custom_rows = (
        (
            await db.execute(
                select(FinanceCategory).where(FinanceCategory.user_id == user_id)
            )
        )
        .scalars()
        .all()
    )
    custom_map = {row.key: row for row in custom_rows}

    start_utc, end_utc = _local_date_range_to_utc(start_d, end_d, zone)
    tx_query = (
        select(
            FinanceTransaction.tx_type,
            FinanceTransaction.amount,
            FinanceTransaction.category,
            FinanceTransaction.wallet_id,
            FinanceTransaction.occurred_at,
            FinanceWallet.name,
            FinanceWallet.icon,
            FinanceWallet.color,
        )
        .join(FinanceWallet, FinanceTransaction.wallet_id == FinanceWallet.id)
        .where(
            FinanceTransaction.user_id == user_id,
            FinanceTransaction.currency == resolved_currency,
            FinanceTransaction.occurred_at >= start_utc,
            FinanceTransaction.occurred_at < end_utc,
            FinanceTransaction.is_loan.is_(False),
        )
    )
    if resolved_wallet_id is not None:
        tx_query = tx_query.where(FinanceTransaction.wallet_id == resolved_wallet_id)

    tx_rows = (await db.execute(tx_query)).all()

    prev_start_d, prev_end_d = _compute_previous_period(start_d, end_d)
    prev_start_utc, prev_end_utc = _local_date_range_to_utc(prev_start_d, prev_end_d, zone)
    prev_query = (
        select(
            FinanceTransaction.tx_type,
            func.coalesce(func.sum(FinanceTransaction.amount), 0),
        )
        .where(
            FinanceTransaction.user_id == user_id,
            FinanceTransaction.currency == resolved_currency,
            FinanceTransaction.occurred_at >= prev_start_utc,
            FinanceTransaction.occurred_at < prev_end_utc,
            FinanceTransaction.is_loan.is_(False),
        )
        .group_by(FinanceTransaction.tx_type)
    )
    if resolved_wallet_id is not None:
        prev_query = prev_query.where(FinanceTransaction.wallet_id == resolved_wallet_id)
    prev_rows = (await db.execute(prev_query)).all()

    prev_income_dec = Decimal("0.00")
    prev_expense_dec = Decimal("0.00")
    for p_type, p_total in prev_rows:
        dec = _to_decimal(p_total)
        if p_type == "income":
            prev_income_dec += dec
        else:
            prev_expense_dec += dec

    bucket_keys = _build_bucket_keys(start_d, end_d, resolved_bucket)
    trend_income: dict[str, Decimal] = {k: Decimal("0.00") for k in bucket_keys}
    trend_expense: dict[str, Decimal] = {k: Decimal("0.00") for k in bucket_keys}

    total_income_dec = Decimal("0.00")
    total_expense_dec = Decimal("0.00")
    exp_cat_totals: dict[str, Decimal] = {}
    exp_cat_counts: dict[str, int] = {}
    inc_cat_totals: dict[str, Decimal] = {}
    inc_cat_counts: dict[str, int] = {}
    wallet_agg: dict[str, tuple[str, str, str, Decimal, Decimal]] = {}

    for tx_type, amount_val, cat_key, w_id, occurred_at, w_name, w_icon, w_color in tx_rows:
        amt = _to_decimal(amount_val)
        local_dt = (ensure_utc(occurred_at) or utcnow()).astimezone(zone)
        b_key = (
            local_dt.date().isoformat()
            if resolved_bucket == "day"
            else f"{local_dt.year:04d}-{local_dt.month:02d}"
        )

        prev_w = wallet_agg.get(w_id)
        w_inc = prev_w[3] if prev_w is not None else Decimal("0.00")
        w_exp = prev_w[4] if prev_w is not None else Decimal("0.00")

        if tx_type == "income":
            total_income_dec += amt
            inc_cat_totals[cat_key] = inc_cat_totals.get(cat_key, Decimal("0.00")) + amt
            inc_cat_counts[cat_key] = inc_cat_counts.get(cat_key, 0) + 1
            if b_key in trend_income:
                trend_income[b_key] += amt
            w_inc += amt
        else:
            total_expense_dec += amt
            exp_cat_totals[cat_key] = exp_cat_totals.get(cat_key, Decimal("0.00")) + amt
            exp_cat_counts[cat_key] = exp_cat_counts.get(cat_key, 0) + 1
            if b_key in trend_expense:
                trend_expense[b_key] += amt
            w_exp += amt

        wallet_agg[w_id] = (w_name, w_icon, w_color, w_inc, w_exp)

    day_count = (end_d - start_d).days + 1
    avg_daily_expense = float(
        (total_expense_dec / Decimal(day_count)).quantize(
            Decimal("0.01"), rounding=ROUND_HALF_UP
        )
    )

    trend = [
        StatsTrendItem(
            bucket=b_key,
            income=float(trend_income[b_key]),
            expense=float(trend_expense[b_key]),
            net=float(trend_income[b_key] - trend_expense[b_key]),
        )
        for b_key in bucket_keys
    ]

    by_wallet = [
        StatsWalletItem(
            wallet_id=w_id,
            name=w_name,
            icon=w_icon,
            color=w_color,
            income=float(w_inc),
            expense=float(w_exp),
        )
        for w_id, (w_name, w_icon, w_color, w_inc, w_exp) in sorted(
            wallet_agg.items(),
            key=lambda kv: (-kv[1][4], kv[1][0], kv[0]),
        )
    ]

    return FinanceStatsResponse(
        start_date=start_d,
        end_date=end_d,
        currency=resolved_currency,
        wallet_id=resolved_wallet_id,
        bucket=resolved_bucket,
        total_income=float(total_income_dec),
        total_expense=float(total_expense_dec),
        net=float(total_income_dec - total_expense_dec),
        transaction_count=len(tx_rows),
        average_daily_expense=avg_daily_expense,
        previous=StatsPreviousPeriod(
            start_date=prev_start_d,
            end_date=prev_end_d,
            total_income=float(prev_income_dec),
            total_expense=float(prev_expense_dec),
            net=float(prev_income_dec - prev_expense_dec),
        ),
        expense_by_category=_build_category_breakdown(
            exp_cat_totals, exp_cat_counts, total_expense_dec, custom_map
        ),
        income_by_category=_build_category_breakdown(
            inc_cat_totals, inc_cat_counts, total_income_dec, custom_map
        ),
        trend=trend,
        by_wallet=by_wallet,
    )


async def get_finance_calendar(
    db: AsyncSession,
    user_id: str,
    *,
    month: str | None = None,
    wallet_id: str | None = None,
    currency: str | None = None,
) -> FinanceCalendarResponse:
    pref = await get_or_create_preference(db, user_id)
    zone, _ = resolve_timezone(pref.timezone)

    if month is not None:
        start_utc, end_utc = _resolve_month_bounds(month, zone)
        month_str = month.strip()
    else:
        now_local = utcnow().astimezone(zone)
        month_str = f"{now_local.year:04d}-{now_local.month:02d}"
        start_utc, end_utc = _resolve_month_bounds(month_str, zone)

    resolved_wallet_id, resolved_currency = await _resolve_wallet_and_currency(
        db,
        user_id,
        wallet_id=wallet_id,
        currency=currency,
    )

    tx_query = select(
        FinanceTransaction.tx_type,
        FinanceTransaction.amount,
        FinanceTransaction.occurred_at,
    ).where(
        FinanceTransaction.user_id == user_id,
        FinanceTransaction.currency == resolved_currency,
        FinanceTransaction.occurred_at >= start_utc,
        FinanceTransaction.occurred_at < end_utc,
        FinanceTransaction.is_loan.is_(False),
    )
    if resolved_wallet_id is not None:
        tx_query = tx_query.where(FinanceTransaction.wallet_id == resolved_wallet_id)

    tx_rows = (await db.execute(tx_query)).all()

    total_income_dec = Decimal("0.00")
    total_expense_dec = Decimal("0.00")
    day_income: dict[date, Decimal] = {}
    day_expense: dict[date, Decimal] = {}
    day_count: dict[date, int] = {}

    for tx_type, amount_val, occurred_at in tx_rows:
        amt = _to_decimal(amount_val)
        local_date = (ensure_utc(occurred_at) or utcnow()).astimezone(zone).date()
        day_count[local_date] = day_count.get(local_date, 0) + 1
        if tx_type == "income":
            total_income_dec += amt
            day_income[local_date] = day_income.get(local_date, Decimal("0.00")) + amt
        else:
            total_expense_dec += amt
            day_expense[local_date] = day_expense.get(local_date, Decimal("0.00")) + amt

    days = [
        FinanceCalendarDayItem(
            date=d,
            income=float(day_income.get(d, Decimal("0.00"))),
            expense=float(day_expense.get(d, Decimal("0.00"))),
            net=float(day_income.get(d, Decimal("0.00")) - day_expense.get(d, Decimal("0.00"))),
            count=day_count[d],
        )
        for d in sorted(day_count.keys())
    ]

    return FinanceCalendarResponse(
        month=month_str,
        currency=resolved_currency,
        wallet_id=resolved_wallet_id,
        total_income=float(total_income_dec),
        total_expense=float(total_expense_dec),
        net=float(total_income_dec - total_expense_dec),
        days=days,
    )
