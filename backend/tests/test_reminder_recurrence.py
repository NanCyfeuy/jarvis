from collections.abc import AsyncGenerator
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any
from zoneinfo import ZoneInfo

import pytest
import pytest_asyncio
from cryptography.fernet import Fernet
from httpx import ASGITransport, AsyncClient

from app.core.config import Settings
from app.main import create_app
from tests.conftest import copy_migrated_db

REMINDERS = "/api/v1/reminders"
JAKARTA = ZoneInfo("Asia/Jakarta")


@pytest_asyncio.fixture
async def client(tmp_path: Path) -> AsyncGenerator[AsyncClient, None]:
    db_path = tmp_path / "reminders.db"
    copy_migrated_db(db_path)
    cfg = Settings(
        database_url=f"sqlite+aiosqlite:///{db_path.as_posix()}",
        jarvis_jwt_secret="unit-test-signing-material-minimum-32-chars",
        jarvis_encryption_key=Fernet.generate_key().decode("utf-8"),
    )
    application = create_app(settings=cfg)
    try:
        async with AsyncClient(
            transport=ASGITransport(app=application), base_url="http://testserver"
        ) as http:
            resp = await http.post(
                "/api/v1/auth/setup",
                json={
                    "email": "owner@example.com",
                    "username": "owner",
                    "password": "OwnerPassword123!",
                },
            )
            http.headers["Authorization"] = f"Bearer {resp.json()['access_token']}"
            yield http
    finally:
        await application.state.db_engine.dispose()


def _now() -> datetime:
    return datetime.now(UTC).replace(microsecond=0)


def _parse(value: str) -> datetime:
    return datetime.fromisoformat(value.replace("Z", "+00:00")).astimezone(UTC)


async def _create(client: AsyncClient, remind_at: datetime, rule: str | None) -> dict[str, Any]:
    resp = await client.post(
        REMINDERS,
        json={"title": "Stretch", "remind_at": remind_at.isoformat(), "recurrence_rule": rule},
    )
    assert resp.status_code == 201, resp.text
    created: dict[str, Any] = resp.json()
    return created


async def _patch(client: AsyncClient, reminder_id: str, body: dict[str, Any]) -> dict[str, Any]:
    resp = await client.patch(f"{REMINDERS}/{reminder_id}", json=body)
    assert resp.status_code == 200, resp.text
    updated: dict[str, Any] = resp.json()
    return updated


def _next(remind_at: datetime, rule: str | None, tz: ZoneInfo, after: datetime, count: int = 3):
    from app.services.reminder_recurrence import next_occurrences

    return next_occurrences(remind_at, rule, tz, after=after, count=count)


def test_daily_keeps_the_local_hour_across_a_clock_change() -> None:
    start = datetime(2027, 3, 13, 14, 0, tzinfo=UTC)
    result = _next(start, "FREQ=DAILY", ZoneInfo("America/New_York"), start)
    assert result == [datetime(2027, 3, day, 13, 0, tzinfo=UTC) for day in (14, 15, 16)]


def test_interval_is_counted_from_the_reminder_date() -> None:
    start = datetime(2027, 1, 4, 2, 0, tzinfo=UTC)
    result = _next(
        start, "FREQ=WEEKLY;INTERVAL=2", JAKARTA, datetime(2027, 1, 20, tzinfo=UTC), count=2
    )
    assert result == [
        datetime(2027, 2, 1, 2, 0, tzinfo=UTC),
        datetime(2027, 2, 15, 2, 0, tzinfo=UTC),
    ]


def test_monthly_uses_the_last_day_of_short_months() -> None:
    start = datetime(2027, 2, 28, 2, 0, tzinfo=UTC)
    result = _next(start, "FREQ=MONTHLY;BYMONTHDAY=31", JAKARTA, start)
    assert result == [
        datetime(2027, 3, 31, 2, 0, tzinfo=UTC),
        datetime(2027, 4, 30, 2, 0, tzinfo=UTC),
        datetime(2027, 5, 31, 2, 0, tzinfo=UTC),
    ]


def test_a_future_reminder_time_comes_first_and_invalid_rules_do_not_repeat() -> None:
    start = datetime(2027, 1, 4, 2, 0, tzinfo=UTC)
    before = start - timedelta(days=30)
    assert _next(start, "FREQ=DAILY", JAKARTA, before, count=1) == [start]
    assert _next(start, None, JAKARTA, before) == [start]
    assert _next(start, "every morning", JAKARTA, before) == [start]
    assert _next(start, None, JAKARTA, start) == []


@pytest.mark.asyncio
@pytest.mark.parametrize(
    ("sent", "stored"),
    [
        ("FREQ=DAILY", "FREQ=DAILY"),
        ("rrule:freq=weekly;interval=1", "FREQ=WEEKLY"),
        ("INTERVAL=2;FREQ=WEEKLY", "FREQ=WEEKLY;INTERVAL=2"),
        ("", None),
        ("  ", None),
    ],
)
async def test_rules_are_stored_in_one_form(
    client: AsyncClient, sent: str, stored: str | None
) -> None:
    created = await _create(client, _now() + timedelta(hours=1), sent)
    assert created["recurrence_rule"] == stored


@pytest.mark.asyncio
@pytest.mark.parametrize(
    "rule",
    [
        "every day",
        "FREQ=YEARLY",
        "FREQ=DAILY;INTERVAL=0",
        "FREQ=DAILY;INTERVAL=367",
        "FREQ=DAILY;COUNT=3",
        "FREQ=DAILY;FREQ=WEEKLY",
        "FREQ=WEEKLY;BYMONTHDAY=3",
        "FREQ=MONTHLY;BYMONTHDAY=32",
        "INTERVAL=2",
    ],
)
async def test_unsupported_rules_are_refused(client: AsyncClient, rule: str) -> None:
    remind_at = (_now() + timedelta(hours=1)).isoformat()
    resp = await client.post(
        REMINDERS, json={"title": "x", "remind_at": remind_at, "recurrence_rule": rule}
    )
    assert resp.status_code == 422
    plain = await _create(client, _now() + timedelta(hours=1), None)
    resp = await client.patch(f"{REMINDERS}/{plain['id']}", json={"recurrence_rule": rule})
    assert resp.status_code == 422


@pytest.mark.asyncio
async def test_monthly_anchor_uses_the_local_day_and_survives_a_short_month(
    client: AsyncClient,
) -> None:
    resp = await client.patch("/api/v1/preferences", json={"timezone": "Asia/Jakarta"})
    assert resp.status_code == 200, resp.text
    created = await _create(client, datetime(2099, 1, 30, 20, 0, tzinfo=UTC), "FREQ=MONTHLY")
    assert created["recurrence_rule"] == "FREQ=MONTHLY;BYMONTHDAY=31"
    kept = await _patch(client, created["id"], {"remind_at": "2099-02-27T20:00:00Z"})
    assert kept["recurrence_rule"] == "FREQ=MONTHLY;BYMONTHDAY=31"
    moved = await _patch(client, created["id"], {"remind_at": "2099-03-09T20:00:00Z"})
    assert moved["recurrence_rule"] == "FREQ=MONTHLY;BYMONTHDAY=10"


@pytest.mark.asyncio
async def test_a_missed_repeat_stays_due_and_lists_its_next_times(client: AsyncClient) -> None:
    start = _now() - timedelta(days=2, hours=1)
    created = await _create(client, start, "FREQ=DAILY")
    expected = [start + timedelta(days=3 + i) for i in range(7)]
    for _ in range(2):
        row = (await client.get(REMINDERS)).json()["items"][0]
        assert _parse(row["remind_at"]) == start
        assert row["status"] == "scheduled"
        assert [_parse(v) for v in row["next_occurrences"]] == expected
    assert created["id"] == row["id"]


@pytest.mark.asyncio
async def test_next_times_without_a_repeat(client: AsyncClient) -> None:
    future = _now() + timedelta(hours=3)
    single = await _create(client, future, None)
    assert [_parse(v) for v in single["next_occurrences"]] == [future]
    past = await _create(client, _now() - timedelta(hours=3), None)
    assert past["next_occurrences"] == []
    done = await _patch(client, single["id"], {"status": "completed"})
    assert done["status"] == "completed"
    assert done["next_occurrences"] == []


@pytest.mark.asyncio
@pytest.mark.parametrize("new_status", ["completed", "dismissed"])
async def test_finishing_a_repeat_moves_it_to_the_next_time(
    client: AsyncClient, new_status: str
) -> None:
    start = _now() - timedelta(days=2, hours=1)
    missed = await _create(client, start, "FREQ=DAILY")
    updated = await _patch(client, missed["id"], {"status": new_status})
    assert updated["status"] == "scheduled"
    assert _parse(updated["remind_at"]) == start + timedelta(days=3)

    ahead = _now() + timedelta(hours=5)
    upcoming = await _create(client, ahead, "FREQ=DAILY")
    updated = await _patch(client, upcoming["id"], {"status": new_status})
    assert updated["status"] == "scheduled"
    assert _parse(updated["remind_at"]) == ahead + timedelta(days=1)


@pytest.mark.asyncio
async def test_stopping_the_repeat_and_completing_really_completes(client: AsyncClient) -> None:
    created = await _create(client, _now() - timedelta(hours=1), "FREQ=DAILY")
    updated = await _patch(client, created["id"], {"recurrence_rule": None, "status": "completed"})
    assert updated["status"] == "completed"
    assert updated["recurrence_rule"] is None


@pytest.mark.asyncio
async def test_missed_repeats_appear_on_home_and_in_upcoming_lists(client: AsyncClient) -> None:
    repeat = await _create(client, _now() - timedelta(days=2, hours=1), "FREQ=DAILY")
    weekly = await _create(client, _now() - timedelta(days=1), "FREQ=WEEKLY")
    soon = await _create(client, _now() + timedelta(hours=1), None)
    await _create(client, _now() - timedelta(hours=1), None)

    summary = (await client.get("/api/v1/dashboard/summary")).json()
    assert [r["id"] for r in summary["upcoming_reminders"]] == [soon["id"], repeat["id"]]
    assert len(summary["upcoming_reminders"][1]["next_occurrences"]) == 7

    listed = (await client.get(REMINDERS, params={"upcoming_hours": 48})).json()
    assert [r["id"] for r in listed["items"]] == [soon["id"], repeat["id"]]
    assert listed["total"] == 2

    everything = (await client.get(REMINDERS)).json()["items"]
    assert [r["id"] for r in everything[:3]] == [soon["id"], repeat["id"], weekly["id"]]
