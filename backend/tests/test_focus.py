import sqlite3
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

import pytest
from fastapi import HTTPException
from httpx import AsyncClient
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.database import build_engine, build_session_factory
from app.models.base import utcnow
from app.schemas.focus import FocusLengths, FocusStart
from app.services import focus
from app.services.tools import dispatch_tool_call
from tests.test_core_crud import _make_client, _register_user, _setup_owner
from tests.test_finance_wallets import _run_alembic

URL = "/api/v1/focus"
# A Wednesday.
NOON = datetime(2026, 12, 30, 12, tzinfo=UTC)


def _later(minutes: float) -> datetime:
    return NOON + timedelta(minutes=minutes)


@asynccontextmanager
async def _owner(
    path: Path, timezone: str = "UTC"
) -> AsyncIterator[tuple[AsyncClient, dict[str, str], AsyncSession, str]]:
    async for client, settings in _make_client(path):
        headers, user_id = await _setup_owner(client)
        await client.patch("/api/v1/preferences", json={"timezone": timezone}, headers=headers)
        engine = build_engine(settings)
        try:
            async with build_session_factory(engine)() as db:
                yield client, headers, db, user_id
        finally:
            await engine.dispose()


async def _code(call: Any) -> str:
    with pytest.raises(HTTPException) as error:
        await call
    return error.value.detail["code"]


async def test_focus_over_the_api(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "focus.db", allow_signup=True):
        assert (await client.get(URL)).status_code == 401
        headers, _ = await _setup_owner(client)
        other, _ = await _register_user(client, "two@example.com", "two")
        empty = (await client.get(URL, headers=headers)).json()
        assert empty["session"] is None
        assert empty["next"] == {"kind": "focus", "round": 1, "minutes": 25}

        task = (
            await client.post(
                "/api/v1/tasks",
                json={"title": "Report", "project_tag": "Statistics"},
                headers=headers,
            )
        ).json()
        assert (
            await client.post(f"{URL}/start", json={"task_id": task["id"]}, headers=other)
        ).status_code == 404
        started = await client.post(f"{URL}/start", json={"task_id": task["id"]}, headers=headers)
        assert started.status_code == 201, started.text
        session = started.json()["session"]
        assert (session["state"], session["title"], session["course"]) == (
            "running",
            "Report",
            "Statistics",
        )
        again = await client.post(f"{URL}/start", json={}, headers=headers)
        assert again.status_code == 409
        assert again.json()["error"]["code"] == "FOCUS_RUNNING"

        # Another user neither sees nor stops it.
        assert (await client.get(URL, headers=other)).json()["session"] is None
        assert (await client.post(f"{URL}/stop", headers=other)).status_code == 409

        assert (await client.post(f"{URL}/pause", headers=headers)).json()["session"][
            "state"
        ] == "paused"
        assert (await client.post(f"{URL}/resume", headers=headers)).json()["session"][
            "state"
        ] == "running"
        lengths = {"focus_minutes": 50, "break_minutes": 10, "long_break_minutes": 30}
        changed = (await client.put(f"{URL}/lengths", json=lengths, headers=headers)).json()
        assert changed["lengths"] == lengths
        assert changed["session"]["planned_minutes"] == 25
        restarted = (await client.post(f"{URL}/restart", headers=headers)).json()
        assert restarted["session"]["planned_minutes"] == 50
        assert restarted["session"]["title"] == "Report"

        # The session outlives the task.
        await client.delete(f"/api/v1/tasks/{task['id']}", headers=headers)
        kept = (await client.get(URL, headers=headers)).json()["session"]
        assert (kept["task_id"], kept["title"]) == (None, "Report")
        # Less than a minute is no session.
        assert (await client.post(f"{URL}/stop", headers=headers)).json()["session"] is None


@pytest.mark.parametrize(
    "lengths", [{"focus_minutes": 0}, {"focus_minutes": 181}, {"break_minutes": 61}]
)
async def test_lengths_are_checked(tmp_path: Path, lengths: dict[str, int]) -> None:
    async for client, _ in _make_client(tmp_path / "focus.db"):
        headers, _ = await _setup_owner(client)
        resp = await client.put(f"{URL}/lengths", json=lengths, headers=headers)
        assert resp.status_code == 422


async def test_a_session_ends_by_itself_while_nothing_runs(tmp_path: Path) -> None:
    async with _owner(tmp_path / "focus.db") as (_, _, db, user):
        await focus.start_focus(db, user, FocusStart(course="Databases"), now=NOON)
        open_session = await focus.get_focus(db, user, now=_later(24.9))
        assert open_session.session is not None and open_session.session.state == "running"
        assert (await focus.get_focus_stats(db, user, "week", now=_later(24.9))).minutes == 0

        # The app was closed the whole time.
        over = await focus.get_focus(db, user, now=_later(40))
        assert over.session is not None and over.session.state == "over"
        assert over.session.ends_at == _later(25)
        assert (over.next.kind, over.next.round, over.next.minutes) == ("break", 1, 5)
        assert (await focus.get_focus_stats(db, user, "week", now=_later(40))).minutes == 25
        assert await _code(focus.stop_focus(db, user, now=_later(40))) == "FOCUS_NOT_RUNNING"
        assert await _code(focus.pause_focus(db, user, now=_later(40))) == "FOCUS_NOT_RUNNING"


async def test_four_sessions_lead_to_the_long_break(tmp_path: Path) -> None:
    async with _owner(tmp_path / "focus.db") as (_, _, db, user):
        now = NOON
        steps = []
        for _ in range(9):
            step = (await focus.get_focus(db, user, now=now)).next
            steps.append((step.kind, step.round, step.minutes))
            await focus.start_focus(db, user, FocusStart(kind=step.kind), now=now)
            now += timedelta(minutes=step.minutes)
        assert steps == [
            ("focus", 1, 25),
            ("break", 1, 5),
            ("focus", 2, 25),
            ("break", 2, 5),
            ("focus", 3, 25),
            ("break", 3, 5),
            ("focus", 4, 25),
            ("break", 4, 15),
            ("focus", 1, 25),
        ]
        # A break can be left out, and is not counted.
        await focus.start_focus(db, user, FocusStart(), now=now)
        assert (await focus.get_focus(db, user, now=now)).session.round == 2
        assert (await focus.get_focus_stats(db, user, "week", now=now)).minutes == 5 * 25
        # Much later a new row starts.
        assert (await focus.get_focus(db, user, now=now + timedelta(hours=3))).next.round == 1


async def test_a_break_ends_when_the_next_session_starts(tmp_path: Path) -> None:
    async with _owner(tmp_path / "focus.db") as (_, _, db, user):
        assert (
            await _code(focus.start_focus(db, user, FocusStart(kind="break"), now=NOON))
            == "FOCUS_NO_BREAK_DUE"
        )
        await focus.start_focus(db, user, FocusStart(), now=NOON)
        await focus.start_focus(db, user, FocusStart(kind="break"), now=_later(25))
        await focus.start_focus(db, user, FocusStart(), now=_later(27))
        present = (await focus.get_focus(db, user, now=_later(28))).session
        assert present is not None and (present.kind, present.round) == ("focus", 2)


async def test_a_pause_moves_the_end_and_an_early_stop_counts_what_was_done(
    tmp_path: Path,
) -> None:
    async with _owner(tmp_path / "focus.db") as (_, _, db, user):
        await focus.start_focus(db, user, FocusStart(), now=NOON)
        await focus.pause_focus(db, user, now=_later(10))
        await focus.pause_focus(db, user, now=_later(12))
        # Paused over night: still open, and nothing is counted yet.
        paused = (await focus.get_focus(db, user, now=_later(900))).session
        assert paused is not None and paused.state == "paused"
        assert paused.ends_at - paused.paused_at == timedelta(minutes=15)
        assert (await focus.get_focus_stats(db, user, "week", now=_later(900))).minutes == 0
        await focus.resume_focus(db, user, now=_later(900))
        assert (await focus.get_focus(db, user, now=_later(901))).session.ends_at == _later(915)
        await focus.stop_focus(db, user, now=_later(907.5))
        stats = await focus.get_focus_stats(db, user, "month", now=_later(908))
        assert stats.minutes == 17
        # The session was not finished, so it is offered again.
        step = (await focus.get_focus(db, user, now=_later(908))).next
        assert (step.kind, step.round) == ("focus", 1)

        await focus.start_focus(db, user, FocusStart(), now=_later(910))
        await focus.pause_focus(db, user, now=_later(913))
        await focus.stop_focus(db, user, now=_later(950))
        assert (await focus.get_focus_stats(db, user, "month", now=_later(951))).minutes == 20


async def test_a_restart_keeps_the_minutes_that_were_done(tmp_path: Path) -> None:
    async with _owner(tmp_path / "focus.db") as (_, _, db, user):
        await focus.start_focus(db, user, FocusStart(course="Ethics"), now=NOON)
        await focus.restart_focus(db, user, now=_later(6))
        present = (await focus.get_focus(db, user, now=_later(6))).session
        assert present is not None
        assert (present.course, present.round, present.ends_at) == ("Ethics", 1, _later(31))
        assert (await focus.get_focus_stats(db, user, "week", now=_later(31))).minutes == 31


async def test_study_time_follows_the_local_day(tmp_path: Path) -> None:
    async with _owner(tmp_path / "focus.db", "Asia/Makassar") as (client, headers, db, user):
        # Sunday 23:50 in Makassar, which ends on Monday.
        sunday = datetime(2026, 12, 27, 15, 50, tzinfo=UTC)
        await focus.start_focus(db, user, FocusStart(course="Statistics"), now=sunday)
        # Monday 00:20 there is still Sunday in UTC.
        monday = datetime(2026, 12, 27, 16, 20, tzinfo=UTC)
        await focus.start_focus(db, user, FocusStart(course="statistics"), now=monday)
        await focus.set_lengths(db, user, FocusLengths(focus_minutes=60))
        await focus.start_focus(db, user, FocusStart(), now=monday + timedelta(minutes=30))

        now = datetime(2026, 12, 28, 1, tzinfo=UTC)
        week = await focus.get_focus_stats(db, user, "week", now=now)
        assert (str(week.start), str(week.end)) == ("2026-12-28", "2027-01-03")
        assert [bucket.minutes for bucket in week.buckets] == [85, 0, 0, 0, 0, 0, 0]
        assert [(item.course, item.minutes) for item in week.courses] == [
            (None, 60),
            ("statistics", 25),
        ]
        month = await focus.get_focus_stats(db, user, "month", now=now)
        assert [(b.start.day, b.end.day, b.minutes) for b in month.buckets] == [
            (1, 7, 0),
            (8, 14, 0),
            (15, 21, 0),
            (22, 28, 110),
            (29, 31, 0),
        ]
        assert [(str(w.day), [s.minutes for s in w.sessions], w.minutes) for w in month.recent] == [
            ("2026-12-28", [60], 60),
            ("2026-12-28", [25], 25),
            ("2026-12-27", [25], 25),
        ]

        none = await focus.get_focus_stats(db, user, "semester", now=now)
        assert (none.start, none.minutes, none.buckets) == (None, 0, [])
        for name, start, end in (
            ("Semester 5", "2026-12-28", "2027-02-10"),
            ("Semester 6", "2027-03-01", "2027-06-30"),
        ):
            resp = await client.post(
                "/api/v1/semesters",
                json={"name": name, "start_day": start, "end_day": end},
                headers=headers,
            )
            assert resp.status_code == 201
        semester = await focus.get_focus_stats(db, user, "semester", now=now)
        assert (semester.semester, semester.minutes) == ("Semester 5", 85)
        assert [str(bucket.start) for bucket in semester.buckets] == [
            "2026-12-28",
            "2027-01-01",
            "2027-02-01",
        ]
        # Between two semesters the last one is shown.
        between = await focus.get_focus_stats(
            db, user, "semester", now=datetime(2027, 2, 20, tzinfo=UTC)
        )
        assert (between.semester, between.minutes) == ("Semester 5", 85)


async def test_a_finished_session_can_be_deleted(tmp_path: Path) -> None:
    async for client, settings in _make_client(tmp_path / "focus.db", allow_signup=True):
        headers, user = await _setup_owner(client)
        other, _ = await _register_user(client, "two@example.com", "two")
        engine = build_engine(settings)
        try:
            async with build_session_factory(engine)() as db:
                start = utcnow() - timedelta(minutes=100)
                for minutes in (0, 30):
                    await focus.start_focus(
                        db,
                        user,
                        FocusStart(course="Ethics"),
                        now=start + timedelta(minutes=minutes),
                    )
                await focus.start_focus(
                    db, user, FocusStart(kind="break"), now=start + timedelta(minutes=55)
                )
                open_one = await focus.start_focus(db, user, FocusStart(course="Databases"))
                stats = await focus.get_focus_stats(
                    db, user, "week", now=start + timedelta(minutes=60)
                )
        finally:
            await engine.dispose()
        done = [session.id for work in stats.recent for session in work.sessions]
        assert (len(done), stats.minutes) == (2, 50)

        urls = [f"{URL}/sessions/{session_id}" for session_id in done]
        assert (await client.delete(urls[0])).status_code == 401
        for url, user_headers in (
            (urls[0], other),
            (f"{URL}/sessions/{open_one.id}", headers),
            (f"{URL}/sessions/x", headers),
        ):
            refused = await client.delete(url, headers=user_headers)
            assert refused.status_code == 404
            assert refused.json()["error"]["code"] == "FOCUS_SESSION_NOT_FOUND"
        # The open session goes on.
        left = await client.delete(urls[0], headers=headers)
        assert (left.status_code, left.json()["session"]["id"]) == (200, open_one.id)
        assert (await client.delete(urls[0], headers=headers)).status_code == 404
        assert (await client.delete(urls[1], headers=headers)).status_code == 200
        week = (await client.get(f"{URL}/stats?period=month", headers=headers)).json()
        assert (week["minutes"], week["courses"], week["recent"]) == (0, [], [])


async def test_a_deleted_session_leaves_the_statistics_and_its_row(tmp_path: Path) -> None:
    async with _owner(tmp_path / "focus.db") as (_, _, db, user):
        for minutes, course in ((0, "Ethics"), (30, "Databases"), (60, "Ethics")):
            await focus.start_focus(db, user, FocusStart(course=course), now=_later(minutes))
        now = _later(90)
        before = await focus.get_focus_stats(db, user, "week", now=now)
        [latest, first] = before.recent[0].sessions
        assert (latest.started_at, first.started_at) == (_later(60), NOON)
        await focus.delete_session(db, user, latest.id, now=now)
        after = await focus.get_focus_stats(db, user, "week", now=now)
        assert after.minutes == sum(bucket.minutes for bucket in after.buckets) == 50
        assert {item.course: item.minutes for item in after.courses} == {
            "Ethics": 25,
            "Databases": 25,
        }
        # The page goes on from the session before it.
        present = await focus.get_focus(db, user, now=now)
        assert present.session is not None and present.session.course == "Databases"
        assert (present.next.kind, present.next.round) == ("break", 2)


async def test_the_assistant_starts_a_session_and_takes_it_back(tmp_path: Path) -> None:
    async with _owner(tmp_path / "focus.db") as (client, headers, db, user):
        started = await dispatch_tool_call(
            db, user, tool_name="start_focus", arguments={"course": "Databases"}
        )
        assert started.proposal is not None and started.proposal.status == "executed"
        read = await dispatch_tool_call(db, user, tool_name="get_study_time", arguments={})
        assert read.state == "completed"
        assert read.output["open_session"]["course"] == "Databases"
        twice = await dispatch_tool_call(db, user, tool_name="start_focus", arguments={})
        assert twice.state == "failed"
        wrong = await dispatch_tool_call(
            db, user, tool_name="get_study_time", arguments={"period": "decade"}
        )
        assert wrong.state == "failed"
        await db.rollback()
        undone = await client.post(f"/api/v1/actions/{started.proposal.id}/undo", headers=headers)
        assert undone.status_code == 200, undone.text
        assert (await client.get(URL, headers=headers)).json()["session"] is None


def test_the_migration_goes_up_and_down_with_data(tmp_path: Path) -> None:
    path = tmp_path / "migration.db"

    def run(*args: str) -> None:
        result = _run_alembic(path, *args)
        assert result.returncode == 0, result.stderr

    def query(sql: str) -> list[tuple[Any, ...]]:
        with sqlite3.connect(path) as db:
            db.execute("PRAGMA foreign_keys=ON")
            rows = db.execute(sql).fetchall()
        db.close()
        return rows

    now = "'2026-12-01 00:00:00'"
    run("upgrade", "0013")
    query(
        "INSERT INTO users (id, username, email, password_hash, role, is_active, created_at,"
        f" updated_at) VALUES ('u', 'u', 'u@x.test', 'h', 'owner', 1, {now}, {now})"
    )
    query(
        "INSERT INTO semesters (id, user_id, name, start_day, end_day, created_at, updated_at)"
        f" VALUES ('s', 'u', 'S', '2026-08-01', '2026-12-20', {now}, {now})"
    )
    query(
        "INSERT INTO tasks (id, user_id, title, status, priority, kind, created_at, updated_at)"
        f" VALUES ('t', 'u', 'T', 'todo', 'medium', 'task', {now}, {now})"
    )
    run("upgrade", "0014")
    query(
        "INSERT INTO focus_sessions (id, user_id, kind, task_id, round, planned_minutes, minutes,"
        " started_at, ends_at, created_at, updated_at)"
        f" VALUES ('f', 'u', 'focus', 't', 1, 25, 25, {now}, {now}, {now}, {now})"
    )
    query(
        "INSERT INTO course_grades (id, user_id, semester_id, course, credits, components,"
        f" created_at, updated_at) VALUES ('g', 'u', 's', 'C', 3, '[]', {now}, {now})"
    )
    query("DELETE FROM tasks")
    query("DELETE FROM semesters")
    assert query("SELECT task_id FROM focus_sessions") == [(None,)]
    assert query("SELECT semester_id FROM course_grades") == [(None,)]
    run("downgrade", "0013")
    assert query("SELECT id FROM users") == [("u",)]
    run("upgrade", "head")
    assert query("SELECT id FROM focus_sessions") == []
    run("check")
