"""One search over tasks, notes, classes, grades, transactions, habits and flash cards."""

from pathlib import Path
from typing import Any

from httpx import AsyncClient

from tests.test_core_crud import _make_client, _register_user, _setup_owner

BASE = "/api/v1/search"
KINDS = ["tasks", "notes", "classes", "grades", "transactions", "habits"]
OTHERS = {"events", "debts", "subscriptions", "journal", "health", "decks", "cards"}


async def _post(client: AsyncClient, headers: dict[str, str], path: str, **body: Any) -> Any:
    response = await client.post(f"/api/v1/{path}", headers=headers, json=body)
    assert response.status_code in (200, 201), response.text
    return response.json()


async def _search(client: AsyncClient, headers: dict[str, str], q: str, **more: Any) -> Any:
    response = await client.get(BASE, headers=headers, params={"q": q, **more})
    assert response.status_code == 200, response.text
    return response.json()


async def _totals(client: AsyncClient, headers: dict[str, str], q: str) -> list[int]:
    found = await _search(client, headers, q)
    assert set(found) == OTHERS.union(KINDS)
    return [found[kind]["total"] for kind in KINDS]


async def _fill(client: AsyncClient, headers: dict[str, str]) -> None:
    await _post(client, headers, "tasks", title="Soal anova", project_tag="Statistika")
    await _post(client, headers, "tasks", title="Lain", description="Hitung ANOVA_2 100%")
    await _post(client, headers, "notes", title="Rumus", body="Anova satu arah")
    await _post(
        client,
        headers,
        "classes",
        course="Statistika Anova",
        place="Lab_1",
        weekdays=[1],
        start_time="08:00",
        end_time="09:40",
    )
    await _post(
        client,
        headers,
        "finance/transactions",
        tx_type="expense",
        amount=45000,
        category="shopping",
        description="Buku anova",
        notes="diskon 100%",
        occurred_at="2026-11-12T05:00:00Z",
    )
    await _post(client, headers, "habits", name="Latihan anova")
    await _post(client, headers, "grades", course="Anova lanjut", credits=3, letter="B+")


async def test_search_looks_everywhere(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "search.db"):
        headers, _uid = await _setup_owner(client)
        assert await _totals(client, headers, "anova") == [0] * 6
        await _fill(client, headers)
        assert await _totals(client, headers, "AnOvA") == [2, 1, 1, 1, 1, 1]
        # Every word has to be there, in whatever field.
        assert await _totals(client, headers, "statistika anova") == [1, 0, 1, 0, 0, 0]
        assert await _totals(client, headers, "anova_2") == [1, 0, 0, 0, 0, 0]
        assert await _totals(client, headers, "100%") == [1, 0, 0, 0, 1, 0]
        assert await _totals(client, headers, "_") == [1, 0, 1, 0, 0, 0]
        assert await _totals(client, headers, "%%") == [0] * 6
        assert await _totals(client, headers, "\\") == [0] * 6
        for blank in ("", "   "):
            assert await _totals(client, headers, blank) == [0] * 6

        found = await _search(client, headers, "anova")
        assert {task["title"] for task in found["tasks"]["items"]} == {"Soal anova", "Lain"}
        assert found["notes"]["items"][0]["preview"] == "Anova satu arah"
        assert found["classes"]["items"][0]["place"] == "Lab_1"
        payment = found["transactions"]["items"][0]
        wallets = await client.get("/api/v1/finance/wallets", headers=headers)
        names = {wallet["id"]: wallet["name"] for wallet in wallets.json()["items"]}
        assert payment["amount"] == 45000
        assert payment["wallet_name"] == names[payment["wallet_id"]] != ""
        assert found["habits"]["items"][0]["name"] == "Latihan anova"


async def test_search_finds_grades_by_course_semester_and_letter(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "search.db"):
        headers, _uid = await _setup_owner(client)
        semesters = [
            await _post(client, headers, "semesters", name=name, start_day=start, end_day=end)
            for name, start, end in [
                ("Ganjil 2025", "2025-08-01", "2025-12-31"),
                ("Ganjil 2026", "2026-08-01", "2026-12-31"),
            ]
        ]
        for course, semester, letter in [
            ("Statistika", semesters[0], "A-"),
            ("Statistika", semesters[1], None),
            ("Basis Data", semesters[1], "A"),
            ("Etika", None, "B+"),
        ]:
            await _post(
                client,
                headers,
                "grades",
                course=course,
                credits=3,
                semester_id=semester and semester["id"],
                letter=letter,
            )

        old = ("Statistika", "Ganjil 2025", "A-")
        new = ("Statistika", "Ganjil 2026", None)
        data = ("Basis Data", "Ganjil 2026", "A")
        ethics = ("Etika", None, "B+")
        for query, expected in {
            "statistika": [new, old],
            "2026": [data, new],
            "statistika 2025": [old],
            "a-": [old],
            "b+ etika": [ethics],
            "b+ statistika": [],
        }.items():
            grades = (await _search(client, headers, query))["grades"]
            hits = [(g["course"], g["semester"], g["letter"]) for g in grades["items"]]
            assert (hits, grades["total"]) == (expected, len(expected)), query
        first = (await _search(client, headers, "ganjil", limit=1))["grades"]
        assert (len(first["items"]), first["total"]) == (1, 3)


async def _cards(
    client: AsyncClient, headers: dict[str, str], q: str
) -> tuple[list[str], list[str]]:
    """The names of the decks and the questions that a search finds."""
    found = await _search(client, headers, q)
    return (
        [item["name"] for item in found["decks"]["items"]],
        [item["question"] for item in found["cards"]["items"]],
    )


async def test_search_finds_decks_and_cards(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "search.db", allow_signup=True):
        headers, _uid = await _setup_owner(client)
        other, _ = await _register_user(client, "other@example.com", "other")
        assert (await _search(client, headers, "anova"))["cards"] == {"items": [], "total": 0}
        deck = await _post(client, headers, "cards/decks", name="Uji Anova", course="Statistika")
        await _post(client, headers, "cards/decks", name="Lain")
        cards = [
            {"question": "Rumus F", "answer": "kata " * 90 + "ANOVA_2 100% " + "kata " * 90},
            {"question": "Apa itu anova?", "answer": "Uji rerata"},
        ]
        await _post(client, headers, f"cards/decks/{deck['id']}/cards", items=cards)

        assert await _cards(client, headers, "AnOvA") == (
            ["Uji Anova"],
            ["Apa itu anova?", "Rumus F"],
        )
        # Every word has to be there, in the question or the answer.
        assert await _cards(client, headers, "anova rerata") == ([], ["Apa itu anova?"])
        assert await _cards(client, headers, "statistika uji") == (["Uji Anova"], [])
        assert await _cards(client, headers, "_2 0%") == ([], ["Rumus F"])
        assert await _cards(client, headers, "%%") == ([], [])

        found = await _search(client, headers, "anova_2")
        hit = found["cards"]["items"][0]
        assert (hit["deck"], hit["deck_id"]) == ("Uji Anova", deck["id"])
        assert hit["answer"] == cards[0]["answer"].strip()
        assert "ANOVA_2" in hit["preview"] and len(hit["preview"]) < 170
        found = await _search(client, headers, "anova", limit=1)
        assert (len(found["cards"]["items"]), found["cards"]["total"]) == (1, 2)
        assert (found["decks"]["items"][0]["cards"], found["decks"]["items"][0]["due"]) == (2, 2)
        theirs = await _search(client, other, "anova")
        assert theirs["cards"]["total"] == theirs["decks"]["total"] == 0


async def test_search_orders_tasks_and_counts_beyond_its_limit(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "search.db"):
        headers, _uid = await _setup_owner(client)
        done = await _post(client, headers, "tasks", title="Baca a")
        await client.patch(f"/api/v1/tasks/{done['id']}", headers=headers, json={"status": "done"})
        await _post(client, headers, "tasks", title="Lain", description="baca")
        await _post(client, headers, "tasks", title="Baca b")
        found = (await _search(client, headers, "baca"))["tasks"]
        assert [task["title"] for task in found["items"]] == ["Baca b", "Lain", "Baca a"]
        first = (await _search(client, headers, "baca", limit=1))["tasks"]
        assert ([task["title"] for task in first["items"]], first["total"]) == (["Baca b"], 3)


async def test_search_finds_only_what_is_the_users_own(tmp_path: Path) -> None:
    async for client, _ in _make_client(tmp_path / "search.db", allow_signup=True):
        headers, _uid = await _setup_owner(client)
        other, _ = await _register_user(client, "other@example.com", "other")
        await _fill(client, headers)
        assert await _totals(client, other, "anova") == [0] * 6
        assert (await client.get(BASE, params={"q": "anova"})).status_code == 401
        for params in ({}, {"q": "a" * 201}, {"q": "a", "limit": 0}):
            response = await client.get(BASE, headers=headers, params=params)
            assert response.status_code == 422, params
