"""Keeps rows as JSON, so that what the assistant changed, deleted or made can be undone."""

from collections.abc import Sequence
from decimal import Decimal
from typing import Any

from fastapi import HTTPException, status
from fastapi.encoders import jsonable_encoder
from pydantic import TypeAdapter
from sqlalchemy import JSON, inspect, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import InstrumentedAttribute
from sqlalchemy.types import TypeDecorator

from app.core.database import Base

RESTORE_ROWS = "restore_rows"

type KeptRow = dict[str, Any]


def _keep(row: Base, state: str, fields: Sequence[str] | None) -> KeptRow:
    mapper = inspect(type(row))
    names = [column.key for column in mapper.column_attrs] if fields is None else fields
    return {
        "table": row.__tablename__,
        "key": [getattr(row, column.name) for column in mapper.primary_key],
        "state": state,
        "values": {name: _plain(getattr(row, name)) for name in names},
    }


def _plain(value: Any) -> Any:
    # A decimal as text, which loses nothing.
    return str(value) if isinstance(value, Decimal) else jsonable_encoder(value)


def changed(row: Base, *fields: str) -> KeptRow:
    """The fields as they are now, before they change."""
    return _keep(row, "changed", fields)


def deleted(row: Base) -> KeptRow:
    """A row that is about to be deleted."""
    return _keep(row, "deleted", None)


def made(row: Base, *used_by: InstrumentedAttribute[Any]) -> KeptRow:
    """A new row, which goes again, unless one of these links has come to use it."""
    links = [[link.class_.__tablename__, link.key] for link in used_by]
    return {**_keep(row, "made", ()), "used_by": links}


def undo_rows(
    rows: list[KeptRow], target_type: str, target_id: str | None, *, first_must_exist: bool = False
) -> dict[str, Any]:
    return {
        "undo_action": RESTORE_ROWS,
        "rows": rows,
        "first_must_exist": first_must_exist,
        "target_type": target_type,
        "target_id": target_id,
    }


def _impossible() -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_409_CONFLICT,
        detail={
            "code": "UNDO_NOT_POSSIBLE",
            "message": "What this belongs to has changed, so it cannot be put back",
            "details": {},
        },
    )


async def _read_values(
    db: AsyncSession, model: type[Base], values: dict[str, Any]
) -> dict[str, Any]:
    """The values as the columns take them. A link to a row that is gone is left empty."""
    columns = inspect(model).columns
    read: dict[str, Any] = {}
    for name, value in values.items():
        if name not in columns:
            continue
        column = columns[name]
        if value is not None and not isinstance(column.type, JSON):
            kind = column.type
            kind = kind.impl if isinstance(kind, TypeDecorator) else kind
            value = TypeAdapter(kind.python_type).validate_python(value)
            for link in column.foreign_keys:
                target = await db.scalar(select(link.column).where(link.column == value))
                if target is None and not column.nullable:
                    raise _impossible()
                value = target
        read[name] = value
    return read


async def _is_used(
    db: AsyncSession, models: dict[str, type[Base]], kept: KeptRow
) -> bool:
    for table, name in kept.get("used_by") or []:
        link = getattr(models[table], name)
        if await db.scalar(select(link).where(link == kept["key"][0]).limit(1)) is not None:
            return True
    return False


async def put_back(db: AsyncSession, user_id: str, undo: dict[str, Any]) -> None:
    """Undo what was kept. The first row is the one that counts, and the others belong to it."""
    rows: list[KeptRow] = undo["rows"]
    models = {mapper.class_.__tablename__: mapper.class_ for mapper in Base.registry.mappers}
    for place, kept in enumerate(rows):
        model = models[kept["table"]]
        row = await db.get(model, tuple(kept["key"]), populate_existing=True)
        if row is not None and getattr(row, "user_id", user_id) != user_id:
            continue
        if place == 0 and row is None and undo.get("first_must_exist"):
            raise _impossible()
        if kept["state"] == "made":
            if row is not None and not await _is_used(db, models, kept):
                await db.delete(row)
        elif (row is None) == (kept["state"] == "deleted"):
            try:
                values = await _read_values(db, model, kept["values"])
                async with db.begin_nested():
                    if row is None:
                        db.add(model(**values))
                    else:
                        for name, value in values.items():
                            setattr(row, name, value)
            except (HTTPException, IntegrityError) as error:
                if place == 0:
                    raise _impossible() from error
        await db.flush()
