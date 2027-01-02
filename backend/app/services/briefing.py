import re
from dataclasses import dataclass, field
from datetime import UTC, datetime, timedelta
from typing import Any

from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.models.autonomy import ActionProposal
from app.models.briefing import DailyBriefing
from app.models.productivity import Reminder, Task
from app.schemas.briefing import (
    BriefingGenerator,
    DailyBriefingOut,
    InsightSeverity,
    ProactiveInsightOut,
    ProactiveInsightsResponse,
)
from app.schemas.calendar import CalendarConflictItem, CalendarEventOut
from app.schemas.class_schedule import ClassOut
from app.schemas.finance import BudgetStatusOut
from app.schemas.preference import ProactivityLevel, UserPreferenceOut
from app.services.autonomy import close_stale_proposals
from app.services.calendar import detect_calendar_conflicts
from app.services.class_schedule import list_classes
from app.services.common import resolve_timezone
from app.services.finance import get_finance_summary
from app.services.llm_adapter import LLMError, call_llm
from app.services.llm_config import resolve_llm_slot
from app.services.persona import introduce_with_style
from app.services.preference import get_or_create_preference, get_user_preferences
from app.services.reminder import find_upcoming_reminders
from app.services.schedule import list_schedule

_HHMM_RE = re.compile(r"^([01]\d|2[0-3]):[0-5]\d$")


@dataclass
class _BriefingContext:
    briefing_date: str
    local_weekday: str
    local_time: str
    timezone: str
    language: str
    proactivity_level: ProactivityLevel
    quiet_hours_active: bool
    overdue_tasks: list[Task]
    today_tasks: list[Task]
    unscheduled_tasks: list[Task]
    upcoming_reminders: list[Reminder]
    pending_approvals_count: int
    insights: list[ProactiveInsightOut]
    classes: list[ClassOut] = field(default_factory=list)
    calendar_events: list[CalendarEventOut] = field(default_factory=list)
    calendar_conflicts: list[CalendarConflictItem] = field(default_factory=list)


def _budget_name(budget: BudgetStatusOut) -> str:
    if budget.wallet_name is None:
        return budget.category
    return f"{budget.category} ({budget.wallet_name})"


def _as_utc(dt: datetime) -> datetime:
    if dt.tzinfo is None:
        return dt.replace(tzinfo=UTC)
    return dt.astimezone(UTC)


def _parse_hhmm(raw: Any) -> int | None:
    if not isinstance(raw, str) or not _HHMM_RE.fullmatch(raw):
        return None
    hour = int(raw[:2])
    minute = int(raw[3:5])
    return hour * 60 + minute


def _normalize_proactivity(level: str | None) -> ProactivityLevel:
    if level in ("quiet", "balanced", "proactive"):
        return level
    return "balanced"


def is_quiet_hours_active(quiet_hours: dict[str, Any] | None, now_local: datetime) -> bool:
    if not isinstance(quiet_hours, dict):
        return False
    enabled = quiet_hours.get("enabled", True)
    if enabled is False or not isinstance(enabled, bool):
        return False

    start_minutes = _parse_hhmm(quiet_hours.get("start"))
    end_minutes = _parse_hhmm(quiet_hours.get("end"))
    if start_minutes is None or end_minutes is None or start_minutes == end_minutes:
        return False

    current_minutes = now_local.hour * 60 + now_local.minute
    if start_minutes < end_minutes:
        return start_minutes <= current_minutes < end_minutes
    return current_minutes >= start_minutes or current_minutes < end_minutes


def _filter_insights(
    candidates: list[ProactiveInsightOut],
    *,
    proactivity_level: ProactivityLevel,
    quiet_hours_active: bool,
) -> list[ProactiveInsightOut]:
    if quiet_hours_active or proactivity_level == "quiet":
        return [item for item in candidates if item.severity == "high"]
    if proactivity_level == "balanced":
        return [item for item in candidates if item.severity in ("high", "medium")]
    return list(candidates)


async def _collect_briefing_context(
    db: AsyncSession,
    user_id: str,
    *,
    now_utc: datetime | None = None,
    settings: Settings | None = None,
) -> _BriefingContext:
    await close_stale_proposals(db, user_id)
    pref = await get_or_create_preference(db, user_id)
    zone, timezone_label = resolve_timezone(pref.timezone)
    language = (pref.language or "en").strip() or "en"
    is_id = language.lower().startswith("id")
    proactivity_level = _normalize_proactivity(pref.proactivity_level)

    current_utc = _as_utc(now_utc) if now_utc is not None else datetime.now(UTC)
    now_local = current_utc.astimezone(zone)
    briefing_date = now_local.date().isoformat()
    quiet_active = is_quiet_hours_active(pref.quiet_hours_json, now_local)

    start_of_today_local = now_local.replace(hour=0, minute=0, second=0, microsecond=0)
    end_of_today_local = start_of_today_local + timedelta(days=1)
    start_of_today_utc = start_of_today_local.astimezone(UTC)
    end_of_today_utc = end_of_today_local.astimezone(UTC)

    overdue_query = (
        select(Task)
        .where(
            Task.user_id == user_id,
            Task.status.not_in(["done", "archived"]),
            Task.due_at.is_not(None),
            Task.due_at < current_utc,
        )
        .order_by(Task.due_at.asc())
    )
    overdue_tasks = list((await db.execute(overdue_query)).scalars().all())

    today_query = (
        select(Task)
        .where(
            Task.user_id == user_id,
            Task.status.not_in(["done", "archived"]),
            Task.due_at.is_not(None),
            Task.due_at >= start_of_today_utc,
            Task.due_at < end_of_today_utc,
        )
        .order_by(Task.due_at.asc())
    )
    today_tasks = list((await db.execute(today_query)).scalars().all())

    unscheduled_query = (
        select(Task)
        .where(
            Task.user_id == user_id,
            Task.status.not_in(["done", "archived"]),
            Task.due_at.is_(None),
            Task.kind != "someday",
        )
        .order_by(Task.created_at.asc())
    )
    unscheduled_tasks = list((await db.execute(unscheduled_query)).scalars().all())

    due_reminders = await find_upcoming_reminders(
        db,
        user_id,
        Reminder.status == "scheduled",
        zone=zone,
        now=current_utc,
        window=timedelta(hours=24),
    )
    upcoming_reminders = [reminder for _, reminder in due_reminders]

    approvals_query = (
        select(func.count())
        .select_from(ActionProposal)
        .where(
            ActionProposal.user_id == user_id,
            ActionProposal.status == "pending",
        )
    )
    pending_approvals_count = int((await db.execute(approvals_query)).scalar() or 0)

    classes = (await list_classes(db, user_id, day=now_local.date())).items

    calendar_events: list[CalendarEventOut] = []
    calendar_conflicts: list[CalendarConflictItem] = []
    if settings is not None:
        try:
            cal_res = await list_schedule(
                db,
                user_id,
                settings,
                time_min=start_of_today_utc,
                time_max=end_of_today_utc,
                max_results=20,
            )
            if cal_res.items:
                calendar_events = cal_res.items
                calendar_conflicts = detect_calendar_conflicts(calendar_events)
        except Exception:
            calendar_events = []
            calendar_conflicts = []

    candidates: list[ProactiveInsightOut] = []

    if calendar_conflicts:
        conflict_count = len(calendar_conflicts)
        candidates.append(
            ProactiveInsightOut(
                code="calendar_conflicts",
                severity="high",
                title="Bentrok jadwal kalender" if is_id else "Calendar conflicts",
                message=(
                    f"Ada {conflict_count} bentrok jadwal kalender hari ini."
                    if is_id
                    else f"You have {conflict_count} overlapping calendar conflict(s) today."
                ),
                count=conflict_count,
            )
        )

    if overdue_tasks:
        overdue_count = len(overdue_tasks)
        overdue_severity: InsightSeverity = "high" if overdue_count >= 3 else "medium"
        candidates.append(
            ProactiveInsightOut(
                code="overdue_backlog",
                severity=overdue_severity,
                title="Tugas terlambat" if is_id else "Overdue tasks",
                message=(
                    f"Ada {overdue_count} tugas yang melewati tenggat waktu."
                    if is_id
                    else f"You have {overdue_count} overdue task(s) requiring attention."
                ),
                count=overdue_count,
            )
        )

    if pending_approvals_count > 0:
        candidates.append(
            ProactiveInsightOut(
                code="pending_approvals",
                severity="high",
                title="Menunggu persetujuan" if is_id else "Pending approvals",
                message=(
                    f"Ada {pending_approvals_count} usulan aksi menunggu keputusan Anda."
                    if is_id
                    else f"{pending_approvals_count} action proposal(s) are waiting for approval."
                ),
                count=pending_approvals_count,
            )
        )

    if len(today_tasks) >= 3:
        today_count = len(today_tasks)
        candidates.append(
            ProactiveInsightOut(
                code="busy_day",
                severity="medium",
                title="Hari padat" if is_id else "Busy day ahead",
                message=(
                    f"Ada {today_count} tugas dijadwalkan untuk hari ini."
                    if is_id
                    else f"You have {today_count} tasks scheduled for today."
                ),
                count=today_count,
            )
        )

    if upcoming_reminders:
        rem_count = len(upcoming_reminders)
        soon_cutoff = current_utc + timedelta(hours=4)
        has_soon = any(due <= soon_cutoff for due, _ in due_reminders)
        rem_severity: InsightSeverity = "medium" if has_soon else "low"
        candidates.append(
            ProactiveInsightOut(
                code="upcoming_reminders",
                severity=rem_severity,
                title="Pengingat mendatang" if is_id else "Upcoming reminders",
                message=(
                    f"Ada {rem_count} pengingat terjadwal dalam 24 jam ke depan."
                    if is_id
                    else f"You have {rem_count} reminder(s) scheduled in the next 24 hours."
                ),
                count=rem_count,
            )
        )

    if len(unscheduled_tasks) >= 3:
        unsched_count = len(unscheduled_tasks)
        candidates.append(
            ProactiveInsightOut(
                code="unscheduled_tasks",
                severity="low",
                title="Tugas belum dijadwalkan" if is_id else "Unscheduled tasks",
                message=(
                    f"Ada {unsched_count} tugas aktif yang belum memiliki tenggat waktu."
                    if is_id
                    else f"You have {unsched_count} active tasks without a due date."
                ),
                count=unsched_count,
            )
        )

    try:
        fin_summary = await get_finance_summary(db, user_id)
        over_budgets = [b for b in fin_summary.budgets if b.is_over_budget]
        warning_budgets = [
            b for b in fin_summary.budgets if not b.is_over_budget and b.percent_used >= 80.0
        ]
        if over_budgets:
            over_names = ", ".join(_budget_name(b) for b in over_budgets[:3])
            candidates.append(
                ProactiveInsightOut(
                    code="budget_exceeded",
                    severity="high",
                    title="Anggaran terlampaui" if is_id else "Budget exceeded",
                    message=(
                        f"Ada {len(over_budgets)} kategori anggaran melampaui batas bulan ini "
                        f"({over_names})."
                        if is_id
                        else f"{len(over_budgets)} monthly budget(s) exceeded ({over_names})."
                    ),
                    count=len(over_budgets),
                )
            )
        if warning_budgets:
            warn_names = ", ".join(_budget_name(b) for b in warning_budgets[:3])
            candidates.append(
                ProactiveInsightOut(
                    code="budget_warning",
                    severity="medium",
                    title="Anggaran mendekati batas" if is_id else "Budget nearing limit",
                    message=(
                        f"Ada {len(warning_budgets)} kategori anggaran sudah mencapai >= 80% "
                        f"batas bulan ini ({warn_names})."
                        if is_id
                        else f"{len(warning_budgets)} monthly budget(s) reached >= 80% "
                        f"({warn_names})."
                    ),
                    count=len(warning_budgets),
                )
            )
    except Exception:
        pass

    filtered_insights = _filter_insights(
        candidates,
        proactivity_level=proactivity_level,
        quiet_hours_active=quiet_active,
    )

    return _BriefingContext(
        briefing_date=briefing_date,
        local_weekday=now_local.strftime("%A"),
        local_time=now_local.strftime("%H:%M"),
        timezone=timezone_label,
        language=language,
        proactivity_level=proactivity_level,
        quiet_hours_active=quiet_active,
        overdue_tasks=overdue_tasks,
        today_tasks=today_tasks,
        unscheduled_tasks=unscheduled_tasks,
        upcoming_reminders=upcoming_reminders,
        pending_approvals_count=pending_approvals_count,
        classes=classes,
        calendar_events=calendar_events,
        calendar_conflicts=calendar_conflicts,
        insights=filtered_insights,
    )


async def compute_proactive_insights(
    db: AsyncSession,
    user_id: str,
    *,
    now_utc: datetime | None = None,
    settings: Settings | None = None,
) -> ProactiveInsightsResponse:
    ctx = await _collect_briefing_context(db, user_id, now_utc=now_utc, settings=settings)
    return ProactiveInsightsResponse(
        briefing_date=ctx.briefing_date,
        timezone=ctx.timezone,
        proactivity_level=ctx.proactivity_level,
        quiet_hours_active=ctx.quiet_hours_active,
        insights=ctx.insights,
    )


def _build_highlights(ctx: _BriefingContext) -> list[str]:
    is_id = ctx.language.lower().startswith("id")
    highlights: list[str] = []

    if ctx.overdue_tasks:
        titles = ", ".join(task.title for task in ctx.overdue_tasks[:3])
        if is_id:
            highlights.append(f"Terlambat ({len(ctx.overdue_tasks)}): {titles}")
        else:
            highlights.append(f"Overdue ({len(ctx.overdue_tasks)}): {titles}")

    if ctx.classes:
        names = ", ".join(f"{item.start_time} {item.course}" for item in ctx.classes)
        if is_id:
            highlights.append(f"Kelas hari ini ({len(ctx.classes)}): {names}")
        else:
            highlights.append(f"Classes today ({len(ctx.classes)}): {names}")

    if ctx.calendar_events:
        summaries = ", ".join(ev.summary for ev in ctx.calendar_events[:3])
        if is_id:
            highlights.append(f"Agenda kalender hari ini ({len(ctx.calendar_events)}): {summaries}")
        else:
            highlights.append(f"Calendar today ({len(ctx.calendar_events)}): {summaries}")

    if ctx.today_tasks:
        titles = ", ".join(task.title for task in ctx.today_tasks[:3])
        if is_id:
            highlights.append(f"Jadwal hari ini ({len(ctx.today_tasks)}): {titles}")
        else:
            highlights.append(f"Due today ({len(ctx.today_tasks)}): {titles}")

    if ctx.upcoming_reminders:
        titles = ", ".join(rem.title for rem in ctx.upcoming_reminders[:3])
        if is_id:
            highlights.append(f"Pengingat 24 jam ({len(ctx.upcoming_reminders)}): {titles}")
        else:
            highlights.append(f"Upcoming reminders ({len(ctx.upcoming_reminders)}): {titles}")

    if ctx.pending_approvals_count > 0:
        if is_id:
            highlights.append(f"Persetujuan tertunda: {ctx.pending_approvals_count} usulan aksi")
        else:
            highlights.append(
                f"Pending approvals: {ctx.pending_approvals_count} action proposal(s)"
            )

    return highlights


def _build_deterministic_summary(ctx: _BriefingContext) -> str:
    is_id = ctx.language.lower().startswith("id")
    parts: list[str] = []

    if is_id:
        if ctx.overdue_tasks:
            top_overdue = ctx.overdue_tasks[0].title
            parts.append(
                f"Anda memiliki {len(ctx.overdue_tasks)} tugas terlambat (terdekat: {top_overdue})."
            )
        if ctx.classes:
            first = ctx.classes[0]
            parts.append(
                f"Ada {len(ctx.classes)} kelas hari ini, dimulai pukul {first.start_time} "
                f"dengan {first.course}."
            )
        if ctx.calendar_events:
            top_event = ctx.calendar_events[0].summary
            parts.append(
                f"Ada {len(ctx.calendar_events)} agenda kalender hari ini (diawali {top_event})."
            )
        if ctx.today_tasks:
            top_today = ctx.today_tasks[0].title
            parts.append(
                f"Ada {len(ctx.today_tasks)} tugas dijadwalkan hari ini, dimulai dari {top_today}."
            )
        if ctx.upcoming_reminders:
            next_rem = ctx.upcoming_reminders[0].title
            parts.append(
                f"Terdapat {len(ctx.upcoming_reminders)} pengingat 24 jam ke depan ({next_rem})."
            )
        if ctx.pending_approvals_count > 0:
            parts.append(
                f"Ada {ctx.pending_approvals_count} usulan aksi yang menunggu persetujuan Anda."
            )
        if not parts:
            return (
                f"Ringkasan {ctx.briefing_date}: belum ada tugas jatuh tempo atau pengingat "
                "mendesak hari ini. Anda memiliki ruang lega untuk fokus pada prioritas Anda."
            )
        return f"Ringkasan {ctx.briefing_date}: " + " ".join(parts)

    if ctx.overdue_tasks:
        top_overdue = ctx.overdue_tasks[0].title
        parts.append(
            f"You have {len(ctx.overdue_tasks)} overdue task(s), starting with {top_overdue}."
        )
    if ctx.classes:
        first = ctx.classes[0]
        parts.append(
            f"You have {len(ctx.classes)} class(es) today, starting at {first.start_time} "
            f"with {first.course}."
        )
    if ctx.calendar_events:
        top_event = ctx.calendar_events[0].summary
        parts.append(
            f"You have {len(ctx.calendar_events)} calendar event(s) today, "
            f"starting with {top_event}."
        )
    if ctx.today_tasks:
        top_today = ctx.today_tasks[0].title
        parts.append(
            f"There are {len(ctx.today_tasks)} task(s) scheduled for today, including {top_today}."
        )
    if ctx.upcoming_reminders:
        next_rem = ctx.upcoming_reminders[0].title
        parts.append(
            f"You have {len(ctx.upcoming_reminders)} reminder(s) in the next 24 hours ({next_rem})."
        )
    if ctx.pending_approvals_count > 0:
        parts.append(
            f"{ctx.pending_approvals_count} action proposal(s) are awaiting your approval."
        )
    if not parts:
        return (
            f"Daily briefing for {ctx.briefing_date}: no overdue tasks or urgent reminders today. "
            "Your schedule looks clear to focus on deep work."
        )
    return f"Daily briefing for {ctx.briefing_date}: " + " ".join(parts)


def _build_briefing_llm_messages(
    ctx: _BriefingContext,
    highlights: list[str],
    preferences: UserPreferenceOut,
) -> list[dict[str, Any]]:
    is_id = ctx.language.lower().startswith("id")
    lang_instruction = (
        "Tulis ringkasan harian singkat (2-4 kalimat) dalam Bahasa Indonesia yang jelas dan hangat."
        if is_id
        else "Write a concise daily briefing (2-4 sentences) in clear, helpful English."
    )
    bullet_lines = "\n".join(f"- {item}" for item in highlights) if highlights else "- None"
    insight_lines = (
        "\n".join(f"- [{item.severity}] {item.title}: {item.message}" for item in ctx.insights)
        if ctx.insights
        else "- None"
    )
    user_content = (
        f"Current local date and time: {ctx.local_weekday}, {ctx.briefing_date} "
        f"{ctx.local_time} ({ctx.timezone})\n"
        f"Counts: overdue={len(ctx.overdue_tasks)}, today={len(ctx.today_tasks)}, "
        f"unscheduled={len(ctx.unscheduled_tasks)}, reminders_24h={len(ctx.upcoming_reminders)}, "
        f"classes={len(ctx.classes)}, calendar_events={len(ctx.calendar_events)}, "
        f"calendar_conflicts={len(ctx.calendar_conflicts)}, "
        f"pending_approvals={ctx.pending_approvals_count}\n"
        f"Highlights:\n{bullet_lines}\n"
        f"Insights:\n{insight_lines}"
    )
    return [
        {
            "role": "system",
            "content": (
                f"{introduce_with_style(preferences, 'a personal productivity assistant')}\n"
                f"{lang_instruction} Match your greeting and weekday strictly to the "
                "provided local date and time. Do not invent tasks or reminders not listed."
            ),
        },
        {"role": "user", "content": user_content},
    ]


async def get_or_generate_today_briefing(
    db: AsyncSession,
    user_id: str,
    settings: Settings,
    *,
    force_refresh: bool = False,
    now_utc: datetime | None = None,
) -> DailyBriefingOut:
    ctx = await _collect_briefing_context(db, user_id, now_utc=now_utc, settings=settings)

    existing_result = await db.execute(
        select(DailyBriefing).where(
            DailyBriefing.user_id == user_id,
            DailyBriefing.briefing_date == ctx.briefing_date,
        )
    )
    existing = existing_result.scalar_one_or_none()

    if existing is not None and not force_refresh:
        cached_generator: BriefingGenerator = (
            "llm" if existing.generated_by == "llm" else "deterministic"
        )
        return DailyBriefingOut(
            id=existing.id,
            briefing_date=existing.briefing_date,
            timezone=ctx.timezone,
            language=ctx.language,
            summary_text=existing.summary_text,
            highlights=list(existing.highlights_json or []),
            insights=ctx.insights,
            generated_by=cached_generator,
            cached=True,
            quiet_hours_active=ctx.quiet_hours_active,
            proactivity_level=ctx.proactivity_level,
            created_at=existing.created_at,
            updated_at=existing.updated_at,
        )

    highlights = _build_highlights(ctx)
    deterministic_summary = _build_deterministic_summary(ctx)
    summary_text = deterministic_summary
    generated_by: BriefingGenerator = "deterministic"

    resolved = await resolve_llm_slot(db, user_id, "fast", settings, fallback_to_smart=True)
    if resolved is not None:
        preferences = await get_user_preferences(db, user_id)
        messages = _build_briefing_llm_messages(ctx, highlights, preferences)
        try:
            resp = await call_llm(resolved, messages)
            if resp.content and resp.content.strip():
                summary_text = resp.content.strip()
                generated_by = "llm"
        except (LLMError, Exception):
            summary_text = deterministic_summary
            generated_by = "deterministic"

    insights_payload = [item.model_dump() for item in ctx.insights]
    if existing is not None:
        existing.summary_text = summary_text
        existing.highlights_json = highlights
        existing.insights_json = insights_payload
        existing.generated_by = generated_by
        row = existing
    else:
        row = DailyBriefing(
            user_id=user_id,
            briefing_date=ctx.briefing_date,
            summary_text=summary_text,
            highlights_json=highlights,
            insights_json=insights_payload,
            generated_by=generated_by,
        )
        db.add(row)

    cached = False
    try:
        await db.commit()
        await db.refresh(row)
    except IntegrityError:
        await db.rollback()
        winner_result = await db.execute(
            select(DailyBriefing).where(
                DailyBriefing.user_id == user_id,
                DailyBriefing.briefing_date == ctx.briefing_date,
            )
        )
        winner = winner_result.scalar_one_or_none()
        if winner is None:
            raise
        if force_refresh:
            winner.summary_text = summary_text
            winner.highlights_json = highlights
            winner.insights_json = insights_payload
            winner.generated_by = generated_by
            await db.commit()
            await db.refresh(winner)
            row = winner
            cached = False
        else:
            row = winner
            generated_by = "llm" if winner.generated_by == "llm" else "deterministic"
            cached = True

    return DailyBriefingOut(
        id=row.id,
        briefing_date=row.briefing_date,
        timezone=ctx.timezone,
        language=ctx.language,
        summary_text=row.summary_text,
        highlights=list(row.highlights_json or []),
        insights=ctx.insights,
        generated_by=generated_by,
        cached=cached,
        quiet_hours_active=ctx.quiet_hours_active,
        proactivity_level=ctx.proactivity_level,
        created_at=row.created_at,
        updated_at=row.updated_at,
    )
