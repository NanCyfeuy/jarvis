"""Sleep, water and weight: their days, limits and goals, and the tools."""

import asyncio
from contextlib import asynccontextmanager
from datetime import UTC, date, datetime, timedelta
from pathlib import Path
from typing import Any
from zoneinfo import ZoneInfo

import pytest
from httpx import AsyncClient

from app.core.database import build_engine, build_session_factory
from app.services import health as health_service
from app.services.autonomy import undo_action_proposal
from app.services.health import minutes_asleep
from app.services.tools import dispatch_tool_call
from tests.test_core_crud import _make_client, _register_user, _setup_owner

BASE = "/api/v1/health-log"
Headers = dict[str, str]
_client = asynccontextmanager(_make_client)


def _day(days: int = 0) -> str:
    return (datetime.now(UTC).date() + timedelta(days=days)).isoformat()


async def _get(client: AsyncClient, headers: Headers) -> Any:
    response = await client.get(BASE, headers=headers)
    assert response.status_code == 200, response.text
    return response.json()


async def _put(client: AsyncClient, headers: Headers, path: str, **body: Any) -> Any:
    response = await client.put(f"{BASE}/{path}", headers=headers, json=body)
    assert response.status_code == 200, response.text
    return response.json()


def _code(response: Any) -> tuple[int, str]:
    return response.status_code, response.json()["error"]["code"]


def test_a_night_is_as_long_as_it_was() -> None:
    jakarta, berlin = ZoneInfo("Asia/Jakarta"), ZoneInfo("Europe/Berlin")
    day = date(2028, 3, 1)
    # Over midnight, from the leap day into March.
    assert minutes_asleep(day, "23:40", "06:20", jakarta) == 400
    assert minutes_asleep(day, "00:10", "06:20", jakarta) == 370
    assert minutes_asleep(day, "00:00", "00:01", jakarta) == 1
    assert minutes_asleep(day, "00:01", "00:00", jakarta) == 1439
    # The clock moves forward an hour in one night and back in another.
    assert minutes_asleep(date(2026, 3, 29), "23:00", "07:00", berlin) == 420
    assert minutes_asleep(date(2026, 10, 25), "23:00", "07:00", berlin) == 540


async def test_each_part_works_alone(tmp_path: Path) -> None:
    async with _client(tmp_path / "health.db") as (client, _):
        headers, _ = await _setup_owner(client)
        assert await _get(client, headers) == {
            "today": _day(),
            "sleep": [],
            "water": {"day": _day(), "glasses": 0, "goal": 8},
            "weights": [],
            "weight_change": None,
            "weight_target": None,
        }
        night = await _put(client, headers, f"sleep/{_day()}", start="23:40", end="06:20")
        assert night == {"day": _day(), "start": "23:40", "end": "06:20", "minutes": 400}
        # A second one takes the place of the first.
        await _put(client, headers, f"sleep/{_day()}", start="01:00", end="06:00")
        found = await _get(client, headers)
        assert [entry["minutes"] for entry in found["sleep"]] == [300]
        assert (found["water"]["glasses"], found["weights"]) == (0, [])
        gone = await client.delete(f"{BASE}/sleep/{_day()}", headers=headers)
        assert gone.status_code == 204
        assert (await _get(client, headers))["sleep"] == []


async def test_two_taps_are_two_glasses(tmp_path: Path) -> None:
    async with _client(tmp_path / "health.db") as (client, _):
        headers, _ = await _setup_owner(client)

        async def drink(change: int = 1, **body: Any) -> Any:
            return await client.post(
                f"{BASE}/water", headers=headers, json={"change": change, **body}
            )

        await asyncio.gather(drink(), drink(), drink())
        assert (await _get(client, headers))["water"]["glasses"] == 3
        assert (await drink(-3)).json()["glasses"] == 0
        assert _code(await drink(-1)) == (400, "TOO_MANY_GLASSES")
        assert (await drink(99)).json()["glasses"] == 99
        assert _code(await drink()) == (400, "TOO_MANY_GLASSES")
        # Another day has its own glasses.
        assert (await drink(2, day=_day(-1))).json()["glasses"] == 2
        assert (await _get(client, headers))["water"]["glasses"] == 99
        goal = await client.patch(f"{BASE}/settings", headers=headers, json={"water_goal": 6})
        assert goal.json()["water"]["goal"] == 6


async def test_weight_is_compared_with_a_month_before(tmp_path: Path) -> None:
    async with _client(tmp_path / "health.db") as (client, _):
        headers, _ = await _setup_owner(client)
        await _put(client, headers, f"weight/{_day()}", kg=64.2)
        # Too close, and too far away, to speak of a month.
        await _put(client, headers, f"weight/{_day(-14)}", kg=64)
        await _put(client, headers, f"weight/{_day(-46)}", kg=70)
        assert (await _get(client, headers))["weight_change"] is None
        await _put(client, headers, f"weight/{_day(-40)}", kg=66)
        await _put(client, headers, f"weight/{_day(-29)}", kg=65.3)
        found = await _get(client, headers)
        assert found["weight_change"] == {"since": _day(-29), "kg": -1.1}
        assert [entry["kg"] for entry in found["weights"]] == [64.2, 64, 65.3, 66, 70]
        # No target is there until the user enters one, and it can go again.
        assert found["weight_target"] is None
        for target in (62, None):
            response = await client.patch(
                f"{BASE}/settings", headers=headers, json={"weight_target": target}
            )
            assert response.json()["weight_target"] == target
            assert response.json()["water"]["goal"] == 8


async def test_limits(tmp_path: Path) -> None:
    async with _client(tmp_path / "health.db") as (client, _):
        headers, _ = await _setup_owner(client)
        for path, body in (
            ("sleep", {"start": "24:00", "end": "06:00"}),
            ("sleep", {"start": "7:00", "end": "08:00"}),
            ("sleep", {"start": "07:00"}),
            ("weight", {"kg": 19.9}),
            ("weight", {"kg": 501}),
            ("weight", {"kg": True}),
        ):
            response = await client.put(f"{BASE}/{path}/{_day()}", headers=headers, json=body)
            assert response.status_code == 422, body
        for body in ({"water_goal": 0}, {"water_goal": 31}, {"weight_target": 5}):
            response = await client.patch(f"{BASE}/settings", headers=headers, json=body)
            assert response.status_code == 422, body
        same = {"start": "06:00", "end": "06:00"}
        response = await client.put(f"{BASE}/sleep/{_day()}", headers=headers, json=same)
        assert _code(response) == (400, "SLEEP_WITHOUT_LENGTH")
        ahead = _day(2)
        for response in (
            await client.put(f"{BASE}/weight/{ahead}", headers=headers, json={"kg": 60}),
            await client.post(f"{BASE}/water", headers=headers, json={"day": ahead}),
        ):
            assert _code(response) == (400, "DATE_IN_FUTURE")


@pytest.mark.parametrize("zone", ["Pacific/Kiritimati", "Pacific/Pago_Pago"])
async def test_the_glasses_start_again_at_midnight_of_the_user(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, zone: str
) -> None:
    class Clock(datetime):
        moment = datetime(2028, 2, 29, 10, 30, tzinfo=UTC)

        @classmethod
        def now(cls, tz: Any = None) -> datetime:
            return cls.moment.astimezone(tz)

    async with _client(tmp_path / "health.db") as (client, _):
        headers, _ = await _setup_owner(client)
        await client.patch("/api/v1/preferences", headers=headers, json={"timezone": zone})
        monkeypatch.setattr(health_service, "datetime", Clock)
        water = (await client.post(f"{BASE}/water", headers=headers, json={})).json()
        # 14 hours ahead the leap day is over, and 11 behind it has not begun.
        expected = {"Pacific/Kiritimati": "2028-03-01", "Pacific/Pago_Pago": "2028-02-28"}
        assert (water["day"], water["glasses"]) == (expected[zone], 1)
        Clock.moment += timedelta(days=1)
        assert (await _get(client, headers))["water"]["glasses"] == 0


async def test_another_user_reaches_nothing(tmp_path: Path) -> None:
    async with _client(tmp_path / "health.db", allow_signup=True) as (client, _):
        headers, _ = await _setup_owner(client)
        await _put(client, headers, f"weight/{_day()}", kg=64.2)
        await _put(client, headers, f"sleep/{_day()}", start="23:00", end="06:00")
        await client.post(f"{BASE}/water", headers=headers, json={"change": 3})
        mine = await _get(client, headers)
        other, _ = await _register_user(client, "other@example.com", "other")
        found = await _get(client, other)
        assert (found["sleep"], found["weights"], found["water"]["glasses"]) == ([], [], 0)
        await client.delete(f"{BASE}/weight/{_day()}", headers=other)
        await client.delete(f"{BASE}/sleep/{_day()}", headers=other)
        await client.patch(f"{BASE}/settings", headers=other, json={"weight_target": 50})
        assert await _get(client, headers) == mine
        for query, kinds in (("tidur", ["sleep"]), ("Berat", ["weight"]), ("minum air", ["water"])):
            hits = await client.get("/api/v1/search", headers=headers, params={"q": query})
            assert [hit["kind"] for hit in hits.json()["health"]["items"]] == kinds
            hits = await client.get("/api/v1/search", headers=other, params={"q": query})
            assert hits.json()["health"]["total"] == 0


async def test_the_assistant_writes_and_takes_back(tmp_path: Path) -> None:
    async with _client(tmp_path / "health.db") as (client, cfg):
        headers, user_id = await _setup_owner(client)
        await _put(client, headers, f"weight/{_day()}", kg=65)
        engine = build_engine(cfg)
        async with build_session_factory(engine)() as db:

            async def call(tool: str, **arguments: Any) -> Any:
                return await dispatch_tool_call(db, user_id, tool_name=tool, arguments=arguments)

            water = await call("log_water", glasses=2)
            night = await call("log_sleep", start="22:30", end="05:00")
            weight = await call("log_weight", kg=64.5)
            for made in (water, night, weight):
                assert made.output["executed"], made.output
            found = (await call("get_health")).output
            assert found["water"]["glasses"] == 2
            assert found["sleep"][0]["minutes"] == 390
            assert found["weights"][0]["kg"] == 64.5

            # One of the two glasses is already gone when the call is taken back.
            await client.post(f"{BASE}/water", headers=headers, json={"change": -1})
            for made in (water, night, weight):
                await undo_action_proposal(db, user_id, made.proposal.id)
            found = (await call("get_health")).output
            assert (found["water"]["glasses"], found["sleep"]) == (0, [])
            assert found["weights"][0]["kg"] == 65
            for tool, arguments in (
                ("log_water", {"glasses": 0}),
                ("log_sleep", {"start": "22:00"}),
                ("log_weight", {"kg": 3}),
            ):
                assert (await call(tool, **arguments)).state == "failed"
        await engine.dispose()
