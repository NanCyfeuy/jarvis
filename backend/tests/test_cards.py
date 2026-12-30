"""Flash cards: the schedule, decks, reviews by the local day, cards from a note, the tools."""

import json
import sqlite3
from contextlib import asynccontextmanager
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

import pytest
from cryptography.fernet import Fernet
from httpx import AsyncClient

from app.core.database import build_engine, build_session_factory
from app.schemas.card import AnswerCard
from app.services import card as service
from app.services.autonomy import approve_action_proposal, undo_action_proposal
from app.services.backup import create_backup, stage_restore
from app.services.fsrs import CardMemory, Rating, review
from app.services.tools import dispatch_tool_call
from tests.conftest import TEST_POSTGRES_URL
from tests.test_backup import _MIGRATIONS, _PASSWORD
from tests.test_core_crud import _make_client, _register_user, _setup_owner
from tests.test_finance_wallet_budgets import _run_alembic
from tests.test_vision import _configure_slot, _VisionProviderStub

BASE = "/api/v1/cards"
Headers = dict[str, str]
_client = asynccontextmanager(_make_client)
AGAIN, HARD, GOOD, EASY = Rating


def _code(response: Any) -> str:
    return response.json()["error"]["code"]


async def _deck(
    client: AsyncClient, headers: Headers, name: str = "Statistika", **more: Any
) -> str:
    response = await client.post(f"{BASE}/decks", headers=headers, json={"name": name, **more})
    assert response.status_code == 201, response.text
    return response.json()["id"]


async def _add(
    client: AsyncClient, headers: Headers, deck: str, *questions: str, **more: Any
) -> list[dict[str, Any]]:
    response = await client.post(
        f"{BASE}/decks/{deck}/cards",
        headers=headers,
        json={"items": [{"question": q, "answer": f"A of {q}"} for q in questions], **more},
    )
    assert response.status_code == 201, response.text
    return response.json()["items"]


async def _zone(client: AsyncClient, headers: Headers, zone: str) -> None:
    response = await client.patch("/api/v1/preferences", headers=headers, json={"timezone": zone})
    assert response.status_code == 200, response.text


# The published values are those of py-fsrs 6, tests/test_basic.py: test_review_card and
# test_memo_state.
def test_the_schedule_gives_the_published_intervals() -> None:
    memory, days, found = CardMemory(), 0, []
    for rating in [GOOD] * 6 + [AGAIN] * 2 + [GOOD] * 5:
        memory, interval = review(memory, rating, days)
        days = interval.days
        found.append(days)
    assert found == [0, 2, 11, 46, 163, 498, 0, 0, 2, 4, 7, 12, 21]


def test_the_schedule_gives_the_published_memory() -> None:
    memory = CardMemory()
    for rating, days in zip([AGAIN] + [GOOD] * 5, [0, 0, 1, 3, 8, 21], strict=True):
        memory, _ = review(memory, rating, days)
    assert memory.stability == pytest.approx(53.62691, abs=1e-4)
    assert memory.difficulty == pytest.approx(6.3574867, abs=1e-4)


def test_a_new_card_is_learnt_in_steps() -> None:
    def minutes(memory: CardMemory) -> list[float]:
        return [review(memory, rating, 0)[1].total_seconds() / 60 for rating in Rating]

    day = 24 * 60
    assert minutes(CardMemory()) == [1, 6, 10, 8 * day]
    second, _ = review(CardMemory(), GOOD, 0)
    assert minutes(second)[:3] == [1, 10, 2 * day]
    known, _ = review(second, GOOD, 0)
    assert known.step is None
    forgotten, interval = review(known, AGAIN, 2)
    assert (forgotten.is_relearning, interval) == (True, timedelta(minutes=10))
    assert minutes(forgotten)[:2] == [10, 15]
    back, interval = review(forgotten, GOOD, 0)
    assert (back.is_relearning, back.step) == (False, None) and interval.days >= 1


def test_the_schedule_stays_within_its_limits() -> None:
    memory, days = CardMemory(), 0
    for _ in range(40):
        memory, interval = review(memory, EASY, days)
        days = interval.days
    assert days == 36_500 and memory.difficulty == 1
    for _ in range(60):
        memory, interval = review(memory, AGAIN, 400)
    assert interval == timedelta(minutes=10)
    assert memory.stability is not None and memory.stability >= 0.001
    assert memory.difficulty is not None and memory.difficulty <= 10


async def test_decks_and_cards_can_be_written_changed_and_deleted(tmp_path: Path) -> None:
    async with _client(tmp_path / "cards.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        empty = (await client.get(f"{BASE}/decks", headers=headers)).json()
        assert (empty["items"], empty["due"], empty["remind_time"]) == ([], 0, None)
        assert [day["due"] for day in empty["days"]] == [0] * 7

        deck = await _deck(client, headers, "  Statistika ", course=" Statistika 2 ")
        await _deck(client, headers, "anatomi")
        first, second = await _add(client, headers, deck, " Q1 ", "50% of a_b?")
        assert (first["question"], first["reviews"]) == ("Q1", 0)
        listed = (await client.get(f"{BASE}/decks", headers=headers)).json()
        assert [(d["name"], d["course"], d["cards"], d["due"]) for d in listed["items"]] == [
            ("anatomi", None, 0, 0),
            ("Statistika", "Statistika 2", 2, 2),
        ]
        assert listed["due"] == 2

        url = f"{BASE}/{first['id']}"
        changed = await client.patch(url, headers=headers, json={"answer": "New"})
        assert (changed.json()["question"], changed.json()["answer"]) == ("Q1", "New")
        assert (await client.patch(url, headers=headers, json={"answer": " "})).status_code == 422
        renamed = await client.patch(
            f"{BASE}/decks/{deck}", headers=headers, json={"name": "Stat", "course": None}
        )
        assert (renamed.json()["name"], renamed.json()["course"]) == ("Stat", None)
        assert (await client.delete(url, headers=headers)).status_code == 204
        cards = (await client.get(f"{BASE}/decks/{deck}", headers=headers)).json()
        assert [card["id"] for card in cards["items"]] == [second["id"]]

        assert (await client.delete(f"{BASE}/decks/{deck}", headers=headers)).status_code == 204
        gone = await client.get(f"{BASE}/decks/{deck}", headers=headers)
        assert (gone.status_code, _code(gone)) == (404, "DECK_NOT_FOUND")
        gone = await client.patch(f"{BASE}/{second['id']}", headers=headers, json={"question": "Q"})
        assert (gone.status_code, _code(gone)) == (404, "CARD_NOT_FOUND")


async def test_what_is_too_much_is_refused_as_a_whole(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async with _client(tmp_path / "cards.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        for body in ({"name": " "}, {"name": "a" * 101}, {"name": "a", "course": "a" * 101}):
            response = await client.post(f"{BASE}/decks", headers=headers, json=body)
            assert response.status_code == 422, body
        deck = await _deck(client, headers)
        good = {"question": "Q", "answer": "A" * 4_000}
        bad: list[list[dict[str, str]]] = [
            [],
            [good, {"question": "", "answer": "A"}],
            [{"question": "Q", "answer": "A" * 4_001}],
            [good] * 51,
        ]
        for items in bad:
            response = await client.post(
                f"{BASE}/decks/{deck}/cards", headers=headers, json={"items": items}
            )
            assert response.status_code == 422
        monkeypatch.setattr(service, "MAX_CARDS_PER_DECK", 2)
        await _add(client, headers, deck, "1")
        full = await client.post(
            f"{BASE}/decks/{deck}/cards", headers=headers, json={"items": [good] * 2}
        )
        assert (full.status_code, _code(full)) == (400, "DECK_FULL")
        listed = (await client.get(f"{BASE}/decks", headers=headers)).json()
        assert listed["items"][0]["cards"] == 1


async def test_the_shown_interval_is_the_stored_one(tmp_path: Path) -> None:
    async with _client(tmp_path / "cards.db") as (client, cfg):
        headers, user_id = await _setup_owner(client)
        # Seven hours before UTC in Jakarta: 18:00 UTC is 01:00 on the next day.
        await _zone(client, headers, "Asia/Jakarta")
        deck = await _deck(client, headers)
        card = (await _add(client, headers, deck, "Q"))[0]
        engine = build_engine(cfg)
        async with build_session_factory(engine)() as db:

            async def answer(rating: str, now: datetime, *, seen: datetime | None = None) -> Any:
                """Answers the card, and returns what its button said and what came of it."""
                asked = await service.get_review(db, user_id, deck, now=seen or now)
                shown = {a.rating: (a.minutes, a.days) for a in asked.items[0].answers}
                assert list(shown) == ["again", "hard", "good", "easy"]
                req = AnswerCard.model_validate(
                    {
                        "rating": rating,
                        "asked_at": asked.asked_at,
                        "reviews": asked.items[0].reviews,
                    }
                )
                out = await service.answer_card(db, user_id, card["id"], req, now=now)
                return shown[rating], out.due_at

            async def due(now: datetime) -> int:
                return (await service.get_review(db, user_id, now=now)).due

            start = datetime(2030, 5, 1, 13, 0, tzinfo=UTC)  # 20:00 on the first of May
            assert await answer("good", start) == ((10, None), start + timedelta(minutes=10))
            # A step of minutes still counts for today.
            assert await due(start) == 1
            later = start + timedelta(minutes=10)
            shown, due_at = await answer("good", later)
            # Two days on, from midnight in Jakarta.
            assert (shown, due_at) == ((None, 2), datetime(2030, 5, 2, 17, 0, tzinfo=UTC))
            assert await due(datetime(2030, 5, 2, 16, 59, tzinfo=UTC)) == 0
            assert await due(datetime(2030, 5, 2, 17, 0, tzinfo=UTC)) == 1

            # The page was opened before midnight, and the answer came after it.
            seen = datetime(2030, 5, 3, 16, 59, tzinfo=UTC)
            shown, due_at = await answer("easy", seen + timedelta(minutes=2), seen=seen)
            assert shown[1] is not None
            assert due_at == datetime(2030, 5, 3, 17, 0, tzinfo=UTC) + timedelta(days=shown[1])
        await engine.dispose()


async def test_an_answer_counts_once(tmp_path: Path) -> None:
    async with _client(tmp_path / "cards.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        deck = await _deck(client, headers)
        await _add(client, headers, deck, "First", "Second")
        await _deck(client, headers, "Other")
        found = (await client.get(f"{BASE}/review", headers=headers)).json()
        assert found["due"] == 2
        assert [card["question"] for card in found["items"]] == ["First", "Second"]
        card = found["items"][0]
        body = {"rating": "easy", "asked_at": found["asked_at"], "reviews": card["reviews"]}
        url = f"{BASE}/{card['id']}/answer"
        done = await client.post(url, headers=headers, json=body)
        assert (done.status_code, done.json()["reviews"]) == (200, 1)
        again = await client.post(url, headers=headers, json=body)
        assert (again.status_code, _code(again)) == (409, "CARD_ALREADY_ANSWERED")
        wrong = await client.post(url, headers=headers, json=body | {"rating": "perfect"})
        assert wrong.status_code == 422
        rest = await client.get(f"{BASE}/review", headers=headers, params={"deck_id": deck})
        assert [item["question"] for item in rest.json()["items"]] == ["Second"]


async def test_the_reminder_knows_how_many_cards_wait(tmp_path: Path) -> None:
    async with _client(tmp_path / "cards.db") as (client, cfg):
        headers, user_id = await _setup_owner(client)
        await _zone(client, headers, "Asia/Makassar")
        deck = await _deck(client, headers)
        cards = await _add(client, headers, deck, "1", "2", "3")
        url = f"{BASE}/settings"
        for wrong in ("24:00", "7:00", ""):
            assert (
                await client.put(url, headers=headers, json={"remind_time": wrong})
            ).status_code == 422
        stored = await client.put(url, headers=headers, json={"remind_time": "19:30"})
        assert stored.json()["remind_time"] == "19:30"

        engine = build_engine(cfg)
        async with build_session_factory(engine)() as db:
            # The evening of the third in Makassar.
            now = datetime(2030, 5, 3, 14, 0, tzinfo=UTC)
            for card, rating in zip(cards, ("easy", "good", "easy"), strict=True):
                req = AnswerCard(rating=rating, asked_at=now, reviews=0)
                await service.answer_card(db, user_id, card["id"], req, now=now)
            found = await service.get_overview(db, user_id, now=now)
            assert found.today.isoformat() == "2030-05-03"
            assert [day.due for day in found.days] == [1] * 7
            later = await service.get_overview(db, user_id, now=now + timedelta(days=2))
            assert [day.due for day in later.days] == [1] * 6 + [3]
        await engine.dispose()
        off = await client.put(url, headers=headers, json={"remind_time": None})
        assert off.json()["remind_time"] is None


async def test_another_user_has_no_access(tmp_path: Path) -> None:
    async for client, _cfg in _make_client(tmp_path / "cards.db", allow_signup=True):
        headers, _uid = await _setup_owner(client)
        other, _other_id = await _register_user(client, "b@example.com", "user_b")
        deck = await _deck(client, headers)
        card = (await _add(client, headers, deck, "Q"))[0]
        note = await client.post("/api/v1/notes", headers=headers, json={"body": "text"})
        note_id = note.json()["id"]
        own = await _deck(client, other, "Mine")
        item = {"question": "Q", "answer": "A"}
        answer = {"rating": "good", "asked_at": card["due_at"], "reviews": 0}
        for method, path, body in (
            ("GET", f"/decks/{deck}", None),
            ("PATCH", f"/decks/{deck}", {"name": "x"}),
            ("DELETE", f"/decks/{deck}", None),
            ("POST", f"/decks/{deck}/cards", {"items": [item]}),
            ("POST", f"/decks/{own}/cards", {"items": [item], "note_id": note_id}),
            ("GET", f"/review?deck_id={deck}", None),
            ("PATCH", f"/{card['id']}", {"question": "x"}),
            ("DELETE", f"/{card['id']}", None),
            ("POST", f"/{card['id']}/answer", answer),
            ("POST", f"/from-note/{note_id}", None),
        ):
            response = await client.request(method, BASE + path, headers=other, json=body)
            assert response.status_code == 404, (method, path)
        assert (await client.get(f"{BASE}/review", headers=other)).json()["due"] == 0
        assert (await client.get(f"{BASE}/decks")).status_code == 401


async def test_the_ai_makes_cards_that_are_not_stored(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async with _client(tmp_path / "cards.db") as (client, _):
        headers, _uid = await _setup_owner(client)

        async def write(**fields: str) -> str:
            return (await client.post("/api/v1/notes", headers=headers, json=fields)).json()["id"]

        note = await write(title="Regresi", body="# Ide\n- [ ] Galat acak menyebar normal")
        url = f"{BASE}/from-note/{note}"
        missing = await client.post(url, headers=headers)
        assert (missing.status_code, _code(missing)) == (503, "LLM_NOT_CONFIGURED")
        await _configure_slot(client, headers, "openai")

        whole = {"question": " Bagaimana galat menyebar? ", "answer": "Normal"}
        reply = json.dumps({"cards": [whole, {"question": "Half"}, "text", whole | {"answer": ""}]})
        stub = _VisionProviderStub(monkeypatch, f"```json\n{reply}\n```")
        made = await client.post(url, headers=headers)
        assert made.status_code == 200, made.text
        assert made.json()["items"] == [
            {"question": "Bagaimana galat menyebar?", "answer": "Normal"}
        ]
        assert "Ide\\nGalat acak" in json.dumps(stub.bodies[0])
        assert (await client.get(f"{BASE}/decks", headers=headers)).json()["items"] == []

        empty = await client.post(f"{BASE}/from-note/{await write()}", headers=headers)
        assert (empty.status_code, _code(empty)) == (400, "NOTE_WITHOUT_TEXT")
        for text in ("Sorry, no.", "[]", '{"cards": 3}'):
            _VisionProviderStub(monkeypatch, text)
            failed = await client.post(url, headers=headers)
            assert (failed.status_code, _code(failed)) == (502, "NO_CARDS_MADE")

        # A card names its note, and outlives it.
        deck = await _deck(client, headers)
        await _add(client, headers, deck, "Q", note_id=note)
        found = (await client.get(f"{BASE}/review", headers=headers)).json()["items"][0]
        assert (found["note_id"], found["note"]) == (note, "Regresi")
        await client.delete(f"/api/v1/notes/{note}", headers=headers)
        found = (await client.get(f"{BASE}/review", headers=headers)).json()["items"][0]
        assert (found["note_id"], found["note"]) == (None, None)


async def test_the_assistant_asks_before_it_adds_cards(tmp_path: Path) -> None:
    async with _client(tmp_path / "cards.db") as (client, cfg):
        headers, user_id = await _setup_owner(client)
        engine = build_engine(cfg)
        async with build_session_factory(engine)() as db:

            async def call(tool: str, **arguments: Any) -> Any:
                return await dispatch_tool_call(db, user_id, tool_name=tool, arguments=arguments)

            card = {"question": "Q", "answer": "A"}
            asked = await call("add_cards", deck="Biologi", cards=[card, card])
            assert asked.proposal.status == "pending"
            assert asked.proposal.payload == {"deck": "Biologi", "cards": [card, card]}
            assert (await call("list_card_decks")).output["items"] == []
            for wrong in (
                {"deck": "Biologi", "cards": [{"question": "Q"}]},
                {"deck": "Biologi", "cards": []},
                {"deck": "Biologi", "cards": [card], "note_id": "missing"},
            ):
                assert (await call("add_cards", **wrong)).state == "failed"

            done = await approve_action_proposal(db, user_id, asked.proposal.id)
            assert done.can_undo
            deck_id = done.result["deck_id"]
            more = await call("add_cards", deck="biologi", cards=[card])
            done = await approve_action_proposal(db, user_id, more.proposal.id)
            assert done.result["deck_id"] == deck_id
            listed = (await call("list_card_decks")).output
            assert [(d["name"], d["cards"], d["due"]) for d in listed["items"]] == [
                ("Biologi", 3, 3)
            ]
            read = await call("read_card_deck", deck_id=deck_id, limit=2)
            assert [c["question"] for c in read.output["cards"]] == ["Q", "Q"]
            assert (await call("read_card_deck", deck_id="missing")).state == "failed"

            # An undo takes away its own cards, and a deck only once it is empty.
            await undo_action_proposal(db, user_id, asked.proposal.id)
            listed = (await call("list_card_decks")).output
            assert [d["cards"] for d in listed["items"]] == [1]
        await engine.dispose()


@pytest.mark.skipif(bool(TEST_POSTGRES_URL), reason="needs SQLite files")
async def test_a_backup_holds_the_cards(tmp_path: Path) -> None:
    path = tmp_path / "cards.db"
    async with _client(path) as (client, cfg):
        headers, _uid = await _setup_owner(client)
        await _add(client, headers, await _deck(client, headers, "Bio"), "Q")
        key = cfg.jarvis_encryption_key
    backup = create_backup(path, key, _PASSWORD)
    phone = tmp_path / "phone" / "jarvis.db"
    phone.parent.mkdir()
    stage_restore(backup, _PASSWORD, phone, Fernet.generate_key().decode(), _MIGRATIONS)
    with sqlite3.connect(phone.with_name("jarvis.db.restore")) as db:
        rows = db.execute(
            "SELECT name, question FROM cards JOIN card_decks ON deck_id = card_decks.id"
        ).fetchall()
    db.close()
    assert rows == [("Bio", "Q")]


@pytest.mark.skipif(bool(TEST_POSTGRES_URL), reason="needs SQLite files")
def test_the_migration_goes_up_and_down_with_data(tmp_path: Path) -> None:
    path = tmp_path / "migration.db"

    def run(*args: str) -> None:
        result = _run_alembic(path, *args)
        assert result.returncode == 0, result.stderr

    def query(*statements: str) -> list[tuple[Any, ...]]:
        with sqlite3.connect(path) as db:
            for statement in statements:
                rows = db.execute(statement).fetchall()
        db.close()
        return rows

    now = "2026-12-01 00:00:00"
    run("upgrade", "0015")
    query(
        "INSERT INTO users (id, username, email, password_hash, role, is_active, created_at,"
        f" updated_at) VALUES ('u', 'u', 'u@x.test', 'h', 'owner', 1, '{now}', '{now}')",
        "INSERT INTO notes (id, user_id, title, body, is_pinned, created_at, updated_at)"
        f" VALUES ('n', 'u', 'N', '', 0, '{now}', '{now}')",
    )
    run("upgrade", "0030")
    query(
        f"INSERT INTO card_settings VALUES ('u', '19:30', '{now}', '{now}')",
        f"INSERT INTO card_decks VALUES ('d', 'u', 'Bio', NULL, '{now}', '{now}')",
        "INSERT INTO cards (id, deck_id, note_id, question, answer, due_at, reviews,"
        f" is_relearning, created_at, updated_at) VALUES ('c', 'd', 'n', 'Q', 'A', '{now}', 0, 0,"
        f" '{now}', '{now}')",
    )
    run("downgrade", "0015")
    assert query("SELECT id FROM notes") == [("n",)]
    assert query("SELECT name FROM sqlite_master WHERE name LIKE '%card%'") == []
    run("upgrade", "head")
    assert query("SELECT count(*) FROM cards") == [(0,)]
