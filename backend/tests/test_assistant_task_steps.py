"""How the assistant arranges tasks as steps, and what it is told about its own changes."""

from pathlib import Path
from typing import Any

from sqlalchemy import select

from app.models.autonomy import ActionProposal
from app.models.conversation import Conversation
from app.services.context_builder import build_chat_messages
from app.services.tools import dispatch_tool_call
from tests.assistant import Assistant, assistant

_MAIN = "Acara kampus"


async def _task(ai: Assistant, title: str, *, other: bool = False, **more: Any) -> str:
    return (await ai.send("POST", "/tasks", {"title": title, **more}, other=other))["id"]


async def _tree(ai: Assistant) -> dict[str, list[str]]:
    """The titles of the main tasks, each with those of its steps."""
    items = (await ai.get("/tasks"))["items"]
    return {
        main["title"]: sorted(
            item["title"] for item in items if item["parent_task_id"] == main["id"]
        )
        for main in items
        if main["parent_task_id"] is None
    }


async def test_a_breakdown_makes_the_main_task_with_its_steps(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        card = await ai.asks(
            "propose_task_breakdown",
            project_title=_MAIN,
            project_tag="Panitia",
            due_at="2027-02-01T12:00:00",
            tasks=[{"title": "Baca"}, {"title": "Tulis", "priority": "high"}],
        )
        done = await ai.approve(card)
        assert await _tree(ai) == {_MAIN: ["Baca", "Tulis"]}
        items = {item["title"]: item for item in (await ai.get("/tasks"))["items"]}
        assert items[_MAIN]["due_at"].startswith("2027-02-01")
        assert {item["project_tag"] for item in items.values()} == {"Panitia"}
        assert items["Tulis"]["priority"] == "high"
        await ai.undo(done)
        assert await _tree(ai) == {}


async def test_separate_tasks_become_steps_of_the_task_that_exists(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        main = await _task(ai, _MAIN, project_tag="Panitia")
        first = await _task(ai, "Baca", project_tag=_MAIN)
        await _task(ai, "Tulis", project_tag=_MAIN)
        elsewhere = await _task(ai, "Uji", project_tag="Lain")
        card = await ai.asks(
            "propose_task_breakdown",
            project_title=_MAIN.lower(),
            # By its ID, by its title alone, and new although another project has such a task.
            tasks=[
                {"task_id": first, "due_at": "2027-01-04T10:00:00+07:00"},
                {"title": "Tulis"},
                {"title": "Uji"},
                {"title": "Tulis"},
            ],
        )
        assert card.payload["parent_task_id"] == main
        assert [item["title"] for item in card.payload["tasks"]] == ["Baca", "Tulis", "Uji"]
        done = await ai.approve(card)
        assert await _tree(ai) == {_MAIN: ["Baca", "Tulis", "Uji"], "Uji": []}
        moved = await ai.get(f"/tasks/{first}")
        assert (moved["project_tag"], moved["due_at"][:10]) == ("Panitia", "2027-01-04")
        assert done.result is not None and len(done.result["created_task_ids"]) == 1

        await ai.undo(done)
        assert await _tree(ai) == {_MAIN: [], "Baca": [], "Tulis": [], "Uji": []}
        back = await ai.get(f"/tasks/{first}")
        assert (back["project_tag"], back["due_at"]) == (_MAIN, None)
        assert (await ai.get(f"/tasks/{elsewhere}"))["project_tag"] == "Lain"


async def test_one_task_is_put_below_another_and_taken_out(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await _task(ai, _MAIN)
        await _task(ai, "Baca")
        await ai.runs("create_task", title="Tulis", parent_task_id=_MAIN)
        moved = await ai.runs("update_task", task_id="baca", parent_task_id=_MAIN)
        assert await _tree(ai) == {_MAIN: ["Baca", "Tulis"]}
        await ai.undo(moved)
        assert await _tree(ai) == {_MAIN: ["Tulis"], "Baca": []}
        # Null means that nothing was said about it.
        await ai.runs("update_task", task_id="Tulis", priority="high", parent_task_id=None)
        assert await _tree(ai) == {_MAIN: ["Tulis"], "Baca": []}
        await ai.runs("update_task", task_id="Tulis", parent_task_id="")
        assert await _tree(ai) == {_MAIN: [], "Tulis": [], "Baca": []}


async def test_steps_have_no_steps(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        main = await _task(ai, _MAIN)
        await _task(ai, "Baca", parent_task_id=main)
        await _task(ai, "Lain")
        assert "itself a step" in await ai.fails("create_task", title="X", parent_task_id="Baca")
        assert "has steps" in await ai.fails("update_task", task_id=main, parent_task_id="Lain")
        assert "of itself" in await ai.fails("update_task", task_id=main, parent_task_id=main)
        for title in ("Lain", "Baru"):
            steps = [{"task_id": main}]
            error = await ai.fails("propose_task_breakdown", project_title=title, tasks=steps)
            assert "has steps" in error


async def test_no_card_asks_about_what_is_not_there(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await _task(ai, "Baca bab satu")
        await _task(ai, "Baca bab dua")
        theirs = await _task(ai, "Rahasia", other=True)
        for ref in ("4f0c7a52-0000-4000-8000-000000000000", theirs):
            error = await ai.fails("delete_task", task_id=ref)
            assert "No task fits" in error and "Baca bab satu" in error
            assert "Rahasia" not in error
        assert "More than one task" in await ai.fails("delete_task", task_id="Baca")
        for tool, field in (
            ("delete_reminder", "reminder_id"),
            ("delete_memory", "memory_id"),
            ("delete_transaction", "transaction_id"),
        ):
            assert "has this ID" in await ai.fails(tool, **{field: "gone"})
        assert (await ai.get("/actions"))["total"] == 0
        card = await ai.asks("delete_task", task_id="baca bab satu", reason="Ganti")
        assert card.payload["task_title"] == "Baca bab satu"


async def test_a_finished_task_is_found_only_when_no_open_one_fits(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        old = await _task(ai, "Laporan", status="done")
        assert (await ai.asks("delete_task", task_id="Laporan")).payload["task_id"] == old
        new = await _task(ai, "Laporan")
        assert (await ai.asks("delete_task", task_id="Laporan")).payload["task_id"] == new


async def test_the_assistant_knows_what_became_of_its_cards(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        chat = (await ai.send("POST", "/conversations", {}))["id"]
        cards = {}
        for title in ("Satu", "Dua", "Tiga"):
            task = await _task(ai, title)
            result = await dispatch_tool_call(
                ai.db,
                ai.user_id,
                conversation_id=chat,
                tool_name="delete_task",
                arguments={"task_id": task},
            )
            assert result.proposal is not None
            cards[title] = result.proposal
        await ai.approve(cards["Satu"])
        await ai.send("POST", f"/actions/{cards['Dua'].id}/reject", {})
        ai.db.expire_all()
        messages = await build_chat_messages(ai.db, ai.user_id, chat, user_message="atur sekarang")
        assert messages[0]["content"].endswith(
            "- delete_task: Satu (done)\n"
            "- delete_task: Dua (refused by the user)\n"
            "- delete_task: Tiga (waits for the user to approve its card)"
        )
        other = (await ai.send("POST", "/conversations", {}))["id"]
        messages = await build_chat_messages(ai.db, ai.user_id, other, user_message="halo")
        assert "delete_task: Satu" not in messages[0]["content"]
        stored = await ai.db.scalars(select(ActionProposal))
        assert len(stored.all()) == 3
        assert await ai.db.get(Conversation, chat) is not None


async def _steps(ai: Assistant, main: str) -> list[str]:
    return [step["title"] for step in (await ai.get(f"/tasks/{main}"))["subtasks"]]


async def test_steps_stand_in_the_order_that_was_asked_for(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        main = await _task(ai, _MAIN)
        for title, day in (("Dua", "2027-01-11"), ("Tiga", "2027-01-18")):
            await _task(ai, title, parent_task_id=main, due_at=f"{day}T00:00:00Z")
        await _task(ai, "Satu", parent_task_id=main, due_at="2027-01-04T00:00:00Z")
        # Without an order the nearest deadline comes first.
        assert await _steps(ai, main) == ["Satu", "Dua", "Tiga"]

        async def arrange(*titles: str) -> Any:
            steps = [{"task_id": title} for title in titles]
            card = await ai.asks("propose_task_breakdown", project_title=_MAIN, tasks=steps)
            return await ai.approve(card)

        done = await arrange("Tiga", "Satu", "Dua")
        assert await _steps(ai, main) == ["Tiga", "Satu", "Dua"]
        await ai.undo(done)
        assert await _steps(ai, main) == ["Satu", "Dua", "Tiga"]

        # A finished step does not have to be named and keeps its place above.
        steps = (await ai.get(f"/tasks/{main}"))["subtasks"]
        dua = next(step["id"] for step in steps if step["title"] == "Dua")
        await ai.send("PATCH", f"/tasks/{dua}", {"status": "done"})
        await arrange("Tiga", "Satu")
        assert await _steps(ai, main) == ["Dua", "Tiga", "Satu"]
        await _task(ai, "Baru", parent_task_id=main)
        assert await _steps(ai, main) == ["Dua", "Tiga", "Satu", "Baru"]


async def test_the_same_reminder_is_not_made_twice(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await ai.runs("create_reminder", title="Minum obat", in_minutes=2)
        error = await ai.fails("create_reminder", title="minum obat", in_minutes=2)
        assert "exists already" in error
        await ai.runs("create_reminder", title="Minum obat", in_minutes=60)
        await ai.runs("create_reminder", title="Minum", in_minutes=2)
        assert (await ai.get("/reminders"))["total"] == 3


async def test_steps_with_shortened_names_are_not_made_again(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        main = await _task(ai, _MAIN)
        steps = [
            "Persiapan: Baca Paper, Repo & Pedoman",
            "Putuskan Konsep Versi Kerja, Unduh Data & Draf Bab I",
            "Loader Data, Penyamaan Format & Draf Bab II",
        ]
        for day, title in enumerate(steps, start=4):
            due = f"2027-01-0{day}T00:00:00Z"
            await _task(ai, title, parent_task_id=main, due_at=due)

        short = ["Persiapan Baca", "Konsep & Draf Bab I", "Loader Data & Draf Bab II"]
        call = {
            "project_title": _MAIN,
            "tasks": [{"title": title, "due_at": None} for title in short],
        }
        assert "in this order" in await ai.fails("propose_task_breakdown", **call)
        call["tasks"] = [{"title": title} for title in (*reversed(short), "Sidang")]
        await ai.approve(await ai.asks("propose_task_breakdown", **call))
        assert await _steps(ai, main) == [*reversed(steps), "Sidang"]
        # A new deadline is a change.
        moved = [{"task_id": "Sidang", "due_at": "2027-02-01T00:00:00Z"}]
        await ai.asks("propose_task_breakdown", project_title=_MAIN, tasks=moved)


async def test_leaving_steps_out_does_not_pass_for_deleting_them(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        main = await _task(ai, _MAIN)
        ids = [await _task(ai, title, parent_task_id=main) for title in ("Satu", "Dua", "Tiga")]
        for kept in (["Tiga"], ["Tiga", "Satu"]):
            call = {"project_title": _MAIN, "tasks": [{"title": title} for title in kept]}
            error = await ai.fails("propose_task_breakdown", **call)
            assert "deletes nothing" in error and "delete_task" in error
            assert ids[1] in error and ids[2] not in error
        assert await _steps(ai, main) == ["Satu", "Dua", "Tiga"]


async def _titles(ai: Assistant) -> list[str]:
    return sorted(item["title"] for item in (await ai.get("/tasks"))["items"])


async def test_deleting_a_task_with_steps_asks_what_becomes_of_them(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        main = await _task(ai, _MAIN)
        for title in ("Satu", "Dua"):
            await _task(ai, title, parent_task_id=main)
        await _task(ai, "Lain")
        everything = await _titles(ai)
        error = await ai.fails("delete_task", task_id=_MAIN)
        assert "has 2 steps" in error and "with_steps" in error

        card = await ai.asks("delete_task", task_id=_MAIN, with_steps=True)
        assert (card.payload["with_steps"], card.payload["step_count"]) == (True, 2)
        done = await ai.approve(card)
        assert await _titles(ai) == ["Lain"]
        await ai.undo(done)
        assert await _titles(ai) == everything
        assert sorted(await _steps(ai, main)) == ["Dua", "Satu"]

        done = await ai.approve(await ai.asks("delete_task", task_id=_MAIN, with_steps=False))
        assert await _titles(ai) == ["Dua", "Lain", "Satu"]
        await ai.undo(done)
        assert sorted(await _steps(ai, main)) == ["Dua", "Satu"]

        # A task without steps needs no answer.
        assert "with_steps" not in (await ai.asks("delete_task", task_id="Lain")).payload


async def test_the_api_deletes_steps_only_when_told_to(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        for query, left in (("", ["Langkah"]), ("?with_steps=true", ["Langkah"])):
            main = await _task(ai, _MAIN)
            step = await _task(ai, "Langkah" if not query else "Ikut", parent_task_id=main)
            reminder = await ai.send(
                "POST",
                "/reminders",
                {"title": "Ingat", "remind_at": "2099-01-01T00:00:00Z", "task_id": step},
            )
            await ai.send("DELETE", f"/tasks/{main}{query}")
            assert await _titles(ai) == left
            kept = (await ai.get(f"/reminders/{reminder['id']}"))["task_id"]
            assert kept == (None if query else step)
