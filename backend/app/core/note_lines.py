"""The line of a photo in the text of a note: `![photo](<id>)` gives it its place.

It is no text. Previews, searches and AI models get the note without it.
"""

import re
from typing import Any

from sqlalchemy import Text, func
from sqlalchemy.ext.compiler import compiles
from sqlalchemy.sql.compiler import SQLCompiler
from sqlalchemy.sql.functions import FunctionElement

_PATTERN = r"!\[photo\]\([0-9A-Za-z-]+\)"
_LINE = re.compile(_PATTERN)


def photo_line(photo_id: str) -> str:
    return f"![photo]({photo_id})"


def without_photo_lines(body: str) -> str:
    return "\n".join(line for line in body.split("\n") if not _LINE.fullmatch(line))


def mark_photo_lines(body: str) -> str:
    """Each line of a photo becomes "[photo]", for a reader who can not see it."""
    return "\n".join("[photo]" if _LINE.fullmatch(line) else line for line in body.split("\n"))


class sql_without_photo_lines(FunctionElement[str]):
    """The same inside a query. SQLite gets the function of the same name."""

    name = "without_photo_lines"
    type = Text()
    inherit_cache = True


# A mark starts a word and ends one, so that 2*3*4 and *.txt stay as they are.
# The app reads the marks by the same rules.
_BEFORE = r"""(?<![^\s(\[{"'“‘—–\-*~])"""
_AFTER = r"""(?=$|[\s)\]}"'”’—–\-*~]|[.,;:!?…]+(?:$|[\s)\]}"'”’*~]))"""
_MARKED = (
    r"\*\*(?![\s/]|\.\w)(.+?)(?<![\s/])\*\*(?!\*)",
    r"~~(?![\s/]|\.\w)(.+?)(?<![\s/])~~(?!~)",
    r"(?<!\*)\*(?![\s*/]|\.\w)(.+?)(?<![\s*/])\*(?!\*)",
)
_MARKS = re.compile(f"{_BEFORE}(?:{'|'.join(_MARKED)}){_AFTER}")


def without_marks(text: str) -> str:
    """The text without the marks of bold, italic and struck through words."""
    return _MARKS.sub(lambda found: without_marks(found[found.lastindex or 0]), text)


class sql_without_marks(FunctionElement[str]):
    """The same inside a query. SQLite gets the function of the same name."""

    name = "without_marks"
    type = Text()
    inherit_cache = True


@compiles(sql_without_marks)
@compiles(sql_without_photo_lines)
def _compile(element: FunctionElement[str], compiler: SQLCompiler, **kw: Any) -> str:
    return f"{element.name}({compiler.process(element.clauses, **kw)})"


@compiles(sql_without_photo_lines, "postgresql")
def _compile_postgresql(
    element: sql_without_photo_lines, compiler: SQLCompiler, **kw: Any
) -> str:
    # "n": "^" and "$" stand for the start and the end of each line.
    replaced = func.regexp_replace(*element.clauses, f"^{_PATTERN}$", "", "gn")
    return compiler.process(replaced, **kw)


@compiles(sql_without_marks, "postgresql")
def _compile_marks_postgresql(
    element: sql_without_marks, compiler: SQLCompiler, **kw: Any
) -> str:
    # One kind after the other: a choice of several would make the match greedy.
    [replaced] = element.clauses
    for marked in _MARKED:
        replaced = func.regexp_replace(
            replaced, f"{_BEFORE}{marked}{_AFTER}", "\\1", "gn"
        )
    return compiler.process(replaced, **kw)
