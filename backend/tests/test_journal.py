"""The journal: its days and months, what is told from them, and who gets to read the text."""

import asyncio
from contextlib import asynccontextmanager
from datetime import UTC, date, datetime, timedelta
from pathlib import Path
from typing import Any

import pytest
from httpx import AsyncClient

from app.core.database import build_engine, build_session_factory
from app.models.habit import Habit, HabitCheck
from app.models.journal import JournalEntry
from app.models.productivity import Task
from app.models.workout import WorkoutSession
from app.services import journal as journal_service
from app.services import llm_adapter
from app.services.autonomy import undo_action_proposal
from app.services.journal_tools import speaks_of_journal
from app.services.tools import dispatch_tool_call
from tests.test_core_crud import _make_client, _register_user, _setup_owner

BASE = "/api/v1/journal"
Headers = dict[str, str]
_client = asynccontextmanager(_make_client)


def _day(days: int = 0) -> str:
    return (datetime.now(UTC).date() + timedelta(days=days)).isoformat()


async def _write(client: AsyncClient, headers: Headers, day: str, **body: Any) -> Any:
    response = await client.patch(f"{BASE}/{day}", headers=headers, json=body)
    assert response.status_code == 200, response.text
    return response.json()


async def _read(client: AsyncClient, headers: Headers, day: str) -> tuple[int | None, str]:
    found = (await client.get(f"{BASE}/{day}", headers=headers)).json()
    return found["mood"], found["text"]


async def _month(client: AsyncClient, headers: Headers, month: str | None = None) -> Any:
    params = {"month": month} if month else {}
    response = await client.get(BASE, headers=headers, params=params)
    assert response.status_code == 200, response.text
    return response.json()


def _code(response: Any) -> tuple[int, str]:
    return response.status_code, response.json()["error"]["code"]


async def test_a_day_has_one_entry(tmp_path: Path) -> None:
    async with _client(tmp_path / "journal.db") as (client, _):
        headers, _ = await _setup_owner(client)
        today = _day()
        assert await _read(client, headers, today) == (None, "")
        assert (await _month(client, headers))["days"] == []

        # The first mood and the first word at once: one entry with both.
        await asyncio.gather(
            client.patch(f"{BASE}/{today}", headers=headers, json={"mood": 4}),
            client.patch(f"{BASE}/{today}", headers=headers, json={"text": "Tenang.\n"}),
        )
        assert await _read(client, headers, today) == (4, "Tenang.")
        await _write(client, headers, today, mood=2)
        assert await _read(client, headers, today) == (2, "Tenang.")
        assert (await _month(client, headers))["days"] == [
            {"day": today, "mood": 2, "has_text": True}
        ]
        # With nothing left there is no entry.
        await _write(client, headers, today, mood=None, text=" ")
        assert (await _month(client, headers))["days"] == []
        await _write(client, headers, today, text="")
        assert (await _month(client, headers))["days"] == []

        await _write(client, headers, _day(-1), mood=5)
        assert (await client.delete(f"{BASE}/{_day(-1)}", headers=headers)).status_code == 204
        assert await _read(client, headers, _day(-1)) == (None, "")


async def test_limits(tmp_path: Path) -> None:
    async with _client(tmp_path / "journal.db") as (client, _):
        headers, _ = await _setup_owner(client)
        for body in ({"mood": 0}, {"mood": 6}, {"mood": True}, {"text": "x" * 10_001}):
            response = await client.patch(f"{BASE}/{_day()}", headers=headers, json=body)
            assert response.status_code == 422, body
        response = await client.patch(f"{BASE}/{_day(2)}", headers=headers, json={"mood": 1})
        assert _code(response) == (400, "DATE_IN_FUTURE")
        for month in ("2026-13", "2026", "1999-01"):
            response = await client.get(BASE, headers=headers, params={"month": month})
            assert response.status_code == 422, month
        assert (await client.get(f"{BASE}/2026-02-30", headers=headers)).status_code == 422


async def test_a_month_ends_where_it_should(tmp_path: Path) -> None:
    async with _client(tmp_path / "journal.db") as (client, _):
        headers, _ = await _setup_owner(client)
        for day, mood in (
            ("2024-01-31", 5),
            ("2024-02-01", 4),
            ("2024-02-29", 5),
            ("2024-03-01", 1),
            ("2023-12-31", 3),
        ):
            await _write(client, headers, day, mood=mood)
        found = await _month(client, headers, "2024-02")
        assert [entry["day"] for entry in found["days"]] == ["2024-02-01", "2024-02-29"]
        assert (found["month"], found["good_days"]) == ("2024-02-01", 2)
        found = await _month(client, headers, "2023-12")
        assert [entry["day"] for entry in found["days"]] == ["2023-12-31"]
        assert found["good_days"] == 0


async def test_it_counts_what_was_done_that_day(tmp_path: Path) -> None:
    async with _client(tmp_path / "journal.db") as (client, cfg):
        headers, user_id = await _setup_owner(client)
        zone = {"timezone": "Asia/Jakarta"}
        await client.patch("/api/v1/preferences", headers=headers, json=zone)
        engine = build_engine(cfg)
        async with build_session_factory(engine)() as db:
            habit = Habit(user_id=user_id, name="Baca", weekdays=[1], start_date=date(2026, 1, 1))
            db.add(habit)
            await db.flush()
            db.add(HabitCheck(habit_id=habit.id, day=date(2026, 3, 9)))
            # In Jakarta the 9th runs from 17:00 to 17:00 UTC.
            for title, hour, day in (("A", 16, 8), ("B", 17, 8), ("C", 16, 9), ("D", 17, 9)):
                done = datetime(2026, 3, day, hour, 30, tzinfo=UTC)
                db.add(Task(user_id=user_id, title=title, status="done", completed_at=done))
            await db.commit()
        await engine.dispose()
        found = (await client.get(f"{BASE}/2026-03-09", headers=headers)).json()
        assert (found["habits_done"], found["tasks_done"]) == (1, 2)
        found = (await client.get(f"{BASE}/2026-03-10", headers=headers)).json()
        assert (found["habits_done"], found["tasks_done"]) == (0, 1)


@pytest.mark.parametrize(
    ("active", "good_active", "quiet", "good_quiet", "expected"),
    [
        (10, 8, 10, 6, True),
        # One day too few of either kind.
        (9, 9, 20, 0, False),
        (20, 20, 9, 0, False),
        # Too small a difference, none, and the other way round.
        (10, 7, 10, 6, False),
        (10, 5, 10, 5, False),
        (10, 2, 10, 9, False),
    ],
)
async def test_the_sentence_about_workouts_needs_enough_days(
    tmp_path: Path, active: int, good_active: int, quiet: int, good_quiet: int, expected: bool
) -> None:
    async with _client(tmp_path / "journal.db") as (client, cfg):
        headers, user_id = await _setup_owner(client)
        today = datetime.now(UTC).date()
        engine = build_engine(cfg)
        async with build_session_factory(engine)() as db:
            for index in range(active + quiet):
                day = today - timedelta(days=index)
                is_active = index < active
                good = index < good_active if is_active else index - active < good_quiet
                db.add(JournalEntry(user_id=user_id, day=day, mood=4 if good else 3, text=""))
                if is_active:
                    db.add(WorkoutSession(user_id=user_id, workout_name="Lari", day=day))
            # Older days count for nothing.
            for index in range(90, 120):
                day = today - timedelta(days=index)
                db.add(JournalEntry(user_id=user_id, day=day, mood=1, text=""))
            await db.commit()
        await engine.dispose()
        assert (await _month(client, headers))["workouts_help"] is expected


@pytest.mark.parametrize("zone", ["Pacific/Kiritimati", "Pacific/Pago_Pago"])
async def test_today_is_the_day_of_the_user(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, zone: str
) -> None:
    class Clock(datetime):
        @classmethod
        def now(cls, tz: Any = None) -> datetime:
            return datetime(2028, 2, 29, 10, 30, tzinfo=UTC).astimezone(tz)

    async with _client(tmp_path / "journal.db") as (client, _):
        headers, _ = await _setup_owner(client)
        await client.patch("/api/v1/preferences", headers=headers, json={"timezone": zone})
        monkeypatch.setattr(journal_service, "datetime", Clock)
        # 14 hours ahead the leap day is over, and 11 behind it has not begun.
        is_ahead = zone.endswith("Kiritimati")
        found = await _month(client, headers)
        assert found["today"] == ("2028-03-01" if is_ahead else "2028-02-28")
        assert found["month"] == ("2028-03-01" if is_ahead else "2028-02-01")
        response = await client.patch(f"{BASE}/2028-02-29", headers=headers, json={"mood": 3})
        assert response.status_code == (200 if is_ahead else 400)


async def test_another_user_reaches_nothing(tmp_path: Path) -> None:
    async with _client(tmp_path / "journal.db", allow_signup=True) as (client, _):
        headers, _ = await _setup_owner(client)
        await _write(client, headers, _day(), mood=4, text="Rahasia kecil")
        other, _ = await _register_user(client, "other@example.com", "other")
        assert await _read(client, other, _day()) == (None, "")
        assert (await _month(client, other))["days"] == []
        await _write(client, other, _day(), mood=1)
        assert (await client.delete(f"{BASE}/{_day()}", headers=other)).status_code == 204
        assert await _read(client, headers, _day()) == (4, "Rahasia kecil")
        for who, count in ((headers, 1), (other, 0)):
            found = await client.get("/api/v1/search", headers=who, params={"q": "RAHASIA"})
            assert found.json()["journal"]["total"] == count
        assert (await client.get(f"{BASE}/{_day()}")).status_code == 401


def test_it_knows_when_the_journal_is_meant() -> None:
    for text in (
        "Apa isi jurnalku kemarin?",
        "read my JOURNAL",
        "Bagaimana mood saya minggu ini",
        "buka buku harianku",
        "what does my diary say",
    ):
        assert speaks_of_journal([text]), text
    for text in ("Tugas apa hari ini?", "I feel modest", "perjalanan ke Bali", ""):
        assert not speaks_of_journal([text]), text
    assert speaks_of_journal(["isi jurnalku?", "dan kemarin?", "lusa?"])
    assert not speaks_of_journal(["isi jurnalku?", "dan kemarin?", "lusa?", "cuaca?"])


async def test_the_text_reaches_the_ai_only_when_asked_for(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    calls: list[str] = []
    offered: list[bool] = []

    async def fake_call(_: Any, messages: Any, *, tools: Any = None, **__: Any) -> Any:
        calls.append(repr(messages))
        if tools is not None:
            offered.append(any(tool["name"] == "read_journal" for tool in tools))
        wants_tool = tools is not None and "'role': 'tool'" not in calls[-1]
        # A model may also call what it was not offered.
        asked = llm_adapter.LLMToolCall(id="c1", name="read_journal", arguments={})
        return llm_adapter.LLMResponse(
            content="" if wants_tool else "Baik.",
            tool_calls=[asked] if wants_tool else [],
            usage=llm_adapter.LLMUsage(model="test-model"),
        )

    for module in ("app.api.v1.conversations", "app.services.briefing"):
        monkeypatch.setattr(f"{module}.call_llm", fake_call)
    async with _client(tmp_path / "journal.db") as (client, _):
        headers, _ = await _setup_owner(client)
        await _write(client, headers, _day(), mood=4, text="Kata rahasia")
        for slot in ("smart", "fast"):
            saved = await client.put(
                f"/api/v1/llm-configs/{slot}",
                headers=headers,
                json={"provider": "gemini", "model_name": "m", "api_key": "unit-test-key"},
            )
            assert saved.status_code == 200, saved.text

        async def ask(text: str) -> None:
            calls.clear()
            offered.clear()
            conv = (await client.post("/api/v1/conversations", headers=headers, json={})).json()
            response = await client.post(
                f"/api/v1/conversations/{conv['id']}/messages",
                headers=headers,
                json={"content": text},
            )
            assert "event: done" in response.text, response.text

        await ask("Tugas apa hari ini?")
        assert len(calls) >= 2
        assert not any(offered)
        assert not any("rahasia" in call for call in calls)

        await ask("Apa isi jurnalku?")
        assert all(offered)
        assert any("rahasia" in call for call in calls)

        calls.clear()
        briefing = await client.post("/api/v1/briefings/today/refresh", headers=headers)
        assert briefing.status_code < 300, briefing.text
        assert "rahasia" not in repr(calls) + briefing.text


async def test_the_assistant_writes_below_what_is_there(tmp_path: Path) -> None:
    async with _client(tmp_path / "journal.db") as (client, cfg):
        headers, user_id = await _setup_owner(client)
        await _write(client, headers, _day(), mood=2, text="Pagi berat")
        engine = build_engine(cfg)
        async with build_session_factory(engine)() as db:

            async def call(tool: str, **arguments: Any) -> Any:
                return await dispatch_tool_call(db, user_id, tool_name=tool, arguments=arguments)

            made = await call("write_journal", mood=4, text="Sore lebih baik")
            assert made.output["executed"], made.output
            # It tells nothing of what was there before.
            assert "Pagi" not in repr((made.output, made.summary, made.proposal.payload))
            assert await _read(client, headers, _day()) == (4, "Pagi berat\nSore lebih baik")

            await _write(client, headers, _day(), text="Pagi berat\nSore lebih baik\nMalam")
            await undo_action_proposal(db, user_id, made.proposal.id)
            assert await _read(client, headers, _day()) == (2, "Pagi berat\nMalam")

            new = await call("write_journal", day=_day(-1), text="Kemarin")
            await undo_action_proposal(db, user_id, new.proposal.id)
            assert len((await _month(client, headers, _day(-1)[:7]))["days"]) <= 1
            assert await _read(client, headers, _day(-1)) == (None, "")

            for arguments in ({}, {"mood": 9}, {"day": _day(3), "mood": 3}):
                assert (await call("write_journal", **arguments)).state == "failed"
            assert (await call("read_journal")).state == "failed"
        await engine.dispose()
