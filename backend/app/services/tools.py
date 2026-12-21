from dataclasses import dataclass
from typing import Any, Literal

from fastapi import HTTPException
from sqlalchemy.ext.asyncio import AsyncSession

from app.schemas.autonomy import ActionProposalOut
from app.services.autonomy import propose_or_execute_action
from app.services.memory import list_memories, search_memories
from app.services.reminder import list_reminders
from app.services.task import list_tasks

ASSISTANT_TOOLS: list[dict[str, Any]] = [
    {
        "name": "list_tasks",
        "description": "List the user's tasks with optional filtering.",
        "parameters": {
            "type": "object",
            "properties": {
                "status": {
                    "type": "string",
                    "enum": ["todo", "in_progress", "done", "archived"],
                    "description": "Filter by task status",
                },
                "priority": {
                    "type": "string",
                    "enum": ["low", "medium", "high", "urgent"],
                    "description": "Filter by task priority",
                },
                "project_tag": {
                    "type": "string",
                    "description": "Filter by project tag",
                },
                "overdue_only": {
                    "type": "boolean",
                    "description": "If true, only return overdue tasks",
                },
                "limit": {
                    "type": "integer",
                    "description": "Maximum number of tasks to return",
                },
            },
        },
    },
    {
        "name": "create_task",
        "description": "Create a new task for the user.",
        "parameters": {
            "type": "object",
            "properties": {
                "title": {"type": "string", "description": "Title of the task"},
                "description": {"type": "string", "description": "Detailed description"},
                "priority": {
                    "type": "string",
                    "enum": ["low", "medium", "high", "urgent"],
                    "description": "Priority level",
                },
                "due_at": {
                    "type": "string",
                    "description": (
                        "ISO 8601 timestamp with UTC offset "
                        "(e.g. 2026-12-18T09:00:00+07:00) for due date"
                    ),
                },
                "project_tag": {"type": "string", "description": "Project tag"},
            },
            "required": ["title"],
        },
    },
    {
        "name": "update_task",
        "description": "Update an existing task.",
        "parameters": {
            "type": "object",
            "properties": {
                "task_id": {"type": "string", "description": "ID of the task to update"},
                "title": {"type": "string", "description": "New title"},
                "description": {"type": "string", "description": "New description"},
                "status": {
                    "type": "string",
                    "enum": ["todo", "in_progress", "done", "archived"],
                    "description": "New status",
                },
                "priority": {
                    "type": "string",
                    "enum": ["low", "medium", "high", "urgent"],
                    "description": "New priority",
                },
                "due_at": {
                    "type": "string",
                    "description": (
                        "New due timestamp in ISO 8601 format with UTC offset "
                        "(e.g. 2026-12-18T09:00:00+07:00)"
                    ),
                },
                "project_tag": {"type": "string", "description": "New project tag"},
            },
            "required": ["task_id"],
        },
    },
    {
        "name": "delete_task",
        "description": "Delete or archive a task.",
        "parameters": {
            "type": "object",
            "properties": {
                "task_id": {"type": "string", "description": "ID of the task to delete"},
                "reason": {"type": "string", "description": "Reason for deletion"},
            },
            "required": ["task_id"],
        },
    },
    {
        "name": "propose_task_breakdown",
        "description": "Propose multiple subtasks for a project or objective.",
        "parameters": {
            "type": "object",
            "properties": {
                "project_title": {"type": "string", "description": "Title of the project"},
                "tasks": {
                    "type": "array",
                    "items": {
                        "type": "object",
                        "properties": {
                            "title": {"type": "string"},
                            "description": {"type": "string"},
                            "priority": {"type": "string"},
                            "due_at": {
                                "type": "string",
                                "description": (
                                    "Optional due date as ISO 8601 timestamp with UTC offset "
                                    "(e.g. 2026-12-18T09:00:00+07:00)"
                                ),
                            },
                        },
                        "required": ["title"],
                    },
                    "description": "List of subtasks to create",
                },
            },
            "required": ["project_title", "tasks"],
        },
    },
    {
        "name": "list_reminders",
        "description": "List scheduled reminders.",
        "parameters": {
            "type": "object",
            "properties": {
                "status": {
                    "type": "string",
                    "enum": ["scheduled", "sent", "dismissed", "completed"],
                    "description": "Filter by status",
                },
                "upcoming_hours": {
                    "type": "integer",
                    "description": "Filter reminders scheduled within the next N hours",
                },
                "limit": {
                    "type": "integer",
                    "description": "Maximum number of reminders to return",
                },
            },
        },
    },
    {
        "name": "create_reminder",
        "description": "Schedule a new reminder.",
        "parameters": {
            "type": "object",
            "properties": {
                "title": {"type": "string", "description": "Reminder text"},
                "remind_at": {
                    "type": "string",
                    "description": (
                        "Future ISO 8601 timestamp with UTC offset "
                        "(e.g. 2026-12-18T09:00:00+07:00) when reminder should fire"
                    ),
                },
                "task_id": {"type": "string", "description": "Optional associated task ID"},
            },
            "required": ["title", "remind_at"],
        },
    },
    {
        "name": "delete_reminder",
        "description": "Delete a scheduled reminder.",
        "parameters": {
            "type": "object",
            "properties": {
                "reminder_id": {"type": "string", "description": "ID of the reminder to delete"},
                "reason": {"type": "string", "description": "Reason for deletion"},
            },
            "required": ["reminder_id"],
        },
    },
    {
        "name": "search_memories",
        "description": "Search active memories by keyword and/or category.",
        "parameters": {
            "type": "object",
            "properties": {
                "query": {"type": "string", "description": "Search query keyword"},
                "category": {
                    "type": "string",
                    "enum": ["profile", "persistent", "contextual"],
                    "description": "Category filter",
                },
                "limit": {"type": "integer", "description": "Maximum results"},
            },
            "required": ["query"],
        },
    },
    {
        "name": "save_memory",
        "description": "Save a new user memory, fact, or preference.",
        "parameters": {
            "type": "object",
            "properties": {
                "category": {
                    "type": "string",
                    "enum": ["profile", "persistent", "contextual"],
                    "description": "Memory category",
                },
                "content": {"type": "string", "description": "Fact or preference to remember"},
                "tags": {
                    "type": "array",
                    "items": {"type": "string"},
                    "description": "Optional categorization tags",
                },
                "explicit": {
                    "type": "boolean",
                    "description": (
                        "Set to true only when the user explicitly asks to remember or save "
                        "this fact; omit or set to false when inferred implicitly."
                    ),
                },
            },
            "required": ["category", "content"],
        },
    },
    {
        "name": "delete_memory",
        "description": "Delete a memory entry.",
        "parameters": {
            "type": "object",
            "properties": {
                "memory_id": {"type": "string", "description": "ID of the memory to delete"},
                "reason": {"type": "string", "description": "Reason for deletion"},
            },
            "required": ["memory_id"],
        },
    },
]


WRITE_TOOLS: frozenset[str] = frozenset(
    {
        "create_task",
        "update_task",
        "delete_task",
        "propose_task_breakdown",
        "create_reminder",
        "delete_reminder",
        "save_memory",
        "delete_memory",
    }
)


@dataclass
class ToolExecutionResult:
    tool_name: str
    state: Literal["completed", "failed"]
    summary: str
    output: dict[str, Any]
    proposal: ActionProposalOut | None = None


def _parse_optional_limit(raw: Any, default: int = 100) -> int:
    if raw is None:
        return default
    return int(raw)


async def dispatch_tool_call(
    db: AsyncSession,
    user_id: str,
    *,
    conversation_id: str | None = None,
    tool_name: str,
    arguments: Any,
    require_approval: bool = False,
) -> ToolExecutionResult:
    if not isinstance(arguments, dict):
        return ToolExecutionResult(
            tool_name=tool_name,
            state="failed",
            summary="Invalid tool arguments: expected a JSON object",
            output={"error": "Tool arguments must be a JSON object"},
            proposal=None,
        )

    clean_args = {k: v for k, v in arguments.items() if k != "user_id"}

    try:
        if tool_name == "list_tasks":
            res = await list_tasks(
                db,
                user_id,
                status_filter=clean_args.get("status"),
                priority=clean_args.get("priority"),
                project_tag=clean_args.get("project_tag"),
                overdue_only=bool(clean_args.get("overdue_only", False)),
                limit=_parse_optional_limit(clean_args.get("limit"), 100),
            )
            items = [t.model_dump(mode="json") for t in res.items]
            return ToolExecutionResult(
                tool_name=tool_name,
                state="completed",
                summary=f"Found {res.total} task(s)",
                output={"tasks": items, "total": res.total},
                proposal=None,
            )

        elif tool_name == "list_reminders":
            upcoming = (
                int(clean_args["upcoming_hours"])
                if clean_args.get("upcoming_hours") is not None
                else None
            )
            res = await list_reminders(
                db,
                user_id,
                status_filter=clean_args.get("status"),
                upcoming_hours=upcoming,
                limit=_parse_optional_limit(clean_args.get("limit"), 100),
            )
            items = [r.model_dump(mode="json") for r in res.items]
            return ToolExecutionResult(
                tool_name=tool_name,
                state="completed",
                summary=f"Found {res.total} reminder(s)",
                output={"reminders": items, "total": res.total},
                proposal=None,
            )

        elif tool_name == "search_memories":
            query_str = str(clean_args.get("query") or "").strip()
            limit_val = _parse_optional_limit(clean_args.get("limit"), 100)
            if query_str:
                search_res = await search_memories(
                    db,
                    user_id,
                    query_str,
                    category=clean_args.get("category"),
                    limit=limit_val,
                )
                items = [m.model_dump(mode="json") for m in search_res.items]
            else:
                list_res = await list_memories(
                    db,
                    user_id,
                    category=clean_args.get("category"),
                    is_active=True,
                    q=None,
                    limit=limit_val,
                )
                items = [m.model_dump(mode="json") for m in list_res.items]
            return ToolExecutionResult(
                tool_name=tool_name,
                state="completed",
                summary=f"Found {len(items)} memory item(s)",
                output={"memories": items, "total": len(items)},
                proposal=None,
            )

        elif tool_name in WRITE_TOOLS:
            proposal = await propose_or_execute_action(
                db,
                user_id,
                action_type=tool_name,
                payload=clean_args,
                conversation_id=conversation_id,
                actor="assistant",
                require_approval=require_approval,
            )
            is_executed = proposal.status == "executed"
            summary = f"Executed {tool_name}" if is_executed else f"Proposed {tool_name}"
            output: dict[str, Any] = {
                "proposal_id": proposal.id,
                "status": proposal.status,
                "executed": is_executed,
                "requires_user_approval": not is_executed,
                "action_type": proposal.action_type,
                "result": proposal.result,
            }
            if not is_executed:
                output["note"] = (
                    "Action not executed yet. Awaiting explicit user approval in the "
                    "approval card. Do not claim the action is already completed."
                )
            return ToolExecutionResult(
                tool_name=tool_name,
                state="completed",
                summary=summary,
                output=output,
                proposal=proposal,
            )

        else:
            return ToolExecutionResult(
                tool_name=tool_name,
                state="failed",
                summary=f"Unknown tool: {tool_name}",
                output={"error": f"Unknown tool: {tool_name}"},
                proposal=None,
            )

    except HTTPException as exc:
        msg = (
            exc.detail.get("message", str(exc.detail))
            if isinstance(exc.detail, dict)
            else str(exc.detail)
        )
        return ToolExecutionResult(
            tool_name=tool_name,
            state="failed",
            summary=f"Tool error: {msg}",
            output={"error": msg},
            proposal=None,
        )
    except Exception as exc:
        return ToolExecutionResult(
            tool_name=tool_name,
            state="failed",
            summary=f"Unexpected error: {exc}",
            output={"error": str(exc)},
            proposal=None,
        )
