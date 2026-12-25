from datetime import UTC, datetime, tzinfo
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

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
