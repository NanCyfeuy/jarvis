from datetime import UTC, date, datetime, time, tzinfo
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from sqlalchemy.ext.asyncio import AsyncSession

from app.core.input_guard import to_utc


def ensure_utc(dt: datetime | None) -> datetime | None:
    if dt is None:
        return None
    return to_utc(dt)


def resolve_timezone(tz_name: str | None) -> tuple[tzinfo, str]:
    cleaned = (tz_name or "").strip()
    if not cleaned or cleaned.upper() == "UTC":
        return UTC, "UTC"
    try:
        return ZoneInfo(cleaned), cleaned
    except (ZoneInfoNotFoundError, KeyError, ValueError, OSError):
        # OSError: a name such as "America" is a directory in the zone database.
        return UTC, "UTC"


def moment_of_day(day: date, zone: tzinfo) -> datetime:
    """When something happened of which only the day is known."""
    now = datetime.now(zone)
    # An earlier day has no known time. Its noon stays on that day in the zones around.
    moment = now if day == now.date() else datetime.combine(day, time(12), zone)
    return moment.astimezone(UTC)


async def store(db: AsyncSession, *, is_tool: bool) -> None:
    """Close a change. One of the assistant is logged and committed with its proposal."""
    if is_tool:
        await db.flush()
    else:
        await db.commit()
