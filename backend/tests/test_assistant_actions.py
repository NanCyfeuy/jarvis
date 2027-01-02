"""What the assistant can plan, record, change and delete, and how each of it is undone."""

from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

import pytest
from sqlalchemy import select, update

from app.models.autonomy import ActionProposal
from app.models.focus import FocusSession
from app.schemas.preference import DEFAULT_AUTONOMY_RULES
from app.services.autonomy import ACTION_RISK_LEVEL, runs_without_approval
from app.services.feature_tools import DELETE_ITEM, FEATURE_ACTIONS, FEATURE_WRITE_TOOLS
from app.services.tools import ASSISTANT_TOOLS, OUTSIDE_TEXT_TOOLS, WRITE_TOOLS
from tests.assistant import Assistant, assistant
from tests.test_action_integrity import _chat


def _day(days: int = 0) -> str:
    return (datetime.now(UTC).date() + timedelta(days=days)).isoformat()


async def _exercise(ai: Assistant, name: str, *, other: bool = False, **more: Any) -> str:
    body = {"name": name, "target": {"sets": 3, "min": 8, "max": 12}, **more}
    return (await ai.send("POST", "/exercises", body, other=other))["id"]


async def _workout(ai: Assistant, name: str, *exercises: str, other: bool = False) -> str:
    body = {"name": name, "exercises": [{"exercise_id": item} for item in exercises]}
    return (await ai.send("POST", "/workouts", body, other=other))["id"]


async def _entries(ai: Assistant) -> list[list[tuple[str, int, int]]]:
    sessions = (await ai.get("/workout-sessions"))["items"]
    return [
        [(entry["name"], entry["sets"], entry["amount"]) for entry in session["entries"]]
        for session in sessions
    ]


# Workouts


async def test_exercises_are_added_to_the_training_of_the_day(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        push_up = await _exercise(ai, "Push-up")
        await _workout(ai, "Push day", push_up)

        # As planned, and then one more that the library does not have.
        await ai.runs("record_workout", workout="push day")
        assert await _entries(ai) == [[("Push-up", 3, 8)]]
        dips = {"name": "Dips", "sets": 2, "amount": 10, "note": "5 kg"}
        added = await ai.runs(
            "record_workout", workout="Push day", exercises=[dips], note="Berat hari ini"
        )
        assert added.result is not None
        assert added.result["recorded"] == [{**dips, "unit": "reps"}]
        again = await ai.runs(
            "record_workout", exercises=[{"name": "push up", "sets": 1, "amount": 20}]
        )
        # It belongs to the workout of that day that plans it.
        assert again.payload["workout_name"] == "Push day"
        assert await _entries(ai) == [[("Push-up", 3, 8), ("Dips", 2, 10), ("Push-up", 1, 20)]]
        assert "already written down" in await ai.fails("record_workout", workout="Push day")

        await ai.undo(again)
        await ai.undo(added)
        assert await _entries(ai) == [[("Push-up", 3, 8)]]
        session = (await ai.get("/workout-sessions"))["items"][0]
        assert session["note"] is None
        names = [item["name"] for item in (await ai.get("/exercises"))["items"]]
        assert names == ["Push-up"]


async def test_exercises_without_a_workout_make_a_free_training(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await ai.send("PATCH", "/preferences", {"language": "id"})
        run = {"name": "Lari", "sets": 1, "amount": 1800, "unit": "seconds", "note": "5 km"}
        first = await ai.runs("record_workout", exercises=[run], day=_day(-1))
        squat = {"name": "Squat", "sets": 3, "amount": 10}
        second = await ai.runs("record_workout", exercises=[squat], day=_day(-1))
        sessions = (await ai.get("/workout-sessions"))["items"]
        assert [(item["workout_name"], item["day"]) for item in sessions] == [
            ("Latihan bebas", _day(-1))
        ]
        assert await _entries(ai) == [[("Lari", 1, 1800), ("Squat", 3, 10)]]

        # What came later stays when the one that made the training is taken back.
        await ai.undo(first)
        assert await _entries(ai) == [[("Squat", 3, 10)]]
        await ai.undo(second)
        assert await _entries(ai) == []

        assert "not come yet" in await ai.fails(
            "record_workout", exercises=[run], day=_day(3)
        )
        assert "Name the exercises" in await ai.fails("record_workout")
        assert "counted in reps" in await _refused_unit(ai)
        assert "3600" in await ai.fails("record_workout", exercises=[{**run, "amount": 3601}])


async def _refused_unit(ai: Assistant) -> str:
    await _exercise(ai, "Squat jump")
    plank = {"name": "Squat jump", "sets": 1, "amount": 30, "unit": "seconds"}
    return await ai.fails("record_workout", exercises=[plank])


async def test_similar_exercises_and_workouts_are_a_question(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        for name in ("Incline push-up", "Diamond push-up"):
            await _exercise(ai, name)
        for name in ("Push A", "Push B"):
            await _workout(ai, name)
        push_up = {"name": "push up", "sets": 3, "amount": 12}
        doubt = await ai.fails("record_workout", exercises=[push_up])
        assert "Incline push-up" in doubt and "Diamond push-up" in doubt and "Ask" in doubt
        new = await ai.runs("record_workout", exercises=[{**push_up, "is_new": True}])
        assert new.payload["exercises"][0]["name"] == "push up"

        doubt = await ai.fails("record_workout", workout="push", exercises=[push_up])
        assert "Push A (ID " in doubt and "Push B (ID " in doubt and "Ask" in doubt
        assert "Push A" in await ai.fails("update_workout", workout="Leg day", name="X")


async def test_a_workout_is_planned_and_changed(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await _exercise(ai, "Squat")
        made = await ai.runs(
            "create_workout",
            name="Leg day",
            weekdays=[4, 1],
            remind_time="17:30",
            exercises=[
                {"name": "squat", "sets": 4, "amount": 8, "amount_max": 10},
                {"name": "Plank", "unit": "seconds"},
            ],
        )
        workout = (await ai.get("/workouts"))["items"][0]
        assert (workout["weekdays"], workout["remind_time"]) == ([1, 4], "17:30")
        targets = [item["target"] for item in workout["exercises"]]
        assert targets == [
            {"sets": 4, "min": 8, "max": 10},
            {"sets": 3, "min": 30, "max": None},
        ]
        assert "already" in await ai.fails("create_workout", name="LEG DAY")

        await ai.runs("record_workout", workout="Leg day")
        changed = await ai.runs(
            "update_workout",
            workout="leg day",
            name="Kaki",
            remind_time="",
            exercises=[{"name": "Squat", "sets": 5}, {"name": "Lunge", "amount": 12}],
            remove_exercises=["plank"],
        )
        assert changed.payload["before"] == {"name": "Leg day", "remind_time": "17:30"}
        after = (await ai.get("/workouts"))["items"][0]
        names = {item["id"]: item["name"] for item in (await ai.get("/exercises"))["items"]}
        assert (after["name"], after["remind_time"], after["weekdays"]) == ("Kaki", None, [1, 4])
        assert [
            (names[item["exercise_id"]], item["target"]["sets"], item["target"]["min"])
            for item in after["exercises"]
        ] == [("Squat", 5, 8), ("Lunge", 3, 12)]
        assert (await ai.get("/workout-sessions"))["items"][0]["workout_name"] == "Kaki"
        same = {"workout": "Kaki", "name": "Kaki", "exercises": [{"name": "Squat"}]}
        assert "Nothing would change" in await ai.fails("update_workout", **same)

        await ai.undo(changed)
        assert (await ai.get("/workouts"))["items"][0] == workout
        assert (await ai.get("/workout-sessions"))["items"][0]["workout_name"] == "Leg day"
        assert "Lunge" not in str(await ai.get("/exercises"))

        await ai.undo(made)
        assert (await ai.get("/workouts"))["items"] == []
        # The exercise was used in a training, so it stays.
        assert "Plank" in str(await ai.get("/exercises"))


async def test_a_deleted_workout_comes_back_with_its_trainings(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        workout_id = await _workout(ai, "Push day", await _exercise(ai, "Push-up"))
        await ai.runs("record_workout", workout="Push day")
        before = (await ai.get("/workouts"))["items"]
        card = await ai.asks("delete_item", kind="workout", item="push day")
        assert card.action_type == "delete_workout"
        assert card.payload == {
            "workout_id": workout_id,
            "workout_name": "Push day",
            "exercise_count": 1,
            "training_count": 1,
        }
        gone = await ai.approve(card)
        assert (await ai.get("/workouts"))["items"] == []
        await ai.undo(gone)
        assert (await ai.get("/workouts"))["items"] == before
        assert (await ai.get("/workout-sessions"))["items"][0]["workout_id"] == workout_id


async def test_the_warm_up_of_a_workout_is_set_read_and_taken_back(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        move = {"name": "Arm circles", "seconds": 30}
        stored = [{**move, "per_side": False, "note": None}]
        made = await ai.runs("create_workout", name="Push day", warm_up=[move])
        assert (await ai.get("/workouts"))["items"][0]["warm_up"] == stored
        changed = await ai.runs(
            "update_workout", workout="Push day", warm_up=[], cool_down=[move]
        )
        after = (await ai.get("/workouts"))["items"][0]
        assert (after["warm_up"], after["cool_down"]) == (None, stored)
        found = (await ai.call("list_workouts")).output["workouts"][0]
        assert found["cool_down"] == [{**move, "per_side": False}] and "warm_up" not in found
        await ai.undo(changed)
        before = (await ai.get("/workouts"))["items"][0]
        assert (before["warm_up"], before["cool_down"]) == (stored, None)
        await ai.undo(made)
        assert (await ai.get("/workouts"))["items"] == []


async def test_workouts_are_read_with_what_was_done(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await _workout(ai, "Push day", await _exercise(ai, "Push-up"))
        await ai.runs("record_workout", workout="Push day")
        found = (await ai.call("list_workouts")).output
        assert found["workouts"][0]["exercises"] == [
            {"name": "Push-up", "target": {"sets": 3, "min": 8, "max": 12}}
        ]
        assert found["exercises"][0]["last_result"]["sets"] == 3
        assert found["last_trainings"][0]["entries"][0]["name"] == "Push-up"


# Habits


async def test_habits_are_made_changed_and_deleted(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        made = await ai.runs("create_habit", name="Baca buku", remind_time="20:00")
        habit = (await ai.get("/habits"))["items"][0]
        assert (habit["weekdays"], habit["share_with_ai"]) == ([1, 2, 3, 4, 5, 6, 7], True)
        await ai.send("PUT", f"/habits/{habit['id']}/days/{_day()}")

        changed = await ai.runs("update_habit", habit="baca", weekdays=[1, 3], remind_time="")
        assert changed.payload["before"] == {
            "weekdays": [1, 2, 3, 4, 5, 6, 7],
            "remind_time": "20:00",
        }
        after = (await ai.get("/habits"))["items"][0]
        assert (after["weekdays"], after["remind_time"]) == ([1, 3], None)
        await ai.undo(changed)
        assert (await ai.get("/habits"))["items"][0]["remind_time"] == "20:00"

        card = await ai.asks("delete_item", kind="habit", item=habit["id"])
        assert (card.payload["habit_name"], card.payload["done_days"]) == ("Baca buku", 1)
        gone = await ai.approve(card)
        assert (await ai.get("/habits"))["items"] == []
        await ai.undo(gone)
        back = (await ai.get("/habits"))["items"][0]
        assert (back["id"], back["done_days"]) == (habit["id"], [_day()])
        await ai.undo(made)
        assert (await ai.get("/habits"))["items"] == []

        assert "weekdays" in await ai.fails("create_habit", name="X", weekdays=[8])


async def test_a_habit_that_is_not_shared_stays_unknown(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        habit = await ai.send("POST", "/habits", {"name": "Rahasia"})
        for ref in (habit["id"], "rahasia"):
            for error in (
                await ai.fails("update_habit", habit=ref, name="X"),
                await ai.fails("delete_item", kind="habit", item=ref),
            ):
                assert "There is: none" in error


async def test_a_habit_is_ticked_by_its_name_and_never_made_twice(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        fields = {"name": "Sholat Maghrib", "share_with_ai": True}
        habit = await ai.send("POST", "/habits", fields)
        await ai.send("POST", "/habits", {**fields, "name": "Sholat Isya"})

        marked = await ai.runs("mark_habit", habit="sholat maghrib")
        assert marked.payload["habit_name"] == "Sholat Maghrib"
        done = {item["name"]: item["done_days"] for item in (await ai.get("/habits"))["items"]}
        assert done == {"Sholat Maghrib": [_day()], "Sholat Isya": []}
        await ai.undo(marked)
        # An ID still works, and a name that fits two asks which one.
        await ai.runs("mark_habit", habit_id=habit["id"])
        assert "More than one habit" in await ai.fails("mark_habit", habit="sholat")

        assert "mark_habit" in await ai.fails("create_habit", name="sholat  maghrib")
        assert len((await ai.get("/habits"))["items"]) == 2


async def test_a_hidden_habit_is_not_made_again(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await ai.send("POST", "/habits", {"name": "Sholat Maghrib"})
        for error in (
            await ai.fails("mark_habit", habit="sholat maghrib"),
            await ai.fails("create_habit", name="Sholat Maghrib"),
        ):
            assert "Dipakai di chat" in error
        items = (await ai.get("/habits"))["items"]
        assert [(item["name"], item["done_days"]) for item in items] == [("Sholat Maghrib", [])]


# Classes


async def test_a_timetable_is_added_in_one_approval(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        for name, start, end in (("Lalu", -200, -20), ("Ini", -10, 90), ("Depan", 100, 200)):
            await ai.send(
                "POST",
                "/semesters",
                {
                    "name": name,
                    "start_day": _day(start),
                    "end_day": _day(end),
                    "remind_minutes": 15,
                },
            )
        card = await ai.asks(
            "add_classes",
            classes=[
                {
                    "course": "Basis Data",
                    "weekdays": [1, 3],
                    "start_time": "08:00",
                    "end_time": "09:40",
                    "place": "Lab 2",
                },
                {
                    "course": "Statistika",
                    "weekdays": [2],
                    "start_time": "13:00",
                    "end_time": "14:40",
                    "remind_minutes": 30,
                },
            ],
        )
        assert card.payload["semester"] == "Ini" and len(card.payload["classes"]) == 2
        assert (await ai.get("/classes"))["items"] == []
        added = await ai.approve(card)
        found = (await ai.get("/classes"))["items"]
        assert [(item["course"], item["weekday"]) for item in found] == [
            ("Basis Data", 1),
            ("Statistika", 2),
            ("Basis Data", 3),
        ]
        assert [item["remind_minutes"] for item in found] == [15, 30, 15]
        assert {item["until"] for item in found} == {_day(90)}
        await ai.undo(added)
        assert (await ai.get("/classes"))["items"] == []

        lesson = {"course": "A", "weekdays": [1], "start_time": "10:00", "end_time": "09:00"}
        assert await ai.fails("add_classes", classes=[lesson])
        assert "1 to 30" in await ai.fails("add_classes", classes=[])
        lesson["end_time"] = "11:00"
        assert "Depan" in await ai.fails("add_classes", classes=[lesson], semester="Ganjil 99")


async def test_one_class_is_changed_and_deleted(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        body = {
            "course": "Basis Data",
            "weekdays": [1, 3],
            "start_time": "08:00",
            "end_time": "09:40",
        }
        first, second = (await ai.send("POST", "/classes", body))["items"]
        doubt = await ai.fails("update_class", **{"class": "basis data"}, place="Lab")
        assert f"Basis Data on Wednesday at 08:00 (ID {second['id']})" in doubt

        changed = await ai.runs(
            "update_class", **{"class": first["id"]}, start_time="10:00", end_time="11:40"
        )
        assert changed.payload["before"] == {"start_time": "08:00", "end_time": "09:40"}
        assert await ai.fails("update_class", **{"class": first["id"]}, start_time="12:00")
        await ai.undo(changed)
        assert (await ai.get("/classes"))["items"][0] == first

        card = await ai.asks("delete_item", kind="class", item=second["id"])
        assert card.payload["class_weekday"] == 3
        gone = await ai.approve(card)
        assert (await ai.get("/classes"))["items"] == [first]
        await ai.undo(gone)
        assert (await ai.get("/classes"))["items"] == [first, second]


# Transactions


async def test_a_transaction_is_changed_with_old_and_new_on_the_card(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        for name in ("BCA", "Tunai"):
            await ai.send("POST", "/finance/wallets", {"name": name, "initial_balance": 100_000})
        await ai.runs(
            "record_transaction",
            tx_type="expense",
            amount=20_000,
            description="Makan siang",
            category="food",
            wallet="BCA",
        )
        found = (await ai.call("list_transactions")).output["items"][0]
        card = await ai.asks(
            "update_transaction", transaction_id=found["id"], amount=25_000, wallet="tunai"
        )
        assert (card.payload["amount"], card.payload["wallet_name"]) == (25_000, "Tunai")
        assert card.payload["before"]["amount"] == 20_000
        assert card.payload["before"]["wallet_name"] == "BCA"
        assert card.payload["transaction_name"] == "Makan siang"

        # The user corrects the amount on the card.
        done = await ai.approve(card, amount=26_000)
        balances = await _balances(ai)
        assert balances == {"BCA": 100_000, "Tunai": 74_000}
        await ai.undo(done)
        assert await _balances(ai) == {"BCA": 80_000, "Tunai": 100_000}

        same = {"transaction_id": found["id"], "amount": 20_000}
        assert "Nothing would change" in await ai.fails("update_transaction", **same)
        assert await ai.fails("update_transaction", **{**same, "amount": -5})


async def _balances(ai: Assistant) -> dict[str, float]:
    wallets = (await ai.get("/finance/wallets"))["items"]
    return {item["name"]: item["balance"] for item in wallets if item["name"] in ("BCA", "Tunai")}


async def test_the_transaction_of_a_debt_keeps_its_amount(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await ai.send("POST", "/finance/wallets", {"name": "BCA", "initial_balance": 100_000})
        await ai.runs(
            "create_debt", person="Dina", direction="lent", amount=50_000, wallet="BCA"
        )
        found = (await ai.call("list_transactions")).output["items"][0]
        error = await ai.fails("update_transaction", transaction_id=found["id"], amount=1)
        assert "belongs to a debt" in error


# Focus


async def test_focus_is_paused_resumed_and_stopped(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        assert "No session is running" in await ai.fails("control_focus", action="pause")
        await ai.runs("start_focus")
        await _move_start(ai, minutes=5)
        paused = await ai.runs("control_focus", action="pause")
        assert (await ai.get("/focus"))["session"]["state"] == "paused"
        assert "Nothing would change" in await ai.fails("control_focus", action="pause")
        await ai.undo(paused)
        assert (await ai.get("/focus"))["session"]["state"] == "running"

        paused = await ai.runs("control_focus", action="pause")
        await ai.runs("control_focus", action="resume")
        # The pause is over, so there is nothing to take back.
        with pytest.raises(Exception, match="moved on"):
            await ai.undo(paused)
        stopped = await ai.runs("control_focus", action="stop")
        assert stopped.result == {"action": "stop", "minutes_counted": 5}
        assert (await ai.get("/focus"))["session"]["state"] == "over"
        await ai.undo(stopped)
        assert (await ai.get("/focus"))["session"]["state"] == "running"
        assert "pause, resume or stop" in await ai.fails("control_focus", action="end")


async def _move_start(ai: Assistant, *, minutes: int) -> None:
    session = (await ai.db.scalars(select(FocusSession))).one()
    session.started_at -= timedelta(minutes=minutes)
    session.ends_at -= timedelta(minutes=minutes)
    await ai.db.commit()


async def test_a_session_that_left_nothing_comes_back(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await ai.runs("start_focus")
        before = (await ai.get("/focus"))["session"]
        stopped = await ai.runs("control_focus", action="stop")
        assert (await ai.get("/focus"))["session"] is None
        await ai.undo(stopped)
        assert (await ai.get("/focus"))["session"] == before

        stopped = await ai.runs("control_focus", action="stop")
        await ai.runs("start_focus")
        with pytest.raises(Exception, match="moved on"):
            await ai.undo(stopped)


# Reminders


def _soon(hours: int) -> str:
    moment = datetime.now(UTC).replace(microsecond=0) + timedelta(hours=hours)
    return moment.isoformat().replace("+00:00", "Z")


async def test_a_reminder_is_put_off(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        for title, hours in (("Bayar kos", 5), ("Bayar listrik", 6)):
            body = {"title": title, "remind_at": _soon(hours)}
            await ai.send("POST", "/reminders", body)
        doubt = await ai.fails("update_reminder", reminder="bayar", title="X")
        assert "Bayar kos at " in doubt and "Bayar listrik at " in doubt
        later = _soon(30)
        changed = await ai.runs(
            "update_reminder", reminder="kos", remind_at=later, recurrence_rule="FREQ=DAILY"
        )
        assert set(changed.payload["before"]) == {"remind_at", "recurrence_rule"}
        found = {item["title"]: item for item in (await ai.get("/reminders"))["items"]}
        assert found["Bayar kos"]["remind_at"] == later
        assert found["Bayar kos"]["recurrence_rule"] == "FREQ=DAILY"
        past = await ai.fails("update_reminder", reminder="kos", remind_at=_soon(-1))
        assert "in the past" in past
        await ai.undo(changed)
        found = {item["title"]: item for item in (await ai.get("/reminders"))["items"]}
        assert found["Bayar kos"]["recurrence_rule"] is None
        assert found["Bayar kos"]["remind_at"] != later


async def test_a_local_time_without_an_offset_is_understood(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await ai.send("PATCH", "/preferences", {"timezone": "Asia/Jakarta"})
        body = {"title": "Bayar kos", "remind_at": _soon(5)}
        await ai.send("POST", "/reminders", body)
        await ai.runs("update_reminder", reminder="kos", remind_at=f"{_day(3)}T09:00:00")
        found = (await ai.get("/reminders"))["items"][0]["remind_at"]
        assert found == f"{_day(3)}T02:00:00Z"


# Debts


async def test_a_debt_is_corrected(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await ai.send("POST", "/finance/wallets", {"name": "BCA", "initial_balance": 100_000})
        made = await ai.runs(
            "create_debt", person="Dina", direction="lent", amount=50_000, wallet="BCA"
        )
        assert made.result is not None
        debt_id = made.result["debt_id"]
        card = await ai.asks("update_debt", debt="dina", amount=60_000, promised_on=_day(4))
        assert card.payload["before"] == {"amount": 50_000, "promised_on": None}
        done = await ai.approve(card)
        assert (await _balances(ai))["BCA"] == 40_000

        await ai.runs("record_debt_payment", debt_id=debt_id, amount=55_000)
        with pytest.raises(Exception, match="already paid"):
            await ai.undo(done)
        assert (await ai.get("/debts"))["items"][0]["amount"] == 60_000
        assert "already paid" in await ai.fails("update_debt", debt=debt_id, amount=1)

        await ai.send("POST", "/debts", {"person": "Dina", "direction": "lent", "amount": 5})
        assert "Dina lent 5 of 5" in await ai.fails("update_debt", debt="Dina", note="x")


async def test_the_change_of_a_debt_is_undone(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        body = {"person": "Bagas", "direction": "borrowed", "amount": 9_000, "note": "Kopi"}
        await ai.send("POST", "/debts", body)
        before = (await ai.get("/debts"))["items"]
        card = await ai.asks("update_debt", debt="Bagas", person="Bagus", note="")
        done = await ai.approve(card)
        after = (await ai.get("/debts"))["items"][0]
        assert (after["person"], after["note"]) == ("Bagus", None)
        await ai.undo(done)
        assert (await ai.get("/debts"))["items"] == before


# Subscriptions


async def _subscription(ai: Assistant, *, other: bool = False) -> str:
    body = {
        "name": "Netflix",
        "amount": 65_000,
        "frequency": "monthly",
        "next_due_on": _day(10),
        "remind_days": 1,
    }
    return (await ai.send("POST", "/subscriptions", body, other=other))["id"]


async def test_a_subscription_is_changed_and_deleted(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        subscription_id = await _subscription(ai)
        before = (await ai.get("/subscriptions"))["items"][0]
        card = await ai.asks(
            "update_subscription", subscription="netflix", amount=79_000, remind_days=-1
        )
        assert card.payload["before"] == {"amount": 65_000, "remind_days": 1}
        done = await ai.approve(card)
        after = (await ai.get("/subscriptions"))["items"][0]
        assert (after["amount"], after["remind_days"]) == (79_000, None)
        assert (await ai.get("/reminders"))["items"] == []
        await ai.undo(done)
        assert (await ai.get("/subscriptions"))["items"][0] == before
        reminder = (await ai.get("/reminders"))["items"][0]
        assert "subscription" in await ai.fails(
            "update_reminder", reminder=reminder["id"], title="X"
        )

        await ai.runs("mark_subscription", subscription_id=subscription_id, action="paid")
        paid = (await ai.get("/subscriptions"))["items"][0]
        assert "delete_transactions" in await ai.fails(
            "delete_item", kind="subscription", item="Netflix"
        )
        async def money() -> list[dict[str, Any]]:
            items = (await ai.get("/finance/transactions"))["items"]
            # Putting a link back counts as a change of the row.
            return [{**item, "updated_at": None} for item in items]

        recorded = await money()
        balance = (await ai.get("/finance/wallets"))["items"][0]["balance"]
        for too in (False, True):
            card = await ai.asks(
                "delete_item", kind="subscription", item="Netflix", delete_transactions=too
            )
            assert (card.payload["payment_count"], card.payload["delete_transactions"]) == (1, too)
            gone = await ai.approve(card)
            assert (await ai.get("/subscriptions"))["items"] == []
            assert (await ai.get("/finance/transactions"))["total"] == (0 if too else 1)
            left = (await ai.get("/finance/wallets"))["items"][0]["balance"]
            assert left == balance + (65_000 if too else 0)
            await ai.undo(gone)
            assert (await ai.get("/subscriptions"))["items"] == [paid]
            assert await money() == recorded
            assert recorded[0]["recurring_id"] == subscription_id
            assert (await ai.get("/finance/wallets"))["items"][0]["balance"] == balance
            assert len((await ai.get("/reminders"))["items"]) == 1


# Flash cards


async def _deck_of(ai: Assistant, count: int = 2, *, other: bool = False) -> str:
    body = {"name": "Biologi", "course": "Biologi"}
    deck_id = (await ai.send("POST", "/cards/decks", body, other=other))["id"]
    for start in range(0, count, 50):
        items = [
            {"question": f"Q{place}", "answer": f"A{place}"}
            for place in range(start, min(count, start + 50))
        ]
        path = f"/cards/decks/{deck_id}/cards"
        await ai.send("POST", path, {"items": items}, other=other)
    return deck_id


async def test_flash_cards_are_changed_and_deleted(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        deck_id = await _deck_of(ai)
        read = (await ai.call("read_card_deck", deck_id=deck_id)).output["cards"]
        changed = await ai.runs("update_flash_cards", card_id=read[0]["id"], answer="Mitosis")
        assert changed.action_type == "update_card"
        assert changed.payload["before"] == {"answer": "A0"}
        renamed = await ai.runs("update_flash_cards", deck="biologi", name="Sel", course="")
        assert renamed.action_type == "update_card_deck"
        deck = (await ai.get("/cards/decks"))["items"][0]
        assert (deck["name"], deck["course"]) == ("Sel", None)
        await ai.undo(changed)
        await ai.undo(renamed)
        assert (await ai.call("read_card_deck", deck_id=deck_id)).output["cards"] == read

        one = await ai.approve(
            await ai.asks("delete_item", kind="flash_card", item=read[0]["id"])
        )
        assert (await ai.get("/cards/decks"))["items"][0]["cards"] == 1
        await ai.undo(one)
        card = await ai.asks("delete_item", kind="deck", item="Biologi")
        assert (card.payload["card_count"], card.payload["is_final"]) == (2, False)
        gone = await ai.approve(card)
        assert (await ai.get("/cards/decks"))["items"] == []
        await ai.undo(gone)
        assert (await ai.call("read_card_deck", deck_id=deck_id)).output["cards"] == read


async def test_a_large_deck_says_that_it_is_gone_for_good(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await _deck_of(ai, 501)
        card = await ai.asks("delete_item", kind="deck", item="Biologi")
        assert card.payload["is_final"] is True
        assert (await ai.approve(card)).can_undo is False


# Grades


async def test_a_grade_is_deleted_and_the_target_is_set(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await ai.approve(await ai.asks("set_grade", course="Fisika", letter="A", credits=3))
        before = await ai.get("/grades")
        card = await ai.asks("delete_item", kind="grade", item="fisika")
        assert (card.payload["grade_letter"], card.payload["component_count"]) == ("A", 0)
        gone = await ai.approve(card)
        assert (await ai.get("/grades"))["terms"] == []
        await ai.undo(gone)
        assert await ai.get("/grades") == before

        first = await ai.runs("set_grade_target", average=3.5)
        assert (await ai.get("/grades"))["target"]["average"] == 3.5
        second = await ai.runs("set_grade_target", average=0)
        assert second.payload["before"]["average"] == 3.5
        assert (await ai.get("/grades"))["target"] is None
        await ai.undo(second)
        assert (await ai.get("/grades"))["target"]["average"] == 3.5
        await ai.undo(first)
        assert await ai.get("/grades") == before
        assert await ai.fails("set_grade_target", average=4.5)


# Days


async def test_a_journal_entry_is_gone_for_good(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await ai.runs("write_journal", text="Rahasia besar", mood=4)
        card = await ai.asks("delete_item", kind="journal", item=_day())
        assert card.payload == {"day": _day(), "is_final": True}
        gone = await ai.approve(card)
        assert gone.can_undo is False and "Rahasia" not in str(gone)
        assert "No journal entry" in await ai.fails("delete_item", kind="journal", item=_day())


@pytest.mark.parametrize(
    ("kind", "tool", "args", "shown"),
    [
        ("sleep", "log_sleep", {"start": "23:00", "end": "06:00"}, {"end": "06:00"}),
        ("weight", "log_weight", {"kg": 64.5}, {"kg": 64.5}),
    ],
)
async def test_a_night_and_a_weight_come_back(
    tmp_path: Path, kind: str, tool: str, args: dict[str, Any], shown: dict[str, Any]
) -> None:
    async with assistant(tmp_path) as ai:
        await ai.runs(tool, **args)
        before = await ai.get("/health-log")
        card = await ai.asks("delete_item", kind=kind, item=_day())
        assert shown.items() <= card.payload.items()
        gone = await ai.approve(card)
        assert await ai.get("/health-log") != before
        assert "No recorded" in await ai.fails("delete_item", kind=kind, item=_day())
        await ai.undo(gone)
        assert await ai.get("/health-log") == before
        assert await ai.fails("delete_item", kind=kind, item="kemarin")


# All of them


async def _things_of(ai: Assistant, *, other: bool) -> dict[str, str]:
    """One of each kind."""
    exercise = await _exercise(ai, "Squat", other=other)
    habit = {"name": "Baca", "share_with_ai": True}
    lesson = {"course": "Fisika", "weekdays": [1], "start_time": "08:00", "end_time": "09:00"}
    paid = {"tx_type": "expense", "amount": 5, "category": "food", "description": "Kopi"}
    classes = await ai.send("POST", "/classes", lesson, other=other)
    ring = {"title": "Bayar kos", "remind_at": _soon(9)}
    debt = {"person": "Dina", "direction": "lent", "amount": 5}
    deck_id = await _deck_of(ai, 1, other=other)
    deck = await ai.send("GET", f"/cards/decks/{deck_id}", other=other)
    grade = {"course": "Fisika", "credits": 3, "letter": "A"}
    event = {"title": "Seminar", "day": "2099-01-05"}
    return {
        "event": (await ai.send("POST", "/events", event, other=other))["id"],
        "reminder": (await ai.send("POST", "/reminders", ring, other=other))["id"],
        "debt": (await ai.send("POST", "/debts", debt, other=other))["id"],
        "subscription": await _subscription(ai, other=other),
        "card_id": deck["items"][0]["id"],
        "deck": deck_id,
        "grade": (await ai.send("POST", "/grades", grade, other=other))["id"],
        "workout": await _workout(ai, "Kaki", exercise, other=other),
        "habit": (await ai.send("POST", "/habits", habit, other=other))["id"],
        "class": classes["items"][0]["id"],
        "transaction_id": (
            await ai.send("POST", "/finance/transactions", paid, other=other)
        )["id"],
    }


_CHANGES: list[tuple[str, str, dict[str, Any]]] = [
    ("record_workout", "workout", {}),
    ("update_workout", "workout", {"name": "Baru"}),
    ("update_habit", "habit", {"name": "Baru"}),
    ("update_class", "class", {"course": "Baru"}),
    ("update_transaction", "transaction_id", {"amount": 7}),
    ("update_event", "event", {"title": "Baru"}),
    ("delete_event", "event", {}),
    ("delete_workout", "workout", {}),
    ("delete_habit", "habit", {}),
    ("delete_class", "class", {}),
    ("update_reminder", "reminder", {"title": "Baru"}),
    ("update_debt", "debt", {"note": "Baru"}),
    ("update_subscription", "subscription", {"name": "Baru"}),
    ("delete_subscription", "subscription", {}),
    ("update_card", "card_id", {"answer": "Baru"}),
    ("delete_card", "card_id", {}),
    ("update_card_deck", "deck", {"name": "Baru"}),
    ("delete_card_deck", "deck", {}),
    ("delete_grade", "grade", {}),
]


def _as_tool(action: str, key: str, ref: str, change: dict[str, Any]) -> dict[str, Any]:
    if action.startswith("delete_"):
        kind = "flash_card" if key == "card_id" else key
        return {"tool": DELETE_ITEM, "kind": kind, "item": ref}
    if action.startswith("update_card"):
        return {"tool": "update_flash_cards", key: ref, **change}
    return {"tool": action, key: ref, **change}


async def test_nobody_reaches_what_belongs_to_another_user(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        theirs = await _things_of(ai, other=True)
        for action, key, change in _CHANGES:
            for ref in (theirs[key], "no-such-id"):
                error = await ai.fails(**_as_tool(action, key, ref, change))
                assert "No " in error or "not found" in error, (action, error)
        # Nor with a card whose payload was tampered with.
        mine = await _things_of(ai, other=False)
        ids = {key: f"{key}_id" for key in mine if not key.endswith("_id")}
        for action, key, change in _CHANGES:
            card = await ai.asks(
                **_as_tool(action, key, mine[key], change), require_approval=True
            )
            with pytest.raises(Exception, match="(?i)no.*fits|not found"):
                await ai.approve(card, **{ids.get(key, key): theirs[key]})
        squat = {"name": "Squat", "sets": 1, "amount": 1}
        card = await ai.asks("record_workout", exercises=[squat], require_approval=True)
        theirs_only = {**card.payload["exercises"][0], "exercise_id": theirs["workout"]}
        # An exercise that is not there is found by its name in the own library.
        done = await ai.approve(card, exercises=[theirs_only])
        assert done.result is not None and done.result["recorded"][0]["name"] == "Squat"


async def test_deleting_asks_at_every_level(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        deletes = [action for action in ACTION_RISK_LEVEL if action.startswith("delete_")]
        # The preferences refuse a higher level for the calendar.
        rules = {action: 4 for action in deletes if action != "delete_calendar_event"}
        await ai.send("PATCH", "/preferences", {"autonomy_rules": rules})
        assert not any(runs_without_approval(rules, action, {}) for action in deletes)
        assert not runs_without_approval({DELETE_ITEM: 4}, DELETE_ITEM, {})
        mine = await _things_of(ai, other=False)
        for action, key, change in _CHANGES:
            if action in rules:
                await ai.asks(**_as_tool(action, key, mine[key], change))
        task = await ai.send("POST", "/tasks", {"title": "Laporan"})
        await ai.asks("delete_task", task_id=task["id"])


async def test_what_was_stored_can_be_forbidden(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        rules = {"create_habit": 0, "delete_habit": 1}
        await ai.send("PATCH", "/preferences", {"autonomy_rules": rules})
        assert "does not permit" in await ai.fails("create_habit", name="Baca")
        habit = {"name": "Baca", "share_with_ai": True}
        await ai.send("POST", "/habits", habit)
        assert "does not permit" in await ai.fails("delete_item", kind="habit", item="Baca")
        assert "kind must be one of" in await ai.fails("delete_item", kind="wallet", item="BCA")


def test_every_action_has_a_level_and_a_risk() -> None:
    assert FEATURE_WRITE_TOOLS <= WRITE_TOOLS
    assert FEATURE_ACTIONS.keys() <= ACTION_RISK_LEVEL.keys()
    assert FEATURE_ACTIONS.keys() <= DEFAULT_AUTONOMY_RULES.keys()
    names = {tool["name"] for tool in ASSISTANT_TOOLS}
    assert OUTSIDE_TEXT_TOOLS <= names - WRITE_TOOLS


@pytest.mark.parametrize("tool", sorted(FEATURE_WRITE_TOOLS))
async def test_outside_text_never_changes_anything_by_itself(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, tool: str
) -> None:
    async with assistant(tmp_path) as ai:
        # The user lets everything run at once.
        rules = {action: 4 for action in FEATURE_ACTIONS}
        await ai.send("PATCH", "/preferences", {"autonomy_rules": rules})
        await _things_of(ai, other=False)
        await ai.send("POST", "/focus/start", {"kind": "focus"})
        args = await _example(ai, tool)
        events = await _chat(
            ai.client,
            ai.headers,
            monkeypatch,
            [[("read_email", {"message_id": "m1"})], [(tool, args)]],
        )
        assert [name for name, _ in events] == ["action_proposal"], tool
        await ai.db.execute(update(ActionProposal).values(status="rejected"))
        await ai.db.commit()
        events = await _chat(ai.client, ai.headers, monkeypatch, [[(tool, args)]])
        is_delete = tool == DELETE_ITEM
        expected = "action_proposal" if is_delete else "action_executed"
        assert [name for name, _ in events] == [expected]
        # The card needs it, also for what was done at once.
        assert events[0][1]["payload"]


async def test_two_changes_at_once_wait_for_approval(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async with assistant(tmp_path) as ai:
        await _deck_of(ai)
        calls = [("update_flash_cards", {"deck": "Biologi", "name": f"N{i}"}) for i in range(2)]
        events = await _chat(ai.client, ai.headers, monkeypatch, [calls])
        assert [name for name, _ in events] == ["action_proposal"] * 2


async def _example(ai: Assistant, tool: str) -> dict[str, Any]:
    if tool == "update_transaction":
        found = (await ai.call("list_transactions")).output["items"][0]
        return {"transaction_id": found["id"], "amount": 9}
    if tool == "update_own_goal":
        goal = {"name": "Buku", "kind": "journal_days", "target": 3}
        await ai.send("POST", "/achievements/goals", goal)
        return {"goal": "Buku", "target": 5}
    lesson = {"course": "Kimia", "weekdays": [1], "start_time": "08:00", "end_time": "09:00"}
    return {
        "record_workout": {"workout": "Kaki"},
        "set_exercise_load": {"exercise": "Squat", "load": "weight"},
        "create_workout": {"name": "Dada"},
        "update_workout": {"workout": "Kaki", "weekdays": [2]},
        "create_habit": {"name": "Tidur awal"},
        "create_own_goal": {"name": "Gym", "kind": "workouts", "target": 25},
        "update_habit": {"habit": "Baca", "weekdays": [2]},
        "add_events": {"events": [{"title": "Rapat", "day": "2099-01-05"}]},
        "update_event": {"event": "Seminar", "place": "Aula"},
        "add_classes": {"classes": [lesson]},
        "update_class": {"class": "Fisika", "place": "Lab"},
        "control_focus": {"action": "pause"},
        "delete_item": {"kind": "habit", "item": "Baca"},
        "update_reminder": {"reminder": "Bayar kos", "title": "Kos"},
        "update_debt": {"debt": "Dina", "amount": 6},
        "update_subscription": {"subscription": "Netflix", "amount": 6},
        "update_flash_cards": {"deck": "Biologi", "name": "Sel"},
        "set_grade_target": {"average": 3.5},
    }[tool]


async def test_minutes_from_now_are_counted_by_the_server(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        for tool, args, minutes in (
            ("create_reminder", {"title": "Teh", "remind_at": _soon(6)}, 3),
            ("create_reminder", {"title": "Kopi"}, "120"),
            ("update_reminder", {"reminder": "Teh"}, 0.5),
        ):
            start = datetime.now(UTC)
            done = await ai.runs(tool, **args, in_minutes=minutes)
            waits = datetime.fromisoformat(done.payload["remind_at"]) - start
            assert abs(waits - timedelta(minutes=float(minutes))) < timedelta(seconds=10)
            assert "in_minutes" not in done.payload
        for wrong in (0, -3, "soon", True, 10**9):
            assert "in_minutes" in await ai.fails("create_reminder", title="X", in_minutes=wrong)
