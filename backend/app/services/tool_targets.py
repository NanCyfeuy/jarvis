"""Finds what the user means by a name, and what a change changes."""

import re
from collections.abc import Callable, Collection, Sequence
from typing import Any

from fastapi import HTTPException, status
from fastapi.encoders import jsonable_encoder
from pydantic import BaseModel

from app.services.text_search import split_words, text_holds

_MOST_NAMES = 20


def tool_error(
    code: str, message: str, status_code: int = status.HTTP_400_BAD_REQUEST
) -> HTTPException:
    return HTTPException(
        status_code=status_code, detail={"code": code, "message": message, "details": {}}
    )


def same_name(first: str, second: str) -> bool:
    """Whether two names are the same when they are spoken, such as "Push-up" and "push up"."""
    return _letters(first) == _letters(second)


def _letters(text: str) -> str:
    return re.sub(r"[\W_]+", "", text.casefold())


def fits_name(ref: str, name: str) -> bool:
    letters = _letters(ref)
    return bool(letters) and (letters in _letters(name) or text_holds(split_words(ref), name))


def pick[T](
    ref: Any,
    rows: Sequence[T],
    kind: str,
    *,
    name_of: Callable[[T], str],
    label_of: Callable[[T], str] | None = None,
) -> T:
    """The one row that an ID or a name means. When several fit, the user has to choose."""
    wanted = str(ref or "").strip()
    if not wanted:
        raise tool_error("INVALID_PAYLOAD", f"Say which {kind} by its name or ID")
    for row in rows:
        if row.id == wanted:  # type: ignore[attr-defined]
            return row
    found = [row for row in rows if same_name(name_of(row), wanted)] or [
        row for row in rows if fits_name(wanted, name_of(row))
    ]
    if len(found) == 1:
        return found[0]
    label = label_of or name_of
    listed = "; ".join(
        f"{label(row)} (ID {row.id})"  # type: ignore[attr-defined]
        for row in (found or rows)[:_MOST_NAMES]
    )
    if found:
        raise tool_error(
            "SEVERAL_FIT",
            f"More than one {kind} fits '{wanted}': {listed}. Ask the user which one.",
            status.HTTP_409_CONFLICT,
        )
    raise tool_error(
        f"{kind.upper().replace(' ', '_')}_NOT_FOUND",
        f"No {kind} fits '{wanted}'. There is: {listed or 'none'}.",
        status.HTTP_404_NOT_FOUND,
    )


def given_fields(
    payload: dict[str, Any], schema: type[BaseModel], *, can_be_emptied: Collection[str] = ()
) -> dict[str, Any]:
    """The fields to change, checked by their schema. Null means that a field was not given.

    An empty text or -1 takes away a value that may be missing.
    """
    given = {
        field: None if field in can_be_emptied and value in ("", -1) else value
        for field, value in payload.items()
        if field in schema.model_fields and value is not None
    }
    return schema.model_validate(given).model_dump(exclude_unset=True)


def only_changes(given: dict[str, Any], current: dict[str, Any]) -> dict[str, Any]:
    """The payload of a change: the new values, and under `before` the old ones."""
    changed = {field: value for field, value in given.items() if value != current[field]}
    if not changed:
        raise nothing_to_change()
    before = {field: current[field] for field in changed}
    return jsonable_encoder({**changed, "before": before})


def nothing_to_change() -> HTTPException:
    return tool_error("NOTHING_TO_CHANGE", "Nothing would change; it is already so")


def new_values[S: BaseModel](payload: dict[str, Any], schema: type[S]) -> S:
    """What `only_changes` left to change, with what the user corrected on the card."""
    return schema.model_validate(
        {
            field: None if payload.get(field) == "" else payload.get(field)
            for field in payload.get("before") or {}
            if field in schema.model_fields
        }
    )
