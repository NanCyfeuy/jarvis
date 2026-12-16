import hashlib
import math
import re
from datetime import UTC, datetime

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.memory import Memory
from app.services.common import ensure_utc

STOPWORDS: frozenset[str] = frozenset(
    {
        "the",
        "and",
        "for",
        "with",
        "that",
        "this",
        "from",
        "are",
        "was",
        "were",
        "have",
        "has",
        "had",
        "not",
        "but",
        "you",
        "your",
        "user",
        "prefers",
        "prefer",
        "like",
        "likes",
        "very",
        "just",
        "also",
        "into",
        "about",
        "can",
        "will",
        "should",
        "would",
        "could",
        "saya",
        "aku",
        "kamu",
        "anda",
        "yang",
        "dan",
        "di",
        "ke",
        "dari",
        "untuk",
        "dengan",
        "adalah",
        "tentang",
        "setiap",
        "pada",
        "ini",
        "itu",
        "juga",
        "atau",
        "tidak",
        "bisa",
        "akan",
        "sudah",
        "telah",
        "ada",
        "oleh",
        "sebagai",
        "dalam",
        "tolong",
        "suka",
        "biasanya",
        "hari",
    }
)


def normalize_memory_text(text: str) -> str:
    cleaned = re.sub(r"[^\w\s]", " ", (text or "").lower())
    return " ".join(cleaned.split())


def tokenize_text(text: str) -> list[str]:
    raw_tokens = [tok for tok in normalize_memory_text(text).split() if len(tok) >= 2]
    filtered = [tok for tok in raw_tokens if tok not in STOPWORDS]
    return filtered if filtered else raw_tokens


def char_ngrams(text: str, n: int = 3) -> list[str]:
    ngrams: list[str] = []
    for token in tokenize_text(text):
        if len(token) >= n:
            for idx in range(len(token) - n + 1):
                ngrams.append(token[idx : idx + n])
    return ngrams


def _hash_feature(feature: str, dim: int) -> tuple[int, float]:
    digest = hashlib.blake2b(feature.encode("utf-8"), digest_size=8).digest()
    val = int.from_bytes(digest, "little")
    idx = val % dim
    sign = 1.0 if ((val >> 63) & 1) == 0 else -1.0
    return idx, sign


def compute_local_embedding(
    text: str,
    tags: list[str] | None = None,
    dim: int = 64,
) -> list[float]:
    if dim <= 0:
        return []

    vec = [0.0] * dim

    for tok in tokenize_text(text):
        idx, sign = _hash_feature(f"w:{tok}", dim)
        vec[idx] += sign * 2.0
        if len(tok) >= 3:
            for pos in range(len(tok) - 2):
                g_idx, g_sign = _hash_feature(f"g:{tok[pos : pos + 3]}", dim)
                vec[g_idx] += g_sign * 1.0

    if tags:
        for tag in tags:
            for tok in tokenize_text(str(tag)):
                idx, sign = _hash_feature(f"w:{tok}", dim)
                vec[idx] += sign * 2.5
                if len(tok) >= 3:
                    for pos in range(len(tok) - 2):
                        g_idx, g_sign = _hash_feature(f"g:{tok[pos : pos + 3]}", dim)
                        vec[g_idx] += g_sign * 1.0

    norm = math.sqrt(sum(v * v for v in vec))
    if norm <= 0.0:
        return vec
    return [round(v / norm, 6) for v in vec]


def cosine_similarity(vec_a: list[float], vec_b: list[float]) -> float:
    if not vec_a or not vec_b or len(vec_a) != len(vec_b):
        return 0.0
    dot = sum(a * b for a, b in zip(vec_a, vec_b, strict=False))
    norm_a = math.sqrt(sum(a * a for a in vec_a))
    norm_b = math.sqrt(sum(b * b for b in vec_b))
    if norm_a <= 0.0 or norm_b <= 0.0:
        return 0.0
    sim = dot / (norm_a * norm_b)
    return max(0.0, min(1.0, sim))


def _extract_tags(memory: Memory) -> list[str]:
    raw_tags = memory.tags_json if isinstance(memory.tags_json, list) else []
    return [str(t).strip() for t in raw_tags if str(t).strip()]


def _extract_embedding(memory: Memory, tags: list[str], dim: int = 64) -> list[float]:
    raw = memory.embedding_json
    if (
        isinstance(raw, list)
        and len(raw) == dim
        and all(isinstance(x, (int, float)) and not isinstance(x, bool) for x in raw)
    ):
        return [float(x) for x in raw]
    return compute_local_embedding(memory.content or "", tags, dim=dim)


def rank_memories(
    query: str,
    memories: list[Memory],
    *,
    limit: int = 8,
    min_score: float = 0.05,
    now_utc: datetime | None = None,
) -> list[tuple[Memory, float]]:
    if not memories or not query or not query.strip() or limit <= 0:
        return []

    now = ensure_utc(now_utc) or datetime.now(UTC)
    q_tokens = list(dict.fromkeys(tokenize_text(query)))
    q_vec = compute_local_embedding(query)

    prepared: list[tuple[Memory, list[str], set[str], set[str]]] = []
    df: dict[str, int] = {}

    for mem in memories:
        tags = _extract_tags(mem)
        content_toks = set(tokenize_text(mem.content or ""))
        tag_toks: set[str] = set()
        for tag in tags:
            tag_toks.update(tokenize_text(tag))
        all_toks = content_toks | tag_toks
        for tok in all_toks:
            df[tok] = df.get(tok, 0) + 1
        prepared.append((mem, tags, all_toks, tag_toks))

    n_docs = len(memories)

    def _idf(token: str) -> float:
        return math.log((n_docs + 1) / (df.get(token, 0) + 1)) + 1.0

    total_q_idf = sum(_idf(t) for t in q_tokens)

    scored: list[tuple[Memory, float, float]] = []
    for mem, tags, all_toks, tag_toks in prepared:
        if q_tokens and total_q_idf > 0.0:
            matched_idf = sum(_idf(t) for t in q_tokens if t in all_toks)
            token_score = matched_idf / total_q_idf
        else:
            token_score = 0.0

        mem_vec = _extract_embedding(mem, tags)
        vec_score = cosine_similarity(q_vec, mem_vec)
        tag_boost = 1.0 if any(t in tag_toks for t in q_tokens) else 0.0

        updated = ensure_utc(mem.updated_at) or now
        age_days = max(0.0, (now - updated).total_seconds() / 86400.0)
        recency_boost = 1.0 / (1.0 + age_days / 30.0)

        score = (
            0.50 * token_score
            + 0.35 * vec_score
            + 0.10 * tag_boost
            + 0.05 * recency_boost
        )
        if (token_score > 0.0 or tag_boost > 0.0 or vec_score >= 0.25) and score >= min_score:
            scored.append((mem, score, updated.timestamp()))

    scored.sort(key=lambda item: (-item[1], -item[2]))
    return [(mem, score) for mem, score, _ in scored[:limit]]


_DEDUP_LEADING_PREFIXES: tuple[tuple[str, ...], ...] = (
    ("the", "user", "is"),
    ("the", "user"),
    ("user", "is"),
    ("user",),
    ("pengguna",),
    ("saya",),
    ("aku",),
    ("i", "am"),
    ("i",),
)


def _canonical_dedup_tokens(text: str) -> tuple[str, ...]:
    # Only sentence punctuation is dropped: symbols such as "-5", "C++", or emoji carry meaning.
    stripped_words = (word.strip(".,;:!?\"'()") for word in (text or "").lower().split())
    tokens = [word for word in stripped_words if word]
    if not tokens:
        return ()

    stripped = tokens
    for prefix in _DEDUP_LEADING_PREFIXES:
        prefix_len = len(prefix)
        if len(stripped) > prefix_len and tuple(stripped[:prefix_len]) == prefix:
            stripped = stripped[prefix_len:]
            break

    return tuple(stripped)


async def find_similar_memory(
    db: AsyncSession,
    user_id: str,
    content: str,
    *,
    category: str | None = None,
) -> tuple[Memory, float] | None:
    canon_a = _canonical_dedup_tokens(content)
    if not canon_a:
        return None

    stmt = select(Memory).where(
        Memory.user_id == user_id,
        Memory.is_active.is_(True),
    )
    if category is not None:
        stmt = stmt.where(Memory.category == category)
    stmt = stmt.order_by(Memory.updated_at.desc())

    result = await db.execute(stmt)
    candidates = list(result.scalars().all())
    if not candidates:
        return None

    for mem in candidates:
        if canon_a == _canonical_dedup_tokens(mem.content or ""):
            return mem, 1.0
    return None
