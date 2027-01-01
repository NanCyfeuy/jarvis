from datetime import date, datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

from app.schemas.reminder import ReminderOut

TaskStatus = Literal["todo", "in_progress", "done", "archived"]
TaskPriority = Literal["low", "medium", "high", "urgent"]
TaskKind = Literal["task", "todo", "someday"]


class TaskCreate(BaseModel):
    title: str = Field(min_length=1, max_length=255)
    description: str | None = None
    status: TaskStatus = "todo"
    priority: TaskPriority = "medium"
    due_at: datetime | None = None
    project_tag: str | None = Field(default=None, max_length=100)
    parent_task_id: str | None = None
    kind: TaskKind = "task"
    # Left out, it is the day on which the task is written down.
    given_on: date | None = None

    @field_validator("title")
    @classmethod
    def validate_title(cls, v: str) -> str:
        cleaned = v.strip()
        if not cleaned:
            raise ValueError("Title must not be blank")
        return cleaned


class TaskUpdate(BaseModel):
    title: str | None = Field(default=None, min_length=1, max_length=255)
    description: str | None = None
    status: TaskStatus | None = None
    priority: TaskPriority | None = None
    due_at: datetime | None = None
    project_tag: str | None = Field(default=None, max_length=100)
    parent_task_id: str | None = None
    kind: TaskKind | None = None
    given_on: date | None = None

    @field_validator("title")
    @classmethod
    def validate_title(cls, v: str | None) -> str | None:
        if v is None:
            return None
        cleaned = v.strip()
        if not cleaned:
            raise ValueError("Title must not be blank")
        return cleaned


class TaskOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    user_id: str
    title: str
    description: str | None
    status: TaskStatus
    priority: TaskPriority
    due_at: datetime | None
    project_tag: str | None
    parent_task_id: str | None
    kind: TaskKind
    given_on: date | None
    step_order: int | None = None
    completed_at: datetime | None
    created_at: datetime
    updated_at: datetime


class TaskDetailOut(TaskOut):
    subtasks: list[TaskOut] = Field(default_factory=list)
    reminders: list[ReminderOut] = Field(default_factory=list)


class TaskListResponse(BaseModel):
    items: list[TaskOut]
    total: int
