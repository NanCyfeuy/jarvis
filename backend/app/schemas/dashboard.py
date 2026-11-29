from pydantic import BaseModel

from app.schemas.reminder import ReminderOut
from app.schemas.task import TaskOut


class DashboardSummaryOut(BaseModel):
    today_tasks: list[TaskOut]
    overdue_count: int
    upcoming_reminders: list[ReminderOut]
    pending_approvals_count: int
    active_memories_count: int
