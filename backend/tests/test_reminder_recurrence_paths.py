from collections.abc import AsyncGenerator
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any
from zoneinfo import ZoneInfo

import pytest
import pytest_asyncio
from cryptography.fernet import Fernet
from httpx import ASGITransport, AsyncClient
from sqlalchemy import delete, func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.core.database import build_engine, build_session_factory
from app.main import create_app
from app.models.productivity import Reminder
from app.models.user import UserPreference
from app.services.context_builder import build_chat_messages
from app.services.reminder_recurrence import next_occurrences
from app.services.tools import dispatch_tool_call
from tests.conftest import copy_migrated_db

REMINDERS = "/api/v1/reminders"


@pytest_asyncio.fixture
async def env(tmp_path: Path) -> AsyncGenerator[tuple[AsyncClient, AsyncSession, str], None]:
    db_path = tmp_path / "reminders.db"
    copy_migrated_db(db_path)
    cfg = Settings(
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="unit-test-signing-material-minimum-32-chars",
        jarvis_encryption_key=Fernet.generate_key().decode("utf-8"),
    )
    application = create_app(settings=cfg)
    engine = build_engine(cfg, create_dir=False)
    try:
        async with (
            AsyncClient(
                transport=ASGITransport(app=application), base_url="http://testserver"
            ) as http,
            build_session_factory(engine)() as db,
        ):
            resp = await http.post(
                "/api/v1/auth/setup",
                json={
                    "email": "owner@example.com",
                    "username": "owner",
                    "password": "OwnerPassword123!",
                },
            )
            http.headers["Authorization"] = f"Bearer {resp.json()['access_token']}"
            user_id = (await http.get("/api/v1/auth/me")).json()["id"]
            yield http, db, user_id
    finally:
        await engine.dispose()
        await application.state.db_engine.dispose()


def _now() -> datetime:
    return datetime.now(UTC).replace(microsecond=0)


def _parse(value: str) -> datetime:
    return datetime.fromisoformat(value.replace("Z", "+00:00")).astimezone(UTC)


async def _create(
    client: AsyncClient, title: str, remind_at: datetime, rule: str | None = None
) -> dict[str, Any]:
    resp = await client.post(
        REMINDERS,
        json={"title": title, "remind_at": remind_at.isoformat(), "recurrence_rule": rule},
    )
    assert resp.status_code == 201, resp.text
    created: dict[str, Any] = resp.json()
    return created


async def _store_rule(db: AsyncSession, reminder_id: str, rule: str) -> None:
    row = await db.get(Reminder, reminder_id)
    assert row is not None
    row.recurrence_rule = rule
    await db.commit()


async def test_briefing_and_chat_context_use_the_next_repeat(env) -> None:
    client, db, user_id = env
    start = _now() - timedelta(hours=23)
    await _create(client, "Water the plants", start, "FREQ=DAILY")

    insights = (await client.get("/api/v1/briefings/insights")).json()["insights"]
    upcoming = [i for i in insights if i["code"] == "upcoming_reminders"]
    assert [(i["count"], i["severity"]) for i in upcoming] == [(1, "medium")]

    messages = await build_chat_messages(db, user_id, "none", user_message="hi")
    next_time = start + timedelta(days=1)
    assert f"- Water the plants at {next_time.isoformat()}" in messages[0]["content"]


async def test_an_invalid_stored_rule_is_readable_and_does_not_repeat(env) -> None:
    client, db, _ = env
    past = await _create(client, "past", _now() - timedelta(hours=2))
    ahead = await _create(client, "ahead", _now() + timedelta(hours=2))
    for reminder in (past, ahead):
        await _store_rule(db, reminder["id"], "every day")

    listed = (await client.get(REMINDERS)).json()["items"]
    assert [(r["title"], r["recurrence_rule"]) for r in listed] == [
        ("ahead", "every day"),
        ("past", "every day"),
    ]
    assert [len(r["next_occurrences"]) for r in listed] == [1, 0]
    home = (await client.get("/api/v1/dashboard/summary")).json()
    assert [r["title"] for r in home["upcoming_reminders"]] == ["ahead"]

    resp = await client.patch(f"{REMINDERS}/{past['id']}", json={"status": "completed"})
    assert resp.status_code == 200, resp.text
    assert resp.json()["status"] == "completed"


async def test_tool_creates_a_repeat_and_undo_of_deletion_restores_it(env) -> None:
    client, db, user_id = env
    created = await dispatch_tool_call(
        db,
        user_id,
        tool_name="create_reminder",
        arguments={
            "title": "Review",
            "remind_at": (_now() + timedelta(hours=1)).isoformat(),
            "recurrence_rule": "freq=weekly;interval=2",
        },
    )
    assert created.proposal is not None and created.proposal.result is not None
    reminder = created.proposal.result["reminder"]
    assert reminder["recurrence_rule"] == "FREQ=WEEKLY;INTERVAL=2"
    assert len(reminder["next_occurrences"]) == 7

    deletion = await dispatch_tool_call(
        db, user_id, tool_name="delete_reminder", arguments={"reminder_id": reminder["id"]}
    )
    assert deletion.proposal is not None
    for step in ("approve", "undo"):
        resp = await client.post(f"/api/v1/actions/{deletion.proposal.id}/{step}")
        assert resp.status_code == 200, resp.text

    restored = (await client.get(REMINDERS)).json()["items"]
    assert [(r["id"], r["recurrence_rule"]) for r in restored] == [
        (reminder["id"], "FREQ=WEEKLY;INTERVAL=2")
    ]


async def test_reading_and_creating_reminders_adds_no_preference_row(env) -> None:
    client, db, _ = env
    await db.execute(delete(UserPreference))  # account setup adds one
    await db.commit()
    await _create(client, "daily", _now() + timedelta(hours=1), "FREQ=MONTHLY")
    await client.get(REMINDERS)
    await client.get(REMINDERS, params={"upcoming_hours": 24})

    rows = await db.scalar(select(func.count()).select_from(UserPreference))
    assert rows == 0


async def test_upcoming_total_counts_every_match_beyond_the_limit(env) -> None:
    client, _, _ = env
    await _create(client, "single", _now() + timedelta(hours=3))
    await _create(client, "missed", _now() - timedelta(hours=22), "FREQ=DAILY")
    await _create(client, "soon", _now() + timedelta(hours=1))
    await _create(client, "far", _now() - timedelta(days=1), "FREQ=WEEKLY")

    body = (await client.get(REMINDERS, params={"upcoming_hours": 24, "limit": 1})).json()
    assert ([r["title"] for r in body["items"]], body["total"]) == (["soon"], 3)


async def test_a_monthly_day_sent_back_with_a_new_date_follows_the_date(env) -> None:
    client, _, _ = env
    created = await _create(client, "rent", datetime(2099, 1, 31, 9, tzinfo=UTC), "FREQ=MONTHLY")
    url = f"{REMINDERS}/{created['id']}"
    echoed = await client.patch(
        url,
        json={
            "remind_at": "2099-03-10T09:00:00Z",
            "recurrence_rule": "FREQ=MONTHLY;BYMONTHDAY=31",
        },
    )
    assert echoed.json()["recurrence_rule"] == "FREQ=MONTHLY;BYMONTHDAY=10"

    chosen = await client.patch(url, json={"recurrence_rule": "FREQ=MONTHLY;BYMONTHDAY=20"})
    assert chosen.json()["recurrence_rule"] == "FREQ=MONTHLY;BYMONTHDAY=20"
    assert [_parse(v).day for v in chosen.json()["next_occurrences"][:3]] == [10, 20, 20]


async def test_an_unreadable_time_zone_name_means_utc(env) -> None:
    client, _, _ = env
    resp = await client.patch("/api/v1/preferences", json={"timezone": "America"})
    assert resp.status_code == 200, resp.text
    start = _now() + timedelta(hours=1)
    created = await _create(client, "stretch", start, "FREQ=DAILY")
    assert _parse(created["next_occurrences"][1]) == start + timedelta(days=1)
    for path in ("dashboard/summary", "briefings/today", "finance/summary"):
        assert (await client.get(f"/api/v1/{path}")).status_code == 200, path


async def test_a_monthly_reminder_at_the_edge_of_the_calendar_is_stored(env) -> None:
    client, _, _ = env
    await client.patch("/api/v1/preferences", json={"timezone": "Asia/Jakarta"})
    created = await _create(
        client, "far", datetime(9999, 12, 31, 23, 0, tzinfo=UTC), "FREQ=MONTHLY"
    )
    assert created["recurrence_rule"] == "FREQ=MONTHLY;BYMONTHDAY=31"
    assert len(created["next_occurrences"]) == 1
    resp = await client.patch(f"{REMINDERS}/{created['id']}", json={"status": "completed"})
    assert resp.status_code == 200


def test_a_yearly_monthly_interval_keeps_the_anchor_from_a_short_month() -> None:
    start = datetime(2027, 2, 28, 2, tzinfo=UTC)
    result = next_occurrences(
        start, "FREQ=MONTHLY;INTERVAL=12;BYMONTHDAY=31", UTC, after=start, count=2
    )
    assert result == [datetime(2028, 2, 29, 2, tzinfo=UTC), datetime(2029, 2, 28, 2, tzinfo=UTC)]


@pytest.mark.parametrize("rule", ["FREQ=DAILY", "FREQ=WEEKLY", "FREQ=MONTHLY"])
def test_times_stop_at_the_end_of_the_calendar(rule: str) -> None:
    start = datetime(9999, 12, 31, 20, tzinfo=UTC)
    zone = ZoneInfo("Asia/Jakarta")
    assert next_occurrences(start, rule, zone, after=start, count=3) == []
