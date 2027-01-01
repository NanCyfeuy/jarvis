"""Makes, changes and deletes the goals of the user. Reading them is in achievement.py."""

from datetime import date
from typing import Any

from fastapi import HTTPException, status
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.achievement import OwnGoal
from app.models.base import utcnow
from app.models.habit import Habit
from app.schemas.achievement import OwnGoalCreate, OwnGoalOut, OwnGoalUpdate
from app.services.achievement import is_habit_kind, read_goals
from app.services.audit import record_audit_log
from app.services.common import store
from app.services.reminder import get_user_zone

MAX_GOALS = 30
# A change of one of these counts anew.
COUNTED = ("kind", "target", "category", "habit_id", "start_date", "deadline")


def _error(code: str, message: str, status_code: int = 400) -> HTTPException:
    return HTTPException(
        status_code=status_code, detail={"code": code, "message": message, "details": {}}
    )


async def find_goal(db: AsyncSession, user_id: str, goal_id: str) -> OwnGoal:
    query = select(OwnGoal).where(OwnGoal.id == goal_id, OwnGoal.user_id == user_id)
    goal = (await db.execute(query)).scalar_one_or_none()
    if goal is None:
        raise _error("OWN_GOAL_NOT_FOUND", "Goal not found", status.HTTP_404_NOT_FOUND)
    return goal


async def settle(db: AsyncSession, user_id: str, values: dict[str, Any]) -> dict[str, Any]:
    """The values of a whole goal, checked together. What its kind does not use is left empty."""
    settled = dict(values)
    if settled["kind"] not in ("tasks", "focus_hours"):
        settled["category"] = None
    if not is_habit_kind(settled["kind"]):
        settled["habit_id"] = settled["habit_name"] = None
    else:
        if not settled.get("habit_id"):
            raise _error("OWN_GOAL_HABIT_NEEDED", "Choose the habit that is counted")
        query = select(Habit.name).where(
            Habit.id == settled["habit_id"], Habit.user_id == user_id
        )
        name = await db.scalar(query)
        if name is not None:
            settled["habit_name"] = name
        elif settled.get("habit_name") is None:
            # A goal whose habit was deleted can still be changed.
            raise _error("HABIT_NOT_FOUND", "Habit not found", status.HTTP_404_NOT_FOUND)
    start: date | None = settled["start_date"]
    if start and settled["deadline"] and settled["deadline"] < start:
        raise _error("OWN_GOAL_DEADLINE_BEFORE_START", "The deadline is before the start date")
    return settled


async def check_room(db: AsyncSession, user_id: str) -> None:
    count = await db.scalar(select(func.count()).where(OwnGoal.user_id == user_id))
    if (count or 0) >= MAX_GOALS:
        raise _error(
            "OWN_GOAL_LIMIT", f"There are {MAX_GOALS} goals already", status.HTTP_409_CONFLICT
        )


async def new_values(db: AsyncSession, user_id: str, req: OwnGoalCreate) -> dict[str, Any]:
    values = req.model_dump(exclude={"from_beginning"})
    if req.from_beginning:
        values["start_date"] = None
    elif req.start_date is None:
        values["start_date"] = utcnow().astimezone(await get_user_zone(db, user_id)).date()
    return await settle(db, user_id, {**values, "habit_name": None})


def changes_of(req: OwnGoalUpdate) -> dict[str, Any]:
    """The fields that a change names, as the goal stores them."""
    given = req.model_dump(exclude_unset=True)
    from_beginning = given.pop("from_beginning", None)
    for field in ("name", "kind", "target", "habit_id", "start_date"):
        if given.get(field) is None:
            given.pop(field, None)
    if from_beginning:
        given["start_date"] = None
    return given


async def _out(db: AsyncSession, user_id: str, goal_id: str) -> OwnGoalOut:
    zone = await get_user_zone(db, user_id)
    goals = await read_goals(db, user_id, zone, utcnow())
    return next(goal for goal in goals if goal.id == goal_id)


async def _audit(db: AsyncSession, user_id: str, action_type: str, goal: OwnGoal) -> None:
    await record_audit_log(
        db,
        user_id,
        actor="user",
        action_type=action_type,
        target_type="own_goal",
        target_id=goal.id,
        status="success",
        details={"name": goal.name},
        commit=False,
    )


async def create_goal(
    db: AsyncSession, user_id: str, req: OwnGoalCreate, *, is_tool: bool = False
) -> OwnGoalOut:
    await check_room(db, user_id)
    goal = OwnGoal(user_id=user_id, **await new_values(db, user_id, req))
    db.add(goal)
    await db.flush()
    if not is_tool:
        await _audit(db, user_id, "create_own_goal", goal)
    await store(db, is_tool=is_tool)
    return await _out(db, user_id, goal.id) if not is_tool else _plain(goal)


def _plain(goal: OwnGoal) -> OwnGoalOut:
    """Without counting, which commits: a tool is committed with its proposal."""
    return OwnGoalOut.model_validate(
        {
            **{column.key: getattr(goal, column.key) for column in OwnGoal.__table__.columns},
            "habit_deleted": False,
            "progress": 0,
        }
    )


async def update_goal(
    db: AsyncSession, user_id: str, goal_id: str, req: OwnGoalUpdate, *, is_tool: bool = False
) -> OwnGoalOut:
    goal = await find_goal(db, user_id, goal_id)
    current = {name: getattr(goal, name) for name in (*COUNTED, "name", "habit_name")}
    wanted = {**current, **changes_of(req)}
    if wanted["habit_id"] != current["habit_id"]:
        wanted["habit_name"] = None
    wanted = await settle(db, user_id, wanted)
    if any(wanted[name] != current[name] for name in COUNTED):
        goal.reached_on = None
    for name, value in wanted.items():
        setattr(goal, name, value)
    if not is_tool:
        await _audit(db, user_id, "update_own_goal", goal)
    await store(db, is_tool=is_tool)
    return await _out(db, user_id, goal.id) if not is_tool else _plain(goal)


async def delete_goal(
    db: AsyncSession, user_id: str, goal_id: str, *, is_tool: bool = False
) -> None:
    goal = await find_goal(db, user_id, goal_id)
    if not is_tool:
        await _audit(db, user_id, "delete_own_goal", goal)
    await db.delete(goal)
    await store(db, is_tool=is_tool)
