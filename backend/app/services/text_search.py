"""Finds rows whose text holds every word of a query, whatever its case."""

from typing import Any

from sqlalchemy import ColumnElement, and_, func, or_


def split_words(query: str) -> list[str]:
    return query.lower().split()


def holds_words(words: list[str], *columns: Any) -> ColumnElement[bool]:
    """Every word is in one of the columns. "%" and "_" stand for themselves."""
    return and_(
        *(
            or_(*(func.lower(column).contains(word, autoescape=True) for column in columns))
            for word in words
        )
    )


def text_holds(words: list[str], *texts: str | None) -> bool:
    content = "\n".join(text.lower() for text in texts if text)
    return all(word in content for word in words)


def excerpt(text: str, words: list[str], length: int = 160) -> str:
    """The part of a text around its first hit, or its start without one."""
    flat = " ".join(text.split())
    lowered = flat.lower()
    hits = [at for at in (lowered.find(word) for word in words) if at >= 0]
    start = max(0, min(hits, default=0) - length // 4)
    if start:
        # From the start of a word, unless a single one fills the space before the hit.
        start = max(start, flat.find(" ", start, min(hits)) + 1)
    end = start + length
    return ("…" if start else "") + flat[start:end].rstrip() + ("…" if end < len(flat) else "")
