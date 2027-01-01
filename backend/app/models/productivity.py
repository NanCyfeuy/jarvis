from datetime import date, datetime

from sqlalchemy import Date, ForeignKey, Integer, String, Text
from sqlalchemy.orm import Mapped, mapped_column, validates

from app.core.database import Base
from app.models.base import TimestampMixin, UtcDateTime, generate_uuid, utcnow


class Task(Base, TimestampMixin):
    __tablename__ = "tasks"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    title: Mapped[str] = mapped_column(String(255), nullable=False)
    description: Mapped[str | None] = mapped_column(Text, nullable=True)
    status: Mapped[str] = mapped_column(String(50), nullable=False, default="todo")
    priority: Mapped[str] = mapped_column(String(50), nullable=False, default="medium")
    due_at: Mapped[datetime | None] = mapped_column(UtcDateTime, nullable=True)
    project_tag: Mapped[str | None] = mapped_column(String(100), nullable=True)
    parent_task_id: Mapped[str | None] = mapped_column(
        String(36),
        ForeignKey("tasks.id", ondelete="SET NULL"),
        nullable=True,
    )
    # "task" for work with a deadline, "todo" for a small thing, "someday" for one without a day.
    kind: Mapped[str] = mapped_column(
        String(16), nullable=False, default="task", server_default="task"
    )
    given_on: Mapped[date | None] = mapped_column(Date, nullable=True)
    # The place among the steps of the main task. Steps without one follow, by their due date.
    step_order: Mapped[int | None] = mapped_column(Integer, nullable=True)
    completed_at: Mapped[datetime | None] = mapped_column(UtcDateTime, nullable=True)

    @validates("status")
    def _keep_completion_time(self, _key: str, value: str) -> str:
        if value != "done":
            self.completed_at = None
        elif self.status != "done" or self.completed_at is None:
            self.completed_at = utcnow()
        return value


class Reminder(Base, TimestampMixin):
    __tablename__ = "reminders"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    task_id: Mapped[str | None] = mapped_column(
        String(36),
        ForeignKey("tasks.id", ondelete="SET NULL"),
        nullable=True,
    )
    note_id: Mapped[str | None] = mapped_column(
        String(36),
        ForeignKey("notes.id", ondelete="CASCADE", name="fk_reminders_note_id"),
        nullable=True,
        index=True,
    )
    debt_id: Mapped[str | None] = mapped_column(
        String(36),
        ForeignKey("debts.id", ondelete="CASCADE", name="fk_reminders_debt_id"),
        nullable=True,
        index=True,
    )
    # The subscription whose next date it tells.
    recurring_id: Mapped[str | None] = mapped_column(
        String(36),
        ForeignKey(
            "finance_recurring_transactions.id",
            ondelete="CASCADE",
            name="fk_reminders_recurring_id",
        ),
        nullable=True,
        index=True,
    )
    # The event that it tells. It rings lead_minutes before each start up to repeat_until.
    event_id: Mapped[str | None] = mapped_column(
        String(36),
        ForeignKey("events.id", ondelete="CASCADE", name="fk_reminders_event_id"),
        nullable=True,
        index=True,
    )
    lead_minutes: Mapped[int | None] = mapped_column(Integer, nullable=True)
    repeat_until: Mapped[date | None] = mapped_column(Date, nullable=True)
    title: Mapped[str] = mapped_column(String(255), nullable=False)
    remind_at: Mapped[datetime] = mapped_column(UtcDateTime, nullable=False)
    status: Mapped[str] = mapped_column(String(50), nullable=False, default="scheduled")
    recurrence_rule: Mapped[str | None] = mapped_column(String(255), nullable=True)
