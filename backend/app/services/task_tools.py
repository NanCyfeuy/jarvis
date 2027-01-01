"""How the assistant finds tasks and arranges them as steps of a main task."""

from typing import Any

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.productivity import Task
from app.schemas.task import TaskCreate, TaskOut, TaskUpdate
from app.services.task import create_task, update_task
from app.services.text_search import split_words
from app.services.tool_targets import fits_name, pick, same_name, tool_error

TASK_ACTIONS = frozenset({"create_task", "update_task", "delete_task", "propose_task_breakdown"})

type _Result = tuple[dict[str, Any], dict[str, Any] | None, str, str | None]

# What belongs to the main task of a breakdown, when it has to be made.
_MAIN_FIELDS = ("description", "priority", "due_at", "project_tag")


def _is_open(task: Task) -> bool:
    return task.status not in ("done", "archived")


async def _tasks(db: AsyncSession, user_id: str) -> list[Task]:
    rows = await db.scalars(
        select(Task)
        .where(Task.user_id == user_id)
        .order_by(Task.due_at.is_(None), Task.due_at, Task.created_at, Task.id)
    )
    return list(rows)


def _find(ref: Any, tasks: list[Task]) -> Task:
    """The task that an ID or a title means; a finished one only when no open one fits."""
    wanted = str(ref or "").strip()
    still_open = [task for task in tasks if _is_open(task)]
    has_open = any(fits_name(wanted, task.title) for task in still_open)
    is_id = any(task.id == wanted for task in tasks)
    is_other = not is_id and not has_open and any(fits_name(wanted, t.title) for t in tasks)
    rows = tasks if is_id or is_other else still_open
    return pick(wanted, rows, "task", name_of=lambda task: task.title)


def _check_step(main: Task, step: Task | None, tasks: list[Task]) -> None:
    """The app shows steps below a main task, and no steps of steps."""
    if main.parent_task_id is not None:
        raise tool_error(
            "INVALID_PARENT_TASK", f"'{main.title}' is itself a step, so it cannot have steps"
        )
    if step is None:
        return
    if step.id == main.id:
        raise tool_error("INVALID_PARENT_TASK", "A task cannot be a step of itself")
    if any(task.parent_task_id == step.id for task in tasks):
        raise tool_error(
            "INVALID_PARENT_TASK", f"'{step.title}' has steps itself, so it cannot be a step"
        )


def _step_that_exists(
    title: str, project_title: str, main: Task | None, tasks: list[Task]
) -> Task | None:
    """The open task that a step with this title would only repeat."""
    for task in tasks:
        if not _is_open(task) or not same_name(task.title, title):
            continue
        if main is not None and (task.id == main.id or task.parent_task_id == main.id):
            return None if task.id == main.id else task
        if task.parent_task_id is None and same_name(task.project_tag or "", project_title):
            return task
    # The model likes to shorten the names of steps that it arranges once more.
    if main is not None and len(split_words(title)) > 1:
        close = [
            task
            for task in tasks
            if _is_open(task) and task.parent_task_id == main.id and fits_name(title, task.title)
        ]
        return close[0] if len(close) == 1 else None
    return None


def _step_key(step: Task) -> tuple[bool, int, bool, float, float]:
    return (
        step.step_order is None,
        step.step_order or 0,
        step.due_at is None,
        step.due_at.timestamp() if step.due_at else 0.0,
        step.created_at.timestamp(),
    )


def _refuse_no_change(plan: dict[str, Any], tasks: list[Task]) -> None:
    """A card that changes nothing only confuses."""
    main_id = plan.get("parent_task_id")
    if main_id is None:
        return
    items = [item for item in plan["tasks"] if isinstance(item, dict)]
    by_id = {task.id: task for task in tasks}
    for item in items:
        step = by_id.get(str(item.get("task_id")))
        if step is None or step.parent_task_id != main_id:
            return
        given = {
            key: value
            for key, value in item.items()
            if key in TaskUpdate.model_fields and key != "parent_task_id" and value is not None
        }
        now = TaskOut.model_validate(step)
        wanted = TaskUpdate.model_validate(given)
        if any(getattr(now, key) != getattr(wanted, key) for key in given):
            return
    steps = sorted((task for task in tasks if task.parent_task_id == main_id), key=_step_key)
    placed = [item["task_id"] for item in items]
    left_out = [step for step in steps if step.id not in placed and _is_open(step)]
    if left_out:
        # The model likes to leave out what the user wants to have deleted.
        names = "; ".join(f"{step.title} (task_id {step.id})" for step in left_out)
        raise tool_error(
            "STEPS_LEFT_OUT",
            f"This tool deletes nothing. Left out: {names}. If the user wants these deleted, call "
            "delete_task now, once for each. If the user wants another order, give all steps",
        )
    after = [step.id for step in steps if step.id not in placed] + placed
    if after == [step.id for step in steps]:
        raise tool_error(
            "NOTHING_TO_CHANGE",
            "These steps exist already, in this order. Nothing was changed; tell the user so",
        )


def _main_of(payload: dict[str, Any], tasks: list[Task]) -> Task | None:
    if payload.get("parent_task_id"):
        return _find(payload["parent_task_id"], tasks)
    title = str(payload.get("project_title") or "").strip()
    named = [
        task
        for task in tasks
        if _is_open(task) and task.parent_task_id is None and same_name(task.title, title)
    ]
    return pick(title, named, "task", name_of=lambda task: task.title) if named else None


def _describe_breakdown(payload: dict[str, Any], tasks: list[Task]) -> dict[str, Any]:
    title = str(payload.get("project_title") or "").strip()
    items = payload.get("tasks")
    if not isinstance(items, list) or not items:
        raise tool_error("INVALID_PAYLOAD", "tasks list is required")
    main = _main_of(payload, tasks)
    if main is None and not title:
        raise tool_error("INVALID_PAYLOAD", "project_title is required")
    described = dict(payload)
    if main is not None:
        _check_step(main, None, tasks)
        described.update(parent_task_id=main.id, project_title=main.title)
    steps: list[Any] = []
    moved: set[str] = set()
    for item in items:
        if not isinstance(item, dict):
            steps.append(item)
            continue
        step = (
            _find(item["task_id"], tasks)
            if item.get("task_id")
            else _step_that_exists(str(item.get("title") or ""), title, main, tasks)
        )
        if step is None:
            steps.append({key: value for key, value in item.items() if key != "task_id"})
            continue
        if step.id in moved:
            continue
        moved.add(step.id)
        if main is not None:
            _check_step(main, step, tasks)
        elif any(task.parent_task_id == step.id for task in tasks):
            raise tool_error(
                "INVALID_PARENT_TASK", f"'{step.title}' has steps itself, so it cannot be a step"
            )
        changes = dict(item)
        if not item.get("task_id"):
            # Found by its name, which the model may have shortened.
            changes.pop("title", None)
        steps.append({"title": step.title, **changes, "task_id": step.id})
    described["tasks"] = steps
    return described


async def describe_task(
    db: AsyncSession, user_id: str, action_type: str, payload: dict[str, Any]
) -> dict[str, Any]:
    """The payload with the tasks it means, after a check that they exist."""
    parent = payload.get("parent_task_id")
    if action_type == "create_task" and not parent:
        return {key: value for key, value in payload.items() if key != "parent_task_id"}
    tasks = await _tasks(db, user_id)
    if action_type == "propose_task_breakdown":
        plan = _describe_breakdown(payload, tasks)
        _refuse_no_change(plan, tasks)
        return plan

    described = dict(payload)
    task = None
    if action_type != "create_task":
        task = _find(payload.get("task_id"), tasks)
        described.update(task_id=task.id, task_title=task.title)
    if action_type == "delete_task" and task is not None:
        with_steps = described.pop("with_steps", None)
        count = sum(step.parent_task_id == task.id for step in tasks)
        if count:
            if not isinstance(with_steps, bool):
                raise tool_error(
                    "STEPS_UNDECIDED",
                    f"'{task.title}' has {count} steps. Ask the user whether to delete them too "
                    "or to keep them as tasks, then call this again with with_steps",
                )
            described.update(with_steps=with_steps, step_count=count)
    if action_type == "delete_task" or parent is None:
        # Null means that nothing was said about it.
        described.pop("parent_task_id", None)
    elif parent:
        main = _find(parent, tasks)
        _check_step(main, task, tasks)
        described.update(parent_task_id=main.id, parent_title=main.title)
    return described


async def _put_in_order(
    db: AsyncSession, user_id: str, main_id: str, placed: list[str]
) -> None:
    """Numbers the steps: those in `placed` as they stand there, below the others."""
    rows = await db.scalars(
        select(Task)
        .where(Task.user_id == user_id, Task.parent_task_id == main_id)
        .order_by(
            Task.step_order.is_(None),
            Task.step_order,
            Task.due_at.is_(None),
            Task.due_at,
            Task.created_at,
        )
    )
    steps = list(rows)
    by_id = {step.id: step for step in steps}
    in_order = [step for step in steps if step.id not in placed]
    in_order += [by_id[step_id] for step_id in placed if step_id in by_id]
    for index, step in enumerate(in_order):
        step.step_order = index
    await db.flush()


async def run_breakdown(db: AsyncSession, user_id: str, payload: dict[str, Any]) -> _Result:
    """Makes the steps, and the main task above them when there is none yet."""
    tasks = await _tasks(db, user_id)
    # Again, as the tasks may be others than when the card was made, or its steps were edited.
    plan = _describe_breakdown(payload, tasks)
    by_id = {task.id: task for task in tasks}
    main_id = plan.get("parent_task_id")
    created: list[str] = []
    before: list[dict[str, Any]] = []
    renamed = str(payload.get("project_title") or "").strip()
    if main_id and payload.get("rename_main") and renamed:
        before.append(TaskOut.model_validate(by_id[main_id]).model_dump(mode="json"))
        change = TaskUpdate(title=renamed)
        await update_task(db, user_id, main_id, change, record_audit=False, commit=False)
        plan["project_title"] = renamed
    moved: list[str] = []
    if main_id:
        tag = by_id[main_id].project_tag
    else:
        fields = {key: plan[key] for key in _MAIN_FIELDS if plan.get(key)}
        request = TaskCreate.model_validate({"title": plan["project_title"], **fields})
        main = await create_task(db, user_id, request, record_audit=False, commit=False)
        main_id, tag = main.id, main.project_tag
        created.append(main_id)

    steps: list[str] = []
    placed: list[str] = []
    for item in plan["tasks"]:
        if not isinstance(item, dict):
            continue
        given = {key: value for key, value in item.items() if value is not None}
        step_id = given.pop("task_id", None)
        given["parent_task_id"] = main_id
        if step_id is None:
            given.setdefault("project_tag", tag)
            request = TaskCreate.model_validate(given)
            step = await create_task(db, user_id, request, record_audit=False, commit=False)
            steps.append(step.id)
            placed.append(step.id)
            continue
        placed.append(step_id)
        before.append(TaskOut.model_validate(by_id[step_id]).model_dump(mode="json"))
        moved.append(step_id)
        if same_name(by_id[step_id].project_tag or "", plan["project_title"]):
            # The name of the main task says it now.
            given.setdefault("project_tag", tag)
        change = TaskUpdate.model_validate(given)
        await update_task(db, user_id, step_id, change, record_audit=False, commit=False)
    await _put_in_order(db, user_id, main_id, placed)
    result = {
        "main_task_id": main_id,
        "created_task_ids": steps,
        "moved_task_ids": moved,
    }
    undo = {"undo_action": "undo_breakdown", "task_ids": [*steps, *created], "before": before}
    return result, undo, "task", main_id
