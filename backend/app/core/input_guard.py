import json
from datetime import UTC, datetime
from typing import Any

from fastapi import HTTPException, Request, status


class DateOutOfRangeError(ValueError):
    """A date whose UTC value lies before year 1 or after year 9999."""


def to_utc(value: datetime) -> datetime:
    """Read a naive value as UTC and convert an aware one."""
    if value.tzinfo is None:
        return value.replace(tzinfo=UTC)
    try:
        return value.astimezone(UTC)
    except OverflowError as exc:
        raise DateOutOfRangeError("The date is out of range") from exc


def _is_storable(value: Any) -> bool:
    if isinstance(value, str):
        return "\x00" not in value and not any("\ud800" <= char <= "\udfff" for char in value)
    if isinstance(value, dict):
        return all(_is_storable(key) and _is_storable(item) for key, item in value.items())
    if isinstance(value, list):
        return all(_is_storable(item) for item in value)
    return True


async def reject_unstorable_text(request: Request) -> None:
    """Refuse text that no database encoding holds: NUL and halves of a surrogate pair."""
    storable = all(
        "\x00" not in value
        for value in (*request.query_params.values(), *map(str, request.path_params.values()))
    )
    # A file is not text, and its route limits how much of it goes into memory.
    is_file = request.headers.get("content-type") == "application/octet-stream"
    body = b"" if is_file else await request.body()
    # JSON can only carry these characters as escapes, so most bodies are not parsed twice.
    lowered = body.lower()
    if storable and (b"\\ud" in lowered or b"\\u0000" in lowered):
        try:
            storable = _is_storable(json.loads(body))
        except (ValueError, RecursionError):
            return  # The route itself reports a body that is not JSON.
    if not storable:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            detail={
                "code": "INVALID_TEXT",
                "message": "The text contains characters that cannot be stored",
                "details": {},
            },
        )
