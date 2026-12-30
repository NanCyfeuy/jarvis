from pathlib import Path
from typing import Any

from httpx import AsyncClient, Response
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.database import build_engine, build_session_factory
from app.schemas.grade import DEFAULT_LIMITS, Component
from app.services.autonomy import approve_action_proposal
from app.services.grade import simulate
from app.services.tools import dispatch_tool_call
from tests.test_core_crud import _make_client, _register_user, _setup_owner

URL = "/api/v1/grades"


async def _semester(client: AsyncClient, headers: dict[str, str], name: str, start: str) -> str:
    resp = await client.post(
        "/api/v1/semesters",
        json={"name": name, "start_day": start, "end_day": f"{int(start[:4]) + 1}-12-31"},
        headers=headers,
    )
    assert resp.status_code == 201, resp.text
    return resp.json()["id"]


async def _grade(
    client: AsyncClient,
    headers: dict[str, str],
    course: str,
    credits: int,
    letter: str | None = None,
    **fields: Any,
) -> dict:
    body = {"course": course, "credits": credits, "letter": letter, **fields}
    resp = await client.post(URL, json=body, headers=headers)
    assert resp.status_code == 201, resp.text
    return resp.json()


async def _read(client: AsyncClient, headers: dict[str, str]) -> dict:
    resp = await client.get(URL, headers=headers)
    assert resp.status_code == 200, resp.text
    return resp.json()


async def test_averages_are_weighted_by_credits(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "grades.db"):
        assert (await client.get(URL)).status_code == 401
        headers, _ = await _setup_owner(client)
        empty = await _read(client, headers)
        assert (empty["average"], empty["credits"], empty["terms"]) == (None, 0, [])
        assert empty["limits"] == DEFAULT_LIMITS

        fifth = await _semester(client, headers, "Semester 5", "2026-08-01")
        for course, credits, letter in (
            ("Reinforcement Learning", 3, "A"),
            ("Statistics", 3, "B+"),
            ("Databases", 4, "A"),
            ("Ethics", 2, "B"),
            ("Networks", 3, "B+"),
            ("Seminar", 0, "E"),
            ("Thesis", 6, None),
        ):
            await _grade(client, headers, course, credits, letter, semester_id=fifth)
        for number, average, credits in ((2, 3.4, 20), (4, 3.6, 20)):
            resp = await client.post(
                f"{URL}/earlier",
                json={"number": number, "average": average, "credits": credits},
                headers=headers,
            )
            assert resp.status_code == 201, resp.text

        grades = await _read(client, headers)
        assert [(t["name"], t["number"], t["average"], t["credits"]) for t in grades["terms"]] == [
            ("Semester 5", None, 3.67, 15),
            (None, 4, 3.6, 20),
            (None, 2, 3.4, 20),
        ]
        # (55 + 72 + 68) / 55
        assert (grades["average"], grades["credits"]) == (3.55, 55)
        assert grades["open_credits"] == 6

        # The grades outlive their semester.
        await client.delete(f"/api/v1/semesters/{fifth}", headers=headers)
        kept = await _read(client, headers)
        assert kept["average"] == 3.55
        assert (kept["terms"][0]["semester_id"], kept["terms"][0]["name"]) == (None, None)


async def test_nothing_counts_without_credits_or_letters(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "grades.db"):
        headers, _ = await _setup_owner(client)
        await _grade(client, headers, "Seminar", 0, "A")
        await _grade(client, headers, "Thesis", 6)
        grades = await _read(client, headers)
        assert (grades["average"], grades["credits"]) == (None, 0)
        assert grades["terms"][0]["average"] is None


async def test_a_grade_is_changed_and_deleted(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "grades.db", allow_signup=True):
        headers, _ = await _setup_owner(client)
        other, _ = await _register_user(client, "two@example.com", "two")
        semester = await _semester(client, headers, "Semester 5", "2026-08-01")
        grade = await _grade(client, headers, " Statistics ", 3, "B", semester_id=semester)
        assert grade["course"] == "Statistics"
        same = await client.post(
            URL,
            json={"course": "statistics", "credits": 3, "semester_id": semester},
            headers=headers,
        )
        assert (same.status_code, same.json()["error"]["code"]) == (409, "GRADE_EXISTS")
        # In another semester it is the course taken again.
        again = await _grade(client, headers, "Statistics", 3, "A")
        url = f"{URL}/{grade['id']}"
        clash = await client.patch(
            f"{URL}/{again['id']}", json={"semester_id": semester}, headers=headers
        )
        assert clash.status_code == 409
        changed = await client.patch(
            url, json={"letter": None, "credits": 4, "course": "STATISTICS"}, headers=headers
        )
        assert changed.status_code == 200, changed.text
        assert (changed.json()["letter"], changed.json()["credits"]) == (None, 4)

        assert (await _read(client, other))["terms"] == []
        assert (await client.patch(url, json={"credits": 1}, headers=other)).status_code == 404
        assert (await client.delete(url, headers=other)).status_code == 404
        foreign = await client.post(
            URL, json={"course": "X", "credits": 1, "semester_id": semester}, headers=other
        )
        assert foreign.status_code == 404
        assert (await client.delete(url, headers=headers)).status_code == 204
        assert (await client.delete(url, headers=headers)).status_code == 404


async def test_earlier_semesters_belong_to_one_user_and_exist_once(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "grades.db", allow_signup=True):
        headers, _ = await _setup_owner(client)
        other, _ = await _register_user(client, "two@example.com", "two")
        body = {"number": 1, "average": 3.25, "credits": 20}
        made = await client.post(f"{URL}/earlier", json=body, headers=headers)
        url = f"{URL}/earlier/{made.json()['id']}"
        twice = await client.post(f"{URL}/earlier", json=body, headers=headers)
        assert (twice.status_code, twice.json()["error"]["code"]) == (
            409,
            "EARLIER_SEMESTER_EXISTS",
        )
        assert (await client.post(f"{URL}/earlier", json=body, headers=other)).status_code == 201
        assert (await client.put(url, json=body, headers=other)).status_code == 404
        assert (await client.delete(url, headers=other)).status_code == 404
        changed = await client.put(url, json={**body, "average": 3.5}, headers=headers)
        assert changed.json()["average"] == 3.5
        assert (await client.delete(url, headers=headers)).status_code == 204
        for wrong in ({"average": 4.01}, {"average": 3.333}, {"credits": 0}, {"number": 0}):
            resp = await client.post(f"{URL}/earlier", json={**body, **wrong}, headers=headers)
            assert resp.status_code == 422


async def _target(client: AsyncClient, headers: dict[str, str], **body: Any) -> dict:
    resp = await client.put(f"{URL}/target", json=body, headers=headers)
    assert resp.status_code == 200, resp.text
    return resp.json()["target"]


async def test_the_target_says_what_the_next_credits_need(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "grades.db"):
        headers, _ = await _setup_owner(client)
        assert (await _target(client, headers, average=3.5))["state"] == "no_credits"
        await client.post(
            f"{URL}/earlier", json={"number": 1, "average": 3.49, "credits": 60}, headers=headers
        )
        await _grade(client, headers, "Databases", 24, "B+")
        # 402.5 - 293.4 = 109.1 points in 31 credits; rounded up, so that it is enough.
        target = await _target(client, headers, average=3.5, credits=31)
        assert target == {
            "average": 3.5,
            "credits": 31,
            "follows_open_courses": False,
            "state": "possible",
            "needed": 3.52,
        }
        high = await _target(client, headers, average=3.9, credits=20)
        assert (high["state"], high["needed"] > 4) == ("unreachable", True)
        assert (await _target(client, headers, average=0.5, credits=1))["state"] == "safe"

        # Without a number of credits it follows the courses that have no letter yet.
        assert (await _target(client, headers, average=3.4))["state"] == "reached"
        await _grade(client, headers, "Thesis", 6)
        target = await _target(client, headers, average=3.55)
        assert (target["credits"], target["follows_open_courses"]) == (6, True)
        assert (
            await client.put(f"{URL}/target", json={"average": 4.1}, headers=headers)
        ).status_code == 422
        assert (await client.delete(f"{URL}/target", headers=headers)).status_code == 204
        assert (await _read(client, headers))["target"] is None


def _needed(*scores: tuple[float, float | None]) -> dict[str, tuple[str, float]]:
    components = [Component(name="x", weight=weight, score=score) for weight, score in scores]
    return {
        item.letter: (item.state, item.score)
        for item in simulate(components, DEFAULT_LIMITS)["needed"]
    }


def test_the_simulation_tells_the_score_for_each_letter() -> None:
    needed = _needed((20, 85), (35, 78), (45, None))
    # 40.7 / 45 is 90.44: with 90.4 the A would be missed.
    assert needed["A"] == ("possible", 90.5)
    assert needed["B+"] == ("possible", 79.4)
    assert needed["B"] == ("possible", 57.2)
    # Two open parts need this on average.
    assert _needed((40, 80), (30, None), (30, None))["B"] == ("possible", 63.4)
    assert _needed((60, 50), (40, None))["A"][0] == "unreachable"
    assert _needed((50, 80), (50, None))["D"][0] == "safe"
    # Exactly 100 can still be reached, and exactly 0 is safe.
    assert _needed((15, 0), (85, None))["A"] == ("possible", 100.0)
    assert _needed((50, 80), (50, None))["D"] == ("safe", 0.0)


def test_a_simulation_without_open_parts_is_the_result() -> None:
    result = simulate(
        [Component(name="a", weight=50, score=90), Component(name="b", weight=50, score=79.99)],
        DEFAULT_LIMITS,
    )
    assert (result["final_score"], result["final_letter"], result["needed"]) == (85.0, "B+", [])
    assert simulate([], DEFAULT_LIMITS)["final_letter"] is None


async def _store(
    client: AsyncClient, headers: dict[str, str], url: str, *parts: tuple[Any, Any]
) -> Response:
    components = [{"name": "Part", "weight": weight, "score": score} for weight, score in parts]
    return await client.patch(url, json={"components": components}, headers=headers)


async def test_weights_and_limits_are_checked(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "grades.db"):
        headers, _ = await _setup_owner(client)
        grade = await _grade(client, headers, "Statistics", 3)
        url = f"{URL}/{grade['id']}"

        for parts in (((60, 80), (50, None)), ((60, 80),), ((0, 1), (100, 1)), ((100, 101),)):
            assert (await _store(client, headers, url, *parts)).status_code == 422
        too_many = await _store(client, headers, url, (60, 80), (50, None))
        assert "add up to 110, not to 100" in too_many.text
        thirds = await _store(client, headers, url, (33.33, 80), (33.33, 70), (33.34, None))
        assert thirds.status_code == 200, thirds.text
        assert thirds.json()["known_average"] == 75.0
        assert (await _store(client, headers, url)).json()["needed"] == []

        limits = {"A": 80, "B+": 75, "B": 65, "C+": 60, "C": 50, "D": 35}
        await _store(client, headers, url, (50, 80), (50, None))
        changed = await client.put(f"{URL}/limits", json={"limits": limits}, headers=headers)
        assert list(changed.json()["limits"].items()) == list(limits.items())
        assert changed.json()["terms"][0]["grades"][0]["needed"][0]["score"] == 80.0
        for wrong in ({**limits, "A": 75}, {**limits, "D": 0}, {"A": 80}, {**limits, "E": 1}):
            resp = await client.put(f"{URL}/limits", json={"limits": wrong}, headers=headers)
            assert resp.status_code == 422
        reset = await client.put(f"{URL}/limits", json={"limits": None}, headers=headers)
        assert reset.json()["limits"] == DEFAULT_LIMITS


async def _ask(db: AsyncSession, user_id: str, **arguments: Any) -> Any:
    return await dispatch_tool_call(db, user_id, tool_name="set_grade", arguments=arguments)


async def test_the_assistant_reads_grades_and_asks_before_it_stores_one(tmp_path: Path) -> None:
    async for client, settings in _make_client(tmp_path / "grades.db"):
        headers, user = await _setup_owner(client)
        await _semester(client, headers, "Semester 5", "2026-08-01")
        loose = await _grade(client, headers, "Ethics", 2)
        engine = build_engine(settings)
        try:
            async with build_session_factory(engine)() as db:
                asked = await _ask(db, user, course="Statistics", letter="B+", credits=3)
                assert asked.proposal.status == "pending"
                assert (await _read(client, headers))["credits"] == 0
                await approve_action_proposal(db, user, asked.proposal.id, settings=settings)
                ethics = await _ask(db, user, course="ethics", letter="A")
                await approve_action_proposal(db, user, ethics.proposal.id, settings=settings)
                listed = await dispatch_tool_call(db, user, tool_name="list_grades", arguments={})
                assert listed.output["credits"] == 5
                assert listed.output["average"] == 3.7
                [first] = listed.output["terms"][0]["grades"]
                assert (first["course"], first["letter"]) == ("Statistics", "B+")

                higher = await _ask(db, user, course="STATISTICS", letter="A")
                await approve_action_proposal(db, user, higher.proposal.id, settings=settings)
                for proposal, average in ((higher, 3.7), (asked, 4.0)):
                    undo = f"/api/v1/actions/{proposal.proposal.id}/undo"
                    assert (await client.post(undo, headers=headers)).status_code == 200
                    assert (await _read(client, headers))["average"] == average
        finally:
            await engine.dispose()
        grades = (await _read(client, headers))["terms"][0]["grades"]
        assert [(item["id"], item["letter"]) for item in grades] == [(loose["id"], "A")]
