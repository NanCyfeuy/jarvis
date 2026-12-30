"""What the assistant can do with the journal, whose text is private.

The text reaches the AI provider only when the user speaks about the journal. Otherwise the tool
that reads it is neither offered nor carried out, and the one that writes tells nothing of what
was there before.
"""

import re
from collections.abc import Iterable
from datetime import date
from typing import Any

from sqlalchemy.ext.asyncio import AsyncSession

from app.schemas.journal import WriteJournalPayload
from app.services.journal import add_to_day, read_days, take_back

READ_JOURNAL = "read_journal"
WRITE_JOURNAL = "write_journal"

_MOODS = "1 a hard day, 2 tired, 3 ordinary, 4 good, 5 happy"
JOURNAL_TOOLS: list[dict[str, Any]] = [
    {
        "name": READ_JOURNAL,
        "description": (
            "Read the user's private journal: the mood of each day "
            f"({_MOODS}) and what they wrote. The last 7 days without dates, at most 31 days. "
            "Use it only to answer a question about the journal or the mood."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "start": {"type": "string", "description": "First day (YYYY-MM-DD)"},
                "end": {"type": "string", "description": "Last day (YYYY-MM-DD)"},
            },
        },
    },
    {
        "name": WRITE_JOURNAL,
        "description": (
            "Write in the user's journal, only when they ask for it. The text goes below what "
            "the day already has."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "day": {"type": "string", "description": "Day (YYYY-MM-DD). Today if left out"},
                "mood": {"type": "integer", "description": _MOODS},
                "text": {"type": "string", "description": "What to write, in the user's words"},
            },
        },
    },
]

_MENTIONS = re.compile(
    r"\b(jurnal\w*|journal\w*|diary|diaries|diari\w*|buku harian\w*|catatan harian\w*"
    r"|mood\w*|suasana hati\w*)\b",
    re.IGNORECASE,
)
# The question before the last one still tells what "and the day before?" is about.
_LATEST_MESSAGES = 3


def speaks_of_journal(user_messages: Iterable[str]) -> bool:
    """Whether one of the latest messages of the user is about the journal."""
    return any(_MENTIONS.search(text) for text in list(user_messages)[-_LATEST_MESSAGES:])


async def read_journal(
    db: AsyncSession, user_id: str, start: date | None, end: date | None
) -> list[dict[str, Any]]:
    return [
        {"day": entry.day.isoformat(), "mood": entry.mood, "text": entry.text}
        for entry in await read_days(db, user_id, start, end)
    ]


async def run_write_journal(
    db: AsyncSession, user_id: str, payload: dict[str, Any]
) -> tuple[dict[str, Any], dict[str, Any], str, str]:
    req = WriteJournalPayload.model_validate(payload)
    undo = await add_to_day(db, user_id, req.day, req.mood, req.text)
    return {"day": undo["day"], "mood": req.mood}, undo, "journal", undo["day"]


async def undo_write_journal(
    db: AsyncSession, user_id: str, undo: dict[str, Any]
) -> tuple[str, str]:
    await take_back(db, user_id, undo)
    return "journal", undo["day"]
