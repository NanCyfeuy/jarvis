import json
import math
import sqlite3
from collections.abc import AsyncGenerator
from pathlib import Path
from typing import Any

import pytest
from cryptography.fernet import Fernet
from httpx import ASGITransport, AsyncClient

from app.core.config import Settings
from app.core.database import build_engine, build_session_factory
from app.main import create_app
from app.services.context_builder import build_chat_messages
from app.services.llm_adapter import LLMResponse, LLMToolCall, LLMUsage
from tests.conftest import copy_migrated_db


def _run_alembic_upgrade(db_path: Path) -> None:
    copy_migrated_db(db_path)


async def _make_client(
    db_path: Path,
    *,
    allow_signup: bool = False,
) -> AsyncGenerator[tuple[AsyncClient, Settings], None]:
    _run_alembic_upgrade(db_path)
    cfg = Settings(
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="unit-test-signing-material-minimum-32-chars",
        jarvis_encryption_key=Fernet.generate_key().decode("utf-8"),
        allow_signup=allow_signup,
    )
    application = create_app(settings=cfg)
    try:
        async with AsyncClient(
            transport=ASGITransport(app=application),
            base_url="http://testserver",
        ) as client:
            yield client, cfg
    finally:
        db_engine = getattr(application.state, "db_engine", None)
        if db_engine is not None:
            await db_engine.dispose()


async def _setup_owner(client: AsyncClient) -> tuple[dict[str, str], str]:
    resp = await client.post(
        "/api/v1/auth/setup",
        json={
            "email": "owner@example.com",
            "username": "owner",
            "password": "OwnerPassword123!",
        },
    )
    assert resp.status_code == 201
    data = resp.json()
    return {"Authorization": f"Bearer {data['access_token']}"}, data["user"]["id"]


async def _register_user(
    client: AsyncClient, email: str, username: str
) -> tuple[dict[str, str], str]:
    resp = await client.post(
        "/api/v1/auth/register",
        json={
            "email": email,
            "username": username,
            "password": "OtherPassword123!",
        },
    )
    assert resp.status_code == 201
    data = resp.json()
    return {"Authorization": f"Bearer {data['access_token']}"}, data["user"]["id"]


def test_local_embedding_and_cosine_similarity_properties() -> None:
    from app.services.memory_retrieval import (
        compute_local_embedding,
        cosine_similarity,
    )

    v1 = compute_local_embedding("Suka minum kopi hitam pagi hari", ["coffee"])
    v2 = compute_local_embedding("Biasanya ngopi hitam setiap pagi", ["coffee"])
    v3 = compute_local_embedding("Jadwal servis motor bulanan di bengkel", ["vehicle"])

    assert len(v1) == 64
    norm1 = math.sqrt(sum(x * x for x in v1))
    assert abs(norm1 - 1.0) < 1e-4

    sim_close = cosine_similarity(v1, v2)
    sim_far = cosine_similarity(v1, v3)
    assert sim_close > sim_far
    assert sim_close > 0.35


@pytest.mark.anyio
async def test_create_and_update_memory_persists_embedding_and_deduplicates(
    tmp_path: Path,
) -> None:
    db_path = tmp_path / "memory_dedup.db"
    async for client, _cfg in _make_client(db_path):
        headers, _uid = await _setup_owner(client)

        m1 = await client.post(
            "/api/v1/memories",
            headers=headers,
            json={
                "category": "persistent",
                "content": "Suka kopi hitam tanpa gula setiap pagi",
                "tags": ["coffee"],
            },
        )
        assert m1.status_code == 201, m1.text
        id1 = m1.json()["id"]

        with sqlite3.connect(db_path) as conn:
            raw_emb = conn.execute(
                "SELECT embedding_json FROM memories WHERE id = ?", (id1,)
            ).fetchone()[0]
        emb1 = json.loads(raw_emb)
        assert isinstance(emb1, list) and len(emb1) == 64

        # Near-duplicate phrasing with punctuation and extra tag -> deduplicates & merges tags
        m_dup = await client.post(
            "/api/v1/memories",
            headers=headers,
            json={
                "category": "persistent",
                "content": "Suka kopi hitam tanpa gula setiap pagi!",
                "tags": ["morning", "coffee"],
            },
        )
        assert m_dup.status_code == 201, m_dup.text
        assert m_dup.json()["id"] == id1
        assert set(m_dup.json()["tags"]) == {"coffee", "morning"}

        all_mems = await client.get("/api/v1/memories", headers=headers)
        assert all_mems.json()["total"] == 1

        # Updating content recomputes embedding_json
        upd = await client.patch(
            f"/api/v1/memories/{id1}",
            headers=headers,
            json={"content": "Fokus kerja mendalam sebelum jam 10 pagi"},
        )
        assert upd.status_code == 200
        with sqlite3.connect(db_path) as conn:
            raw_emb_after = conn.execute(
                "SELECT embedding_json FROM memories WHERE id = ?", (id1,)
            ).fetchone()[0]
        assert json.loads(raw_emb_after) != emb1

        # Inactive memory is NOT deduplicated against active ones
        m_inactive = await client.post(
            "/api/v1/memories",
            headers=headers,
            json={
                "category": "persistent",
                "content": "Fokus kerja mendalam sebelum jam 10 pagi",
                "is_active": False,
            },
        )
        assert m_inactive.status_code == 201
        assert m_inactive.json()["id"] != id1


@pytest.mark.anyio
async def test_memories_search_endpoint_ranks_by_hybrid_relevance(tmp_path: Path) -> None:
    db_path = tmp_path / "memory_search.db"
    async for client, _cfg in _make_client(db_path):
        headers, _uid = await _setup_owner(client)

        await client.post(
            "/api/v1/memories",
            headers=headers,
            json={
                "category": "persistent",
                "content": "Catatan belanja bulanan sabun dan beras",
                "tags": ["home"],
            },
        )
        best = await client.post(
            "/api/v1/memories",
            headers=headers,
            json={
                "category": "persistent",
                "content": "Backend FastAPI memakai SQLite lokal dan Alembic migrasi",
                "tags": ["fastapi", "backend", "sqlite"],
            },
        )
        assert best.status_code == 201
        best_id = best.json()["id"]

        await client.post(
            "/api/v1/memories",
            headers=headers,
            json={
                "category": "contextual",
                "content": "Kemarin baca artikel singkat tentang Python backend",
                "tags": ["reading"],
            },
        )
        await client.post(
            "/api/v1/memories",
            headers=headers,
            json={
                "category": "persistent",
                "content": "FastAPI SQLite lama yang sudah tidak aktif",
                "tags": ["fastapi"],
                "is_active": False,
            },
        )

        search_resp = await client.get(
            "/api/v1/memories/search",
            headers=headers,
            params={"q": "migrasi sqlite fastapi backend"},
        )
        assert search_resp.status_code == 200, search_resp.text
        body = search_resp.json()
        assert body["total"] >= 1
        assert body["items"][0]["id"] == best_id
        assert body["items"][0]["score"] > 0
        # Scores strictly non-increasing and inactive memory excluded
        scores = [item["score"] for item in body["items"]]
        assert scores == sorted(scores, reverse=True)
        assert all(item["is_active"] is True for item in body["items"])

        cat_resp = await client.get(
            "/api/v1/memories/search",
            headers=headers,
            params={"q": "backend", "category": "contextual"},
        )
        assert cat_resp.status_code == 200
        assert all(item["category"] == "contextual" for item in cat_resp.json()["items"])


@pytest.mark.anyio
async def test_context_builder_injects_top_ranked_memories_first(tmp_path: Path) -> None:
    db_path = tmp_path / "context_rank.db"
    async for client, cfg in _make_client(db_path):
        headers, uid = await _setup_owner(client)

        conv = await client.post("/api/v1/conversations", headers=headers, json={"title": "Test"})
        conv_id = conv.json()["id"]

        # Create target memory FIRST (older), then a newer weak single-word distractor
        await client.post(
            "/api/v1/memories",
            headers=headers,
            json={
                "category": "persistent",
                "content": "Alergi kacang tanah dan udang laut",
                "tags": ["health", "allergy"],
            },
        )
        await client.post(
            "/api/v1/memories",
            headers=headers,
            json={
                "category": "contextual",
                "content": "Kemarin makan siang biasa di kantor",
                "tags": ["daily"],
            },
        )
        for idx in range(4):
            await client.post(
                "/api/v1/memories",
                headers=headers,
                json={
                    "category": "contextual",
                    "content": f"Catatan proyek desain UI halaman ke-{idx + 1}",
                    "tags": ["design"],
                },
            )
        await client.post(
            "/api/v1/memories",
            headers=headers,
            json={
                "category": "persistent",
                "content": "Alergi susu sapi (tidak aktif)",
                "tags": ["allergy"],
                "is_active": False,
            },
        )

        engine = build_engine(cfg, create_dir=False)
        session_factory = build_session_factory(engine)
        try:
            async with session_factory() as db:
                msgs = await build_chat_messages(
                    db,
                    uid,
                    conv_id,
                    user_message="Tolong rekomendasikan makan malam bebas alergi kacang dan udang",
                )
        finally:
            await engine.dispose()

        system_prompt = msgs[0]["content"]
        assert "Relevant Contextual & Persistent Memories:" in system_prompt
        mem_block = system_prompt.split("Relevant Contextual & Persistent Memories:\n", 1)[1]
        first_mem_line = mem_block.splitlines()[0]
        assert "Alergi kacang tanah dan udang laut" in first_mem_line
        assert "Alergi susu sapi" not in system_prompt


@pytest.mark.anyio
async def test_implicit_memory_extraction_skips_near_duplicate_proposals(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    from app.api.v1 import conversations as conversations_api

    db_path = tmp_path / "implicit_dedup.db"
    async for client, _cfg in _make_client(db_path):
        headers, _uid = await _setup_owner(client)

        await client.put(
            "/api/v1/llm-configs/smart",
            headers=headers,
            json={"provider": "ollama", "model_name": "stub-smart", "base_url": "http://127.0.0.1:1"},
        )
        await client.put(
            "/api/v1/llm-configs/fast",
            headers=headers,
            json={"provider": "ollama", "model_name": "stub-fast", "base_url": "http://127.0.0.1:1"},
        )
        await client.post(
            "/api/v1/memories",
            headers=headers,
            json={
                "category": "persistent",
                "content": "User prefers morning deep work before 10am",
                "tags": ["schedule"],
            },
        )

        async def _fake_call_llm(config: Any, *_args: Any, **_kwargs: Any) -> LLMResponse:
            if config.slot == "smart":
                return LLMResponse(
                    content="Noted! I will keep your morning focus block protected.",
                    tool_calls=[],
                    usage=LLMUsage(model="stub-smart"),
                )
            # Fast slot returns 1 near-duplicate + 1 genuinely new memory
            extracted = json.dumps(
                {
                    "candidates": [
                        {
                            "category": "persistent",
                            "content": "Prefers morning deep work before 10am.",
                            "tags": ["work"],
                        },
                        {
                            "category": "persistent",
                            "content": "Uses Infinix Android phone for daily testing",
                            "tags": ["device"],
                        },
                    ]
                }
            )
            return LLMResponse(
                content=extracted,
                tool_calls=[],
                usage=LLMUsage(model="stub-fast"),
            )

        monkeypatch.setattr(conversations_api, "call_llm", _fake_call_llm)

        conv = await client.post("/api/v1/conversations", headers=headers, json={"title": "Chat"})
        conv_id = conv.json()["id"]

        stream_resp = await client.post(
            f"/api/v1/conversations/{conv_id}/messages",
            headers=headers,
            json={"content": "I work best before 10am and test on my Infinix phone"},
        )
        assert stream_resp.status_code == 200, stream_resp.text

        proposals_resp = await client.get(
            "/api/v1/actions", headers=headers, params={"status": "pending"}
        )
        assert proposals_resp.status_code == 200
        proposals = proposals_resp.json()["items"]
        assert len(proposals) == 1
        assert "Infinix" in proposals[0]["payload"]["content"]


@pytest.mark.anyio
@pytest.mark.parametrize(("tool", "expected"), [("record_workout", 0), ("list_tasks", 1)])
async def test_a_request_for_a_change_is_not_proposed_as_memory(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, tool: str, expected: int
) -> None:
    async for client, _cfg in _make_client(tmp_path / "change.db"):
        headers, _uid = await _setup_owner(client)
        for slot in ("smart", "fast"):
            await client.put(
                f"/api/v1/llm-configs/{slot}",
                headers=headers,
                json={"provider": "ollama", "model_name": slot, "base_url": "http://127.0.0.1:1"},
            )
        from app.api.v1 import conversations as conversations_api

        # The tool fails without arguments, which changes nothing about the request.
        call = LLMToolCall(id="c1", name=tool, arguments={})

        async def _fake_call_llm(
            config: Any, messages: Any, *_args: Any, _call: LLMToolCall = call, **_kwargs: Any
        ) -> LLMResponse:
            usage = LLMUsage(model="stub")
            if config.slot == "smart":
                turn = [] if messages[-1]["role"] == "tool" else [_call]
                return LLMResponse(content="Which one?", tool_calls=turn, usage=usage)
            content = json.dumps({"candidates": [{"content": "Did 3 sets of 12 push-ups"}]})
            return LLMResponse(content=content, tool_calls=[], usage=usage)

        monkeypatch.setattr(conversations_api, "call_llm", _fake_call_llm)
        conv = (await client.post("/api/v1/conversations", headers=headers, json={})).json()
        sent = await client.post(
            f"/api/v1/conversations/{conv['id']}/messages",
            headers=headers,
            json={"content": "Today 3 sets of 12 push-ups"},
        )
        assert sent.status_code == 200, sent.text
        pending = await client.get("/api/v1/actions", headers=headers, params={"status": "pending"})
        assert len(pending.json()["items"]) == expected


@pytest.mark.anyio
async def test_memory_search_and_dedup_cross_user_isolation(tmp_path: Path) -> None:
    db_path = tmp_path / "memory_isolation.db"
    async for client, _cfg in _make_client(db_path, allow_signup=True):
        headers_a, _uid_a = await _setup_owner(client)
        headers_b, _uid_b = await _register_user(client, "bob@example.com", "bob")

        mem_a = await client.post(
            "/api/v1/memories",
            headers=headers_a,
            json={
                "category": "persistent",
                "content": "Kode brankas pribadi warna biru tua",
                "tags": ["private"],
            },
        )
        assert mem_a.status_code == 201

        # User B creating identical text must get their own memory ID (never merge with User A!)
        mem_b = await client.post(
            "/api/v1/memories",
            headers=headers_b,
            json={
                "category": "persistent",
                "content": "Kode brankas pribadi warna biru tua",
                "tags": ["private"],
            },
        )
        assert mem_b.status_code == 201
        assert mem_b.json()["id"] != mem_a.json()["id"]

        search_b = await client.get(
            "/api/v1/memories/search",
            headers=headers_b,
            params={"q": "brankas pribadi"},
        )
        assert search_b.status_code == 200
        assert all(item["id"] != mem_a.json()["id"] for item in search_b.json()["items"])
