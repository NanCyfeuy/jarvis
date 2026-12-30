from pathlib import Path
from typing import Any

import pytest
from httpx import AsyncClient, Response
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.database import build_engine, build_session_factory
from app.schemas.grade import DEFAULT_SCALE, Component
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


async def test_a_repeated_course_counts_once_with_its_best_letter(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "grades.db"):
        headers, _ = await _setup_owner(client)
        third = await _semester(client, headers, "Semester 3", "2025-08-01")
        fifth = await _semester(client, headers, "Semester 5", "2026-08-01")
        await _grade(client, headers, "Statistics", 3, "D", semester_id=third)
        await _grade(client, headers, "Databases", 3, "B", semester_id=third)
        await _grade(client, headers, "Ethics", 3, "A", semester_id=third)
        assert (await _read(client, headers))["has_repeated_courses"] is False

        await _grade(client, headers, "STATISTICS", 4, "B", semester_id=fifth)
        # A worse letter does not take the place of the better one.
        await _grade(client, headers, "ethics", 3, "C", semester_id=fifth)
        grades = await _read(client, headers)
        assert grades["has_repeated_courses"] is True
        # (4 * 3 + 3 * 3 + 3 * 4) / 10
        assert (grades["average"], grades["credits"]) == (3.3, 10)
        # Each semester keeps its own average.
        assert [(term["average"], term["credits"]) for term in grades["terms"]] == [
            (2.57, 7),
            (2.67, 9),
        ]


async def test_a_course_taken_again_does_not_add_its_credits_twice(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "grades.db"):
        headers, _ = await _setup_owner(client)
        fifth = await _semester(client, headers, "Semester 5", "2026-08-01")
        sixth = await _semester(client, headers, "Semester 6", "2027-02-01")
        await _grade(client, headers, "Databases", 3, "A")
        await _grade(client, headers, "Statistics", 3, "D")
        await _grade(client, headers, "statistics", 3, semester_id=fifth)
        grades = await _read(client, headers)
        assert (grades["average"], grades["credits"], grades["open_credits"]) == (2.5, 6, 3)
        assert grades["has_repeated_courses"] is True
        # Six credits in all: 3.5 * 6 - 12 = 9 points in the 3 that are taken again.
        target = await _target(client, headers, average=3.5)
        assert (target["credits"], target["state"], target["needed"]) == (3, "possible", 3.0)
        assert (await _target(client, headers, average=4))["needed"] == 4.0
        # The old letter stays if the new one is worse.
        safe = await _target(client, headers, average=2.5)
        assert (safe["state"], safe["needed"]) == ("safe", 0)
        # A number of credits that the user entered is taken as it is.
        asked = await _target(client, headers, average=3, credits=3)
        assert (asked["credits"], asked["needed"]) == (3, 4.0)

        # Open in two semesters, it is still one course.
        await _grade(client, headers, "Statistics", 3, semester_id=sixth)
        assert (await _read(client, headers))["open_credits"] == 3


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
        for item in simulate(components, DEFAULT_SCALE)["needed"]
    }


def test_the_simulation_tells_the_score_for_each_letter() -> None:
    needed = _needed((20, 85), (35, 78), (45, None))
    # 40.7 / 45 is 90.44: with 90.4 the A would be missed.
    assert needed["A"] == ("possible", 90.5)
    assert needed["A-"] == ("possible", 79.4)
    assert needed["B+"] == ("possible", 68.3)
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
        DEFAULT_SCALE,
    )
    assert (result["final_score"], result["final_letter"], result["needed"]) == (85.0, "A-", [])
    assert simulate([], DEFAULT_SCALE)["final_letter"] is None


async def _store(
    client: AsyncClient, headers: dict[str, str], url: str, *parts: tuple[Any, Any]
) -> Response:
    components = [{"name": "Part", "weight": weight, "score": score} for weight, score in parts]
    return await client.patch(url, json={"components": components}, headers=headers)


async def test_weights_are_checked(tmp_path: Path) -> None:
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


# Other universities have other letters.
OTHER_SCALE = [
    ("A", 4, 80),
    ("AB", 3.5, 75),
    ("B", 3, 65),
    ("C+", 2.5, 60),
    ("C", 2, 50),
    ("D", 1, 35),
    ("E", 0, 0),
]


async def _put_scale(
    client: AsyncClient, headers: dict[str, str], scale: list[tuple[str, float, float]] | None
) -> Response:
    letters = scale and [
        {"letter": letter, "points": points, "min_score": min_score}
        for letter, points, min_score in scale
    ]
    return await client.put(f"{URL}/scale", json={"scale": letters}, headers=headers)


def _letters(grades: dict) -> list[tuple[str, float, float]]:
    return [(item["letter"], item["points"], item["min_score"]) for item in grades["scale"]]


async def test_the_usual_scale_has_eight_letters(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "grades.db"):
        headers, _ = await _setup_owner(client)
        assert _letters(await _read(client, headers)) == [
            ("A", 4, 85),
            ("A-", 3.75, 80),
            ("B+", 3.5, 75),
            ("B", 3, 70),
            ("B-", 2.75, 65),
            ("C", 2, 50),
            ("D", 1, 40),
            ("E", 0, 0),
        ]
        # Lower case and the long minus of a phone keyboard are understood.
        grade = await _grade(client, headers, "Statistics", 3, " a\N{EN DASH} ")
        assert (grade["letter"], grade["points"]) == ("A-", 3.75)
        await _grade(client, headers, "Ethics", 1, "B-")
        assert (await _read(client, headers))["average"] == 3.5
        for letter in ("C+", "AB"):
            body = {"course": "Databases", "credits": 3, "letter": letter}
            refused = await client.post(URL, json=body, headers=headers)
            assert refused.status_code == 400
            assert refused.json()["error"]["code"] == "GRADE_LETTER_UNKNOWN"
        for field in ("letter", "target_letter"):
            refused = await client.patch(
                f"{URL}/{grade['id']}", json={field: "C+"}, headers=headers
            )
            assert refused.status_code == 400


async def test_everything_follows_another_scale(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "grades.db", allow_signup=True):
        headers, _ = await _setup_owner(client)
        other, _ = await _register_user(client, "two@example.com", "two")
        stored = await _put_scale(client, headers, OTHER_SCALE)
        assert stored.status_code == 200, stored.text
        assert _letters(stored.json()) == OTHER_SCALE
        assert len((await _read(client, other))["scale"]) == 8

        await _grade(client, headers, "Databases", 3, "ab")
        ethics = await _grade(client, headers, "Ethics", 1, "C+")
        assert (await _read(client, headers))["average"] == 3.25
        open_one = await _grade(client, headers, "Statistics", 4)
        parts = await _store(client, headers, f"{URL}/{open_one['id']}", (50, 80), (50, None))
        assert [(item["letter"], item["score"]) for item in parts.json()["needed"]] == [
            ("A", 80.0),
            ("AB", 70.0),
            ("B", 50.0),
            ("C+", 40.0),
            ("C", 20.0),
            ("D", -10.0),
        ]
        done = await _store(client, headers, f"{URL}/{open_one['id']}", (50, 80), (50, 71))
        assert done.json()["final_letter"] == "AB"

        # The best that can be reached is what the first letter is worth.
        assert (await _target(client, headers, average=3.6))["state"] == "possible"
        lower = [("A", 3.8, 80), *OTHER_SCALE[1:]]
        assert (await _put_scale(client, headers, lower)).status_code == 200
        assert (await _target(client, headers, average=3.6))["state"] == "unreachable"

        # A letter that a course has stays in the scale.
        for scale in ([item for item in OTHER_SCALE if item[0] != "AB"], None):
            kept = await _put_scale(client, headers, scale)
            assert kept.status_code == 409
            assert kept.json()["error"]["code"] == "GRADE_LETTER_IN_USE"
            assert "Databases" in kept.json()["error"]["message"]
        assert _letters(await _read(client, headers)) == lower
        # One that is only wished for goes away with the wish.
        databases = (await _read(client, headers))["terms"][0]["grades"][0]
        for grade, fields in ((databases, {"letter": "A"}), (ethics, {"letter": "B"})):
            url = f"{URL}/{grade['id']}"
            assert (await client.patch(url, json=fields, headers=headers)).status_code == 200
        await client.patch(f"{URL}/{open_one['id']}", json={"target_letter": "C+"}, headers=headers)
        reset = await _put_scale(client, headers, None)
        assert reset.status_code == 200, reset.text
        assert [item["letter"] for item in reset.json()["scale"]] == [
            item.letter for item in DEFAULT_SCALE
        ]
        assert [g["target_letter"] for g in reset.json()["terms"][0]["grades"]] == [None] * 3


@pytest.mark.parametrize(
    ("scale", "words"),
    [
        ([("A", 4.1, 80), ("E", 0, 0)], "A needs points from 0 to 4"),
        ([("A", 4, 80), ("E", -1, 0)], "E needs points from 0 to 4"),
        ([("A", 4, 101), ("E", 0, 0)], "A needs a lowest score from 0 to 100"),
        ([("A", 4, 80), ("B", 4, 70), ("E", 0, 0)], "B needs fewer points than A"),
        ([("A", 4, 80), ("B", 3, 80), ("E", 0, 0)], "B needs a lower score than A"),
        ([("A", 4, 80), ("a", 3, 70), ("E", 0, 0)], "A is in the scale twice"),
        ([("A", 4, 80), ("D", 1, 40)], "The lowest score of D must be 0"),
        ([("A", 4, 0)], "at least two letters"),
        ([], "at least two letters"),
    ],
)
async def test_a_wrong_scale_is_refused(
    tmp_path: Path, scale: list[tuple[str, float, float]], words: str
) -> None:
    async for client, _ in _make_client(tmp_path / "grades.db"):
        headers, _ = await _setup_owner(client)
        refused = await _put_scale(client, headers, scale)
        assert refused.status_code == 422
        assert refused.json()["error"]["code"] == "GRADE_SCALE_INVALID"
        assert words in refused.json()["error"]["message"]
        assert len((await _read(client, headers))["scale"]) == 8


async def test_the_assistant_follows_the_scale(tmp_path: Path) -> None:
    async for client, settings in _make_client(tmp_path / "grades.db"):
        headers, user = await _setup_owner(client)
        await _grade(client, headers, "Ethics", 2, "B")
        engine = build_engine(settings)
        try:
            async with build_session_factory(engine)() as db:
                # Refused at once, not after the approval.
                unknown = await _ask(db, user, course="Ethics", letter="AB")
                assert unknown.state == "failed" and unknown.proposal is None
                assert "A-, B+, B, B-" in str(unknown.output) + unknown.summary
                await db.rollback()

                await _put_scale(client, headers, OTHER_SCALE)
                asked = await _ask(db, user, course="Ethics", letter="ab")
                await approve_action_proposal(db, user, asked.proposal.id, settings=settings)
                assert (await _read(client, headers))["average"] == 3.5
                # What was before is gone from the scale by now.
                without = [item for item in OTHER_SCALE if item[0] != "B"]
                assert (await _put_scale(client, headers, without)).status_code == 200
                undo = f"/api/v1/actions/{asked.proposal.id}/undo"
                assert (await client.post(undo, headers=headers)).status_code == 400
                assert (await _read(client, headers))["average"] == 3.5
        finally:
            await engine.dispose()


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
