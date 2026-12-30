import re
import unicodedata

MAX_NAME_LENGTH = 24

# Invisible, but part of emoji and of some scripts.
_JOINERS = {"\u200c", "\u200d"}
_REMOVED = {"Cc", "Cf", "Cs", "Co"}


def clean_name(text: str) -> str | None:
    """A short name in one line, or None when nothing can be seen in it.

    Control and format characters go away: they could hide text or turn a line around.
    """
    line = re.sub(r"\s+", " ", text)
    kept = "".join(
        c for c in line if c in _JOINERS or unicodedata.category(c) not in _REMOVED
    ).strip()
    # Marks, spaces and joiners alone cannot be seen. A new emoji may still be unknown here.
    seen = any(c not in _JOINERS and unicodedata.category(c)[0] not in "MZ" for c in kept)
    return kept if seen else None
