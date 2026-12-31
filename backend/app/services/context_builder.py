from datetime import UTC, datetime, timedelta, tzinfo
from typing import Any
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.models.conversation import Message
from app.models.integration import IntegrationConnection
from app.models.memory import Memory
from app.models.productivity import Task
from app.services.calendar import list_calendar_events
from app.services.class_schedule import list_classes
from app.services.memory_retrieval import rank_memories
from app.services.persona import introduce_with_style
from app.services.preference import get_user_preferences
from app.services.reminder import list_reminders
from app.services.task import list_tasks

_INTEGRATION_DISPLAY_ORDER: tuple[tuple[str, str], ...] = (
    ("google_calendar", "Google Calendar"),
    ("gmail", "Gmail"),
    ("google_drive", "Google Drive"),
    ("notion", "Notion"),
)


async def build_chat_messages(
    db: AsyncSession,
    user_id: str,
    conversation_id: str,
    *,
    user_message: str,
    exclude_message_ids: set[str] | None = None,
    history_limit: int = 20,
    settings: Settings | None = None,
) -> list[dict[str, Any]]:
    pref = await get_user_preferences(db, user_id)
    cleaned_tz = (pref.timezone or "").strip() if pref and pref.timezone else ""
    if not cleaned_tz or cleaned_tz.upper() == "UTC":
        user_tz: tzinfo = UTC
        tz_label = "UTC"
    else:
        try:
            user_tz = ZoneInfo(cleaned_tz)
            tz_label = user_tz.key
        except (ZoneInfoNotFoundError, KeyError, ValueError, OSError):
            user_tz = UTC
            tz_label = "UTC"

    now_utc = datetime.now(UTC)
    now_local = now_utc.astimezone(user_tz)

    system_instruction = (
        f"{introduce_with_style(pref, 'an autonomous personal AI executive assistant')}\n"
        "Your communication is clear, proactive, honest, and concise.\n"
        "Never fabricate personal data or claim knowledge you do not possess.\n"
        "When modifying user data, always respect the autonomy framework and user preferences.\n"
        "When a write tool returns status 'pending' (executed=false / requires_user_approval=true),"
        " the action has NOT been executed yet; never claim it is already completed or deleted"
        "—inform the user that it is awaiting their approval in the approval card.\n"
        "After a change, say in one short sentence what was done. When more than one thing fits "
        "a request, ask which one is meant; never guess.\n"
        f"Current UTC time: {now_utc.isoformat()}\n"
        f"User local time: {now_local.strftime('%A')}, {now_local.isoformat()} ({tz_label})"
    )

    prof_stmt = (
        select(Memory)
        .where(
            Memory.user_id == user_id,
            Memory.category == "profile",
            Memory.is_active.is_(True),
        )
        .order_by(Memory.updated_at.desc())
    )
    prof_res = await db.execute(prof_stmt)
    profile_mems = list(prof_res.scalars().all())

    profile_section = ""
    if profile_mems:
        lines = [f"- {m.content}" for m in profile_mems if m.content]
        if lines:
            profile_section = "\n\nUser Profile & Durable Preferences:\n" + "\n".join(lines)

    other_stmt = (
        select(Memory)
        .where(
            Memory.user_id == user_id,
            Memory.category.in_(["persistent", "contextual"]),
            Memory.is_active.is_(True),
        )
        .order_by(Memory.updated_at.desc())
    )
    other_res = await db.execute(other_stmt)
    other_mems = list(other_res.scalars().all())

    ranked = rank_memories(user_message, other_mems, limit=8, now_utc=now_utc)
    scored_mems: list[Memory] = [m for m, _ in ranked]
    seen_ids = {m.id for m in scored_mems}

    for m in other_mems:
        if m.id not in seen_ids and len(scored_mems) < 8:
            if m.category == "contextual":
                scored_mems.append(m)
                seen_ids.add(m.id)

    relevant_section = ""
    if scored_mems:
        scored_mems = scored_mems[:8]
        lines = [f"- [{m.category}] {m.content}" for m in scored_mems if m.content]
        if lines:
            relevant_section = (
                "\n\nRelevant Contextual & Persistent Memories:\n" + "\n".join(lines)
            )

    overdue_res = await list_tasks(db, user_id, overdue_only=True, limit=100)
    overdue_count = overdue_res.total

    task_stmt = (
        select(Task)
        .where(
            Task.user_id == user_id,
            Task.status.notin_(["done", "archived", "cancelled"]),
            Task.kind != "someday",
        )
        .order_by(Task.due_at.asc().nulls_last(), Task.priority.desc())
        .limit(5)
    )
    task_res = await db.execute(task_stmt)
    active_tasks = list(task_res.scalars().all())

    reminder_res = await list_reminders(
        db, user_id, status_filter="scheduled", upcoming_hours=24, limit=5
    )
    upcoming_reminders = reminder_res.items

    workload_lines = [f"Overdue tasks: {overdue_count}"]
    if active_tasks:
        workload_lines.append("Active tasks:")
        for t in active_tasks:
            due_str = f", due: {t.due_at.isoformat()}" if t.due_at else ""
            workload_lines.append(f"- [{t.priority}] {t.title}{due_str}")
    if upcoming_reminders:
        workload_lines.append("Upcoming reminders (next 24h):")
        for r in upcoming_reminders:
            due = r.next_occurrences[0] if r.next_occurrences else r.remind_at
            workload_lines.append(f"- {r.title} at {due.isoformat()}")

    workload_section = "\n\nWorkload Snapshot:\n" + "\n".join(workload_lines)

    class_lines: list[str] = []
    for name, day in (
        ("Today", now_local.date()),
        ("Tomorrow", now_local.date() + timedelta(days=1)),
    ):
        for item in (await list_classes(db, user_id, day=day)).items:
            place = f" ({item.place})" if item.place else ""
            class_lines.append(
                f"- {name}: {item.course}, {item.start_time} to {item.end_time}{place}"
            )
    classes_section = (
        "\n\nClasses today and tomorrow (local time):\n" + "\n".join(class_lines)
        if class_lines
        else ""
    )

    calendar_section = ""
    if settings is not None:
        try:
            cal_res = await list_calendar_events(
                db,
                user_id,
                settings,
                time_min=now_utc,
                time_max=now_utc + timedelta(hours=48),
                max_results=15,
            )
            if cal_res.connected and cal_res.items:
                cal_lines: list[str] = []
                for ev in cal_res.items:
                    ev_start = ev.start.astimezone(user_tz).isoformat()
                    ev_end = ev.end.astimezone(user_tz).isoformat()
                    loc_suffix = f" ({ev.location})" if ev.location else ""
                    cal_lines.append(f"- {ev.summary}: {ev_start} to {ev_end}{loc_suffix}")
                calendar_section = "\n\nUpcoming Calendar Events (next 48h):\n" + "\n".join(
                    cal_lines
                )
        except Exception:
            calendar_section = ""

    integrations_section = ""
    try:
        conn_stmt = select(IntegrationConnection.provider).where(
            IntegrationConnection.user_id == user_id,
            IntegrationConnection.status == "connected",
        )
        conn_res = await db.execute(conn_stmt)
        connected_providers = {str(p) for p in conn_res.scalars().all() if p}
        if connected_providers:
            labels = [
                label
                for provider_key, label in _INTEGRATION_DISPLAY_ORDER
                if provider_key in connected_providers
            ]
            for provider_key in sorted(connected_providers):
                if all(k != provider_key for k, _ in _INTEGRATION_DISPLAY_ORDER):
                    labels.append(provider_key)
            if labels:
                integrations_section = (
                    "\n\nConnected External Integrations:\n"
                    + "\n".join(f"- {label}" for label in labels)
                )
    except Exception:
        integrations_section = ""

    system_content = (
        f"{system_instruction}{profile_section}{relevant_section}"
        f"{workload_section}{classes_section}{calendar_section}{integrations_section}"
    )

    hist_stmt = select(Message).where(
        Message.conversation_id == conversation_id,
        Message.user_id == user_id,
        Message.role.in_(["user", "assistant"]),
    )
    if exclude_message_ids:
        hist_stmt = hist_stmt.where(Message.id.notin_(exclude_message_ids))

    hist_stmt = hist_stmt.order_by(Message.created_at.desc(), Message.id.desc()).limit(
        history_limit
    )
    hist_res = await db.execute(hist_stmt)
    recent_msgs = list(reversed(hist_res.scalars().all()))

    formatted_history: list[dict[str, Any]] = [
        {"role": m.role, "content": m.content}
        for m in recent_msgs
        if m.content and m.content.strip()
    ]

    return [
        {"role": "system", "content": system_content},
        *formatted_history,
        {"role": "user", "content": user_message},
    ]
