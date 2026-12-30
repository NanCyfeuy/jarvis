from datetime import UTC, date, datetime, time, timedelta, tzinfo
from decimal import Decimal
from typing import Any

from fastapi import HTTPException, status
from sqlalchemy import delete, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.base import utcnow
from app.models.health import (
    DEFAULT_WATER_GOAL,
    HealthSettings,
    SleepEntry,
    WaterDay,
    WeightEntry,
)
from app.schemas.health import (
    MAX_GLASSES,
    HealthHit,
    HealthOut,
    HealthSettingsUpdate,
    SleepOut,
    WaterOut,
    WeightChange,
    WeightOut,
)
from app.services.audit import record_audit_log
from app.services.reminder import get_user_zone
from app.services.text_search import text_holds

_SLEEP_DAYS = 30
_WEIGHT_DAYS = 365
_COMPARED_DAYS = 30

type DayRow = SleepEntry | WaterDay | WeightEntry


def _error(code: str, message: str) -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_400_BAD_REQUEST,
        detail={"code": code, "message": message, "details": {}},
    )


async def _today(db: AsyncSession, user_id: str) -> tuple[date, tzinfo]:
    zone = await get_user_zone(db, user_id)
    return datetime.now(zone).date(), zone


async def _past_day(db: AsyncSession, user_id: str, day: date | None) -> date:
    today, _ = await _today(db, user_id)
    if day is not None and day > today:
        raise _error("DATE_IN_FUTURE", "This day is still to come")
    return day or today


async def _find[T: DayRow](db: AsyncSession, model: type[T], user_id: str, day: date) -> T | None:
    return await db.scalar(select(model).where(model.user_id == user_id, model.day == day))


async def _row_of[T: DayRow](
    db: AsyncSession, model: type[T], user_id: str, day: date, **values: Any
) -> T:
    """The row of a day, made with these values when there is none."""
    row = await _find(db, model, user_id, day)
    if row is None:
        try:
            async with db.begin_nested():
                row = model(user_id=user_id, day=day, **values)
                db.add(row)
        except IntegrityError:
            # Another request has just made it.
            row = await _find(db, model, user_id, day)
            assert row is not None
    return row


async def find_entry[T: DayRow](
    db: AsyncSession, model: type[T], user_id: str, day: date | None
) -> T | None:
    """The row of a day, or of today."""
    return await _find(db, model, user_id, day or (await _today(db, user_id))[0])


async def _finish(
    db: AsyncSession, user_id: str, action: str, day: date | None, *, is_tool: bool
) -> None:
    """Close a change. One of the assistant is logged and stored with its proposal."""
    await db.flush()
    if is_tool:
        return
    await record_audit_log(
        db,
        user_id,
        actor="user",
        action_type=action,
        target_type="health",
        target_id=day.isoformat() if day else None,
        status="success",
        commit=False,
    )
    await db.commit()


def _sleep_out(row: SleepEntry) -> SleepOut:
    return SleepOut(day=row.day, start=row.start_time, end=row.end_time, minutes=row.minutes)


def _weight_out(row: WeightEntry) -> WeightOut:
    return WeightOut(day=row.day, kg=float(row.kg))


def minutes_asleep(day: date, start: str, end: str, zone: tzinfo) -> int:
    """How long a night was that ended on this day, also when the clock changed in it."""
    end_at = datetime.combine(day, time.fromisoformat(end), zone)
    first = day if start < end else day - timedelta(days=1)
    start_at = datetime.combine(first, time.fromisoformat(start), zone)
    return round((end_at.astimezone(UTC) - start_at.astimezone(UTC)).total_seconds() / 60)


def _compare(weights: list[WeightEntry]) -> WeightChange | None:
    """The latest against the one closest to a month before it, in at least two weeks."""
    if not weights:
        return None
    latest = weights[0]
    before = [
        row
        for row in weights[1:]
        if _COMPARED_DAYS // 2 <= (latest.day - row.day).days <= _COMPARED_DAYS * 3 // 2
    ]
    if not before:
        return None
    other = min(before, key=lambda row: abs((latest.day - row.day).days - _COMPARED_DAYS))
    return WeightChange(since=other.day, kg=float(latest.kg - other.kg))


async def _settings(db: AsyncSession, user_id: str) -> HealthSettings | None:
    return await db.get(HealthSettings, user_id)


async def _water_out(db: AsyncSession, user_id: str, day: date) -> WaterOut:
    row = await _find(db, WaterDay, user_id, day)
    settings = await _settings(db, user_id)
    return WaterOut(
        day=day,
        glasses=row.glasses if row else 0,
        goal=settings.water_goal if settings else DEFAULT_WATER_GOAL,
    )


async def get_health(db: AsyncSession, user_id: str) -> HealthOut:
    today, _ = await _today(db, user_id)

    async def latest[T: DayRow](model: type[T], days: int) -> list[T]:
        rows = await db.scalars(
            select(model)
            .where(model.user_id == user_id, model.day > today - timedelta(days=days))
            .order_by(model.day.desc())
        )
        return list(rows)

    weights = await latest(WeightEntry, _WEIGHT_DAYS)
    settings = await _settings(db, user_id)
    target = settings.weight_target if settings else None
    return HealthOut(
        today=today,
        sleep=[_sleep_out(row) for row in await latest(SleepEntry, _SLEEP_DAYS)],
        water=await _water_out(db, user_id, today),
        weights=[_weight_out(row) for row in weights],
        weight_change=_compare(weights),
        weight_target=float(target) if target is not None else None,
    )


async def write_sleep(
    db: AsyncSession,
    user_id: str,
    day: date | None,
    start: str,
    end: str,
    *,
    is_tool: bool = False,
) -> SleepOut:
    day = await _past_day(db, user_id, day)
    if start == end:
        raise _error("SLEEP_WITHOUT_LENGTH", "The two times are the same")
    _, zone = await _today(db, user_id)
    values: dict[str, Any] = {
        "start_time": start,
        "end_time": end,
        "minutes": minutes_asleep(day, start, end, zone),
    }
    if values["minutes"] <= 0:
        # The clock moved forward over the whole of it.
        raise _error("SLEEP_WITHOUT_LENGTH", "The two times are the same")
    row = await _row_of(db, SleepEntry, user_id, day, **values)
    for field, value in values.items():
        setattr(row, field, value)
    await _finish(db, user_id, "log_sleep", day, is_tool=is_tool)
    return _sleep_out(row)


async def write_weight(
    db: AsyncSession, user_id: str, day: date | None, kg: float, *, is_tool: bool = False
) -> WeightOut:
    day = await _past_day(db, user_id, day)
    row = await _row_of(db, WeightEntry, user_id, day, kg=Decimal(str(kg)))
    row.kg = Decimal(str(kg))
    await _finish(db, user_id, "log_weight", day, is_tool=is_tool)
    return _weight_out(row)


async def add_water(
    db: AsyncSession, user_id: str, day: date | None, change: int, *, is_tool: bool = False
) -> WaterOut:
    """Add glasses to a day. Two requests at once both count."""
    day = await _past_day(db, user_id, day)
    row = await _row_of(db, WaterDay, user_id, day, glasses=0)
    total = WaterDay.glasses + change
    added = await db.execute(
        update(WaterDay)
        .where(WaterDay.id == row.id, total >= 0, total <= MAX_GLASSES)
        .values(glasses=total, updated_at=utcnow())
        .execution_options(synchronize_session=False)
    )
    if not added.rowcount:  # type: ignore[attr-defined]
        raise _error("TOO_MANY_GLASSES", f"A day holds 0 to {MAX_GLASSES} glasses")
    await db.refresh(row)
    out = await _water_out(db, user_id, day)
    await _finish(db, user_id, "log_water", day, is_tool=is_tool)
    return out


async def delete_entry(
    db: AsyncSession,
    model: type[SleepEntry] | type[WeightEntry],
    user_id: str,
    day: date,
    *,
    is_tool: bool = False,
) -> None:
    await db.execute(delete(model).where(model.user_id == user_id, model.day == day))
    await _finish(db, user_id, "delete_health_entry", day, is_tool=is_tool)


async def update_settings(db: AsyncSession, user_id: str, req: HealthSettingsUpdate) -> HealthOut:
    given = req.model_dump(exclude_unset=True)
    if given.get("water_goal", 1) is None:
        given["water_goal"] = DEFAULT_WATER_GOAL
    if given.get("weight_target") is not None:
        given["weight_target"] = Decimal(str(given["weight_target"]))
    settings = await _settings(db, user_id)
    if settings is None:
        try:
            async with db.begin_nested():
                settings = HealthSettings(user_id=user_id)
                db.add(settings)
        except IntegrityError:
            settings = await db.get(HealthSettings, user_id)
            assert settings is not None
    for field, value in given.items():
        setattr(settings, field, value)
    await _finish(db, user_id, "update_health_settings", None, is_tool=False)
    return await get_health(db, user_id)


async def search_health(db: AsyncSession, user_id: str, words: list[str]) -> list[HealthHit]:
    """The latest of each kind whose name holds the words, as numbers have no words."""
    health = await get_health(db, user_id)
    hits: list[HealthHit] = []
    if health.sleep and text_holds(words, "tidur sleep"):
        night = health.sleep[0]
        hits.append(HealthHit(kind="sleep", day=night.day, value=night.minutes))
    if health.water.glasses and text_holds(words, "air minum water"):
        water = health.water
        hits.append(HealthHit(kind="water", day=water.day, value=water.glasses))
    if health.weights and text_holds(words, "berat badan weight"):
        weight = health.weights[0]
        hits.append(HealthHit(kind="weight", day=weight.day, value=weight.kg))
    return hits
