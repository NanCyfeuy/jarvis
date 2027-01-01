from datetime import UTC, datetime, timedelta
from typing import Any

from fastapi import HTTPException, status
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.models.base import utcnow
from app.models.conversation import Conversation
from app.models.routine import Routine, RoutineRun
from app.schemas.autonomy import ActionProposalOut
from app.schemas.routine import (
    RoutineCreate,
    RoutineListResponse,
    RoutineOut,
    RoutinePresetListResponse,
    RoutinePresetOut,
    RoutineRunListResponse,
    RoutineRunOut,
    RoutineRunStatus,
    RoutineRunStepResult,
    RoutineStep,
    RoutineStepType,
    RoutineTriggerType,
    RoutineUpdate,
)
from app.services.audit import record_audit_log
from app.services.autonomy import propose_or_execute_action
from app.services.briefing import get_or_generate_today_briefing
from app.services.calendar import detect_calendar_conflicts
from app.services.common import ensure_utc, resolve_timezone
from app.services.finance import get_finance_summary
from app.services.gmail import summarize_gmail_messages
from app.services.preference import get_or_create_preference
from app.services.schedule import list_schedule
from app.services.task import list_tasks

ROUTINE_PRESETS: tuple[RoutinePresetOut, ...] = (
    RoutinePresetOut(
        slug="morning_kickoff",
        name="Morning Kickoff",
        description=(
            "Summarize open tasks, check today's calendar and conflicts, scan unread "
            "emails, and review personal finance."
        ),
        trigger_type="schedule",
        schedule_time="08:00",
        schedule_days=[0, 1, 2, 3, 4],
        steps=[
            RoutineStep(step_type="summarize_tasks", config={"limit": 10}),
            RoutineStep(step_type="check_calendar", config={}),
            RoutineStep(step_type="summarize_unread_emails", config={"query": "is:unread"}),
            RoutineStep(step_type="finance_check", config={}),
        ],
    ),
    RoutinePresetOut(
        slug="evening_wrapup",
        name="Evening Wrap-Up",
        description=(
            "Review remaining open tasks, check recent spending, and propose a follow-up "
            "task for tomorrow's top priorities."
        ),
        trigger_type="schedule",
        schedule_time="20:00",
        schedule_days=[0, 1, 2, 3, 4, 5, 6],
        steps=[
            RoutineStep(step_type="summarize_tasks", config={"limit": 10}),
            RoutineStep(step_type="finance_check", config={}),
            RoutineStep(
                step_type="propose_task",
                config={
                    "title": "Review tomorrow's top 3 priorities",
                    "priority": "medium",
                },
            ),
        ],
    ),
    RoutinePresetOut(
        slug="weekly_review",
        name="Weekly Finance & Tasks Review",
        description=(
            "Review open tasks, weekly finance status, and generate today's daily briefing."
        ),
        trigger_type="schedule",
        schedule_time="18:00",
        schedule_days=[6],
        steps=[
            RoutineStep(step_type="summarize_tasks", config={"limit": 20}),
            RoutineStep(step_type="finance_check", config={"days": 7}),
            RoutineStep(step_type="daily_briefing", config={}),
        ],
    ),
)

_PRESETS_ID: dict[str, dict[str, str]] = {
    "morning_kickoff": {
        "name": "Awal pagi",
        "description": (
            "Meringkas tugas yang belum selesai, melihat kalender hari ini dan jadwal yang "
            "bentrok, membaca email baru, dan memeriksa keuangan."
        ),
    },
    "evening_wrapup": {
        "name": "Penutup hari",
        "description": (
            "Melihat tugas yang tersisa dan pengeluaran terakhir, lalu mengusulkan tugas "
            "lanjutan untuk prioritas besok."
        ),
        "task_title": "Tinjau 3 prioritas utama besok",
    },
    "weekly_review": {
        "name": "Tinjauan mingguan keuangan dan tugas",
        "description": (
            "Melihat tugas yang belum selesai dan keuangan minggu ini, lalu membuat "
            "ringkasan hari ini."
        ),
    },
}

_PRESETS_BY_SLUG: dict[str, RoutinePresetOut] = {p.slug: p for p in ROUTINE_PRESETS}


def _safe_positive_int(raw: Any, *, default: int, minimum: int = 1, maximum: int = 10000) -> int:
    if raw is None or isinstance(raw, bool):
        return default
    try:
        val = int(raw)
    except (TypeError, ValueError):
        return default
    if val < minimum:
        return minimum
    if val > maximum:
        return maximum
    return val


def to_routine_out(row: Routine) -> RoutineOut:
    trigger_type: RoutineTriggerType = (
        "schedule" if row.trigger_type == "schedule" else "manual"
    )
    steps = [RoutineStep.model_validate(item) for item in (row.steps_json or [])]
    return RoutineOut(
        id=row.id,
        name=row.name,
        slug=row.slug,
        description=row.description,
        trigger_type=trigger_type,
        schedule_time=row.schedule_time,
        schedule_days=list(row.schedule_days) if row.schedule_days is not None else None,
        steps=steps,
        is_enabled=row.is_enabled,
        is_preset=row.is_preset,
        last_run_at=row.last_run_at,
        created_at=row.created_at,
        updated_at=row.updated_at,
    )


def to_routine_run_out(
    row: RoutineRun,
    *,
    proposals: list[ActionProposalOut] | None = None,
) -> RoutineRunOut:
    run_status: RoutineRunStatus = (
        row.status if row.status in ("completed", "partial", "failed") else "completed"
    )  # type: ignore[assignment]
    step_results = [
        RoutineRunStepResult.model_validate(item) for item in (row.step_results_json or [])
    ]
    return RoutineRunOut(
        id=row.id,
        routine_id=row.routine_id,
        status=run_status,
        summary_text=row.summary_text,
        step_results=step_results,
        proposals_created=row.proposals_created,
        proposals=list(proposals or []),
        triggered_by=row.triggered_by,
        created_at=row.created_at,
    )


def _is_indonesian(language: str | None) -> bool:
    return (language or "en").strip().lower().startswith("id")


def _localized_preset(preset: RoutinePresetOut, is_id: bool) -> RoutinePresetOut:
    texts = _PRESETS_ID.get(preset.slug)
    if not is_id or texts is None:
        return preset
    steps = [
        RoutineStep(step_type=step.step_type, config={**step.config, "title": texts["task_title"]})
        if step.step_type == "propose_task" and "task_title" in texts
        else step
        for step in preset.steps
    ]
    return preset.model_copy(
        update={"name": texts["name"], "description": texts["description"], "steps": steps}
    )


async def list_presets(db: AsyncSession, user_id: str) -> RoutinePresetListResponse:
    is_id = _is_indonesian((await get_or_create_preference(db, user_id)).language)
    return RoutinePresetListResponse(items=[_localized_preset(p, is_id) for p in ROUTINE_PRESETS])


async def _get_owned_routine(db: AsyncSession, user_id: str, routine_id: str) -> Routine:
    res = await db.execute(
        select(Routine).where(Routine.id == routine_id, Routine.user_id == user_id)
    )
    routine = res.scalar_one_or_none()
    if routine is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "ROUTINE_NOT_FOUND",
                "message": "Routine not found",
                "details": {},
            },
        )
    return routine


async def resolve_routine_by_identifier(
    db: AsyncSession,
    user_id: str,
    identifier: str,
) -> Routine:
    cleaned = identifier.strip()
    if not cleaned:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "ROUTINE_NOT_FOUND",
                "message": "Routine not found",
                "details": {},
            },
        )
    by_id = (
        await db.execute(
            select(Routine).where(Routine.user_id == user_id, Routine.id == cleaned)
        )
    ).scalar_one_or_none()
    if by_id is not None:
        return by_id

    lowered = cleaned.lower()
    by_slug = (
        await db.execute(
            select(Routine).where(
                Routine.user_id == user_id,
                func.lower(Routine.slug) == lowered,
            )
        )
    ).scalar_one_or_none()
    if by_slug is not None:
        return by_slug

    by_name = (
        await db.execute(
            select(Routine).where(
                Routine.user_id == user_id,
                func.lower(Routine.name) == lowered,
            )
        )
    ).scalar_one_or_none()
    if by_name is not None:
        return by_name

    raise HTTPException(
        status_code=status.HTTP_404_NOT_FOUND,
        detail={
            "code": "ROUTINE_NOT_FOUND",
            "message": f"Routine '{cleaned}' not found",
            "details": {},
        },
    )


async def list_routines(db: AsyncSession, user_id: str) -> RoutineListResponse:
    total = int(
        (
            await db.execute(
                select(func.count()).select_from(Routine).where(Routine.user_id == user_id)
            )
        ).scalar()
        or 0
    )
    rows = (
        (
            await db.execute(
                select(Routine)
                .where(Routine.user_id == user_id)
                .order_by(Routine.created_at.desc(), Routine.id.desc())
            )
        )
        .scalars()
        .all()
    )
    return RoutineListResponse(items=[to_routine_out(r) for r in rows], total=total)


async def get_routine(db: AsyncSession, user_id: str, routine_id: str) -> RoutineOut:
    routine = await _get_owned_routine(db, user_id, routine_id)
    return to_routine_out(routine)


async def create_routine(
    db: AsyncSession,
    user_id: str,
    req: RoutineCreate,
) -> RoutineOut:
    routine = Routine(
        user_id=user_id,
        name=req.name,
        slug=None,
        description=req.description,
        trigger_type=req.trigger_type,
        schedule_time=req.schedule_time,
        schedule_days=req.schedule_days,
        steps_json=[s.model_dump() for s in req.steps],
        is_enabled=req.is_enabled,
        is_preset=False,
    )
    db.add(routine)
    await db.flush()
    await record_audit_log(
        db,
        user_id,
        actor="user",
        action_type="create_routine",
        target_type="routine",
        target_id=routine.id,
        status="success",
        details={"name": routine.name, "trigger_type": routine.trigger_type},
        commit=False,
    )
    await db.commit()
    await db.refresh(routine)
    return to_routine_out(routine)


async def install_preset_routine(
    db: AsyncSession,
    user_id: str,
    slug: str,
) -> RoutineOut:
    preset = _PRESETS_BY_SLUG.get(slug.strip().lower())
    if preset is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "PRESET_NOT_FOUND",
                "message": f"Routine preset '{slug}' not found",
                "details": {},
            },
        )

    existing = (
        await db.execute(
            select(Routine).where(Routine.user_id == user_id, Routine.slug == preset.slug)
        )
    ).scalar_one_or_none()
    if existing is not None:
        return to_routine_out(existing)

    is_id = _is_indonesian((await get_or_create_preference(db, user_id)).language)
    preset = _localized_preset(preset, is_id)
    routine = Routine(
        user_id=user_id,
        name=preset.name,
        slug=preset.slug,
        description=preset.description,
        trigger_type=preset.trigger_type,
        schedule_time=preset.schedule_time,
        schedule_days=list(preset.schedule_days) if preset.schedule_days is not None else None,
        steps_json=[s.model_dump() for s in preset.steps],
        is_enabled=True,
        is_preset=True,
    )
    db.add(routine)
    await db.flush()
    await record_audit_log(
        db,
        user_id,
        actor="user",
        action_type="create_routine",
        target_type="routine",
        target_id=routine.id,
        status="success",
        details={"name": routine.name, "slug": routine.slug, "is_preset": True},
        commit=False,
    )
    await db.commit()
    await db.refresh(routine)
    return to_routine_out(routine)


async def update_routine(
    db: AsyncSession,
    user_id: str,
    routine_id: str,
    req: RoutineUpdate,
) -> RoutineOut:
    routine = await _get_owned_routine(db, user_id, routine_id)
    fields = req.model_fields_set

    new_trigger_type = (
        req.trigger_type
        if "trigger_type" in fields and req.trigger_type
        else routine.trigger_type
    )
    new_schedule_time = req.schedule_time if "schedule_time" in fields else routine.schedule_time
    if new_trigger_type == "schedule" and not new_schedule_time:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            detail={
                "code": "INVALID_SCHEDULE",
                "message": "schedule_time is required when trigger_type is 'schedule'",
                "details": {},
            },
        )

    if "name" in fields and req.name is not None:
        routine.name = req.name
    if "description" in fields:
        routine.description = req.description
    if "trigger_type" in fields and req.trigger_type is not None:
        routine.trigger_type = req.trigger_type
    if "schedule_time" in fields:
        routine.schedule_time = req.schedule_time
    if "schedule_days" in fields:
        routine.schedule_days = req.schedule_days
    if "steps" in fields and req.steps is not None:
        routine.steps_json = [s.model_dump() for s in req.steps]
    if "is_enabled" in fields and req.is_enabled is not None:
        routine.is_enabled = req.is_enabled

    await record_audit_log(
        db,
        user_id,
        actor="user",
        action_type="update_routine",
        target_type="routine",
        target_id=routine.id,
        status="success",
        details={"updated_fields": sorted(fields)},
        commit=False,
    )
    await db.commit()
    await db.refresh(routine)
    return to_routine_out(routine)


async def delete_routine(db: AsyncSession, user_id: str, routine_id: str) -> None:
    routine = await _get_owned_routine(db, user_id, routine_id)
    routine_name = routine.name
    await db.delete(routine)
    await record_audit_log(
        db,
        user_id,
        actor="user",
        action_type="delete_routine",
        target_type="routine",
        target_id=routine_id,
        status="success",
        details={"name": routine_name},
        commit=False,
    )
    await db.commit()


async def list_routine_runs(
    db: AsyncSession,
    user_id: str,
    routine_id: str,
    *,
    limit: int = 20,
) -> RoutineRunListResponse:
    await _get_owned_routine(db, user_id, routine_id)
    total = int(
        (
            await db.execute(
                select(func.count())
                .select_from(RoutineRun)
                .where(RoutineRun.routine_id == routine_id, RoutineRun.user_id == user_id)
            )
        ).scalar()
        or 0
    )
    rows = (
        (
            await db.execute(
                select(RoutineRun)
                .where(RoutineRun.routine_id == routine_id, RoutineRun.user_id == user_id)
                .order_by(RoutineRun.created_at.desc(), RoutineRun.id.desc())
                .limit(limit)
            )
        )
        .scalars()
        .all()
    )
    return RoutineRunListResponse(
        items=[to_routine_run_out(r) for r in rows],
        total=total,
    )


async def _run_single_step(
    db: AsyncSession,
    user_id: str,
    settings: Settings,
    step_type: RoutineStepType,
    cfg: dict[str, Any],
    *,
    dry_run: bool,
    is_id: bool,
    conversation_id: str | None,
    day_start_utc: datetime,
    day_end_utc: datetime,
    proposals: list[ActionProposalOut],
) -> RoutineRunStepResult:
    def say(en: str, indonesian: str) -> str:
        return indonesian if is_id else en

    try:
        if step_type == "summarize_tasks":
            limit = _safe_positive_int(cfg.get("limit"), default=10, maximum=100)
            overdue_only = bool(cfg.get("overdue_only", False))
            res = await list_tasks(
                db,
                user_id,
                overdue_only=overdue_only,
                limit=limit,
            )
            open_tasks = [t for t in res.items if t.status not in ("done", "archived")]
            top_titles = [t.title for t in open_tasks[:3]]
            if top_titles:
                titles = ", ".join(top_titles)
                summary = say(
                    f"{len(open_tasks)} open task(s) (total matched: {res.total}). Top: {titles}.",
                    f"{len(open_tasks)} tugas belum selesai. Teratas: {titles}.",
                )
            else:
                summary = say(
                    f"No open tasks found (total matched: {res.total}).",
                    "Tidak ada tugas yang belum selesai.",
                )
            return RoutineRunStepResult(
                step_type=step_type,
                status="completed",
                summary=summary,
                data={
                    "total": res.total,
                    "open_count": len(open_tasks),
                    "top_titles": top_titles,
                },
            )

        if step_type == "check_calendar":
            cal_res = await list_schedule(
                db,
                user_id,
                settings,
                time_min=day_start_utc,
                time_max=day_end_utc,
                max_results=50,
            )
            if cal_res.warning is not None:
                raise ValueError(cal_res.warning)
            if not cal_res.connected and not cal_res.items:
                return RoutineRunStepResult(
                    step_type=step_type,
                    status="skipped",
                    summary=say(
                        "Google Calendar is not connected.",
                        "Google Calendar belum terhubung.",
                    ),
                    data={"connected": False},
                )
            conflicts = detect_calendar_conflicts(cal_res.items)
            summary = say(
                f"{cal_res.total} calendar event(s) today, {len(conflicts)} conflict(s) detected.",
                f"{cal_res.total} acara hari ini, {len(conflicts)} bentrok.",
            )
            return RoutineRunStepResult(
                step_type=step_type,
                status="completed",
                summary=summary,
                data={
                    "connected": cal_res.connected,
                    "event_count": cal_res.total,
                    "conflict_count": len(conflicts),
                },
            )

        if step_type == "summarize_unread_emails":
            query = str(cfg.get("query") or "is:unread")
            max_results = _safe_positive_int(cfg.get("max_results"), default=5, maximum=20)
            mail_res = await summarize_gmail_messages(
                db,
                user_id,
                settings,
                query=query,
                max_results=max_results,
            )
            if not mail_res.connected:
                return RoutineRunStepResult(
                    step_type=step_type,
                    status="skipped",
                    summary=say("Gmail is not connected.", "Gmail belum terhubung."),
                    data={"connected": False},
                )
            summary = (
                mail_res.summary_text.strip()
                if mail_res.summary_text and mail_res.summary_text.strip()
                else say(
                    f"Summarized {mail_res.message_count} email(s).",
                    f"{mail_res.message_count} email diringkas.",
                )
            )
            return RoutineRunStepResult(
                step_type=step_type,
                status="completed",
                summary=summary,
                data={
                    "connected": True,
                    "message_count": mail_res.message_count,
                },
            )

        if step_type == "finance_check":
            days_val = (
                _safe_positive_int(cfg.get("days"), default=30, maximum=365)
                if cfg.get("days") is not None
                else None
            )
            fin_res = await get_finance_summary(db, user_id, days=days_val)
            over_budget_count = sum(1 for b in fin_res.budgets if b.is_over_budget)
            warning_count = sum(
                1 for b in fin_res.budgets if not b.is_over_budget and b.percent_used >= 80.0
            )
            summary = say(
                f"Expense: {fin_res.total_expense:.2f} {fin_res.currency}, "
                f"Net cashflow: {fin_res.net_cashflow:.2f} {fin_res.currency}, "
                f"Over-budget categories: {over_budget_count}, warnings: {warning_count}.",
                f"Pengeluaran: {fin_res.total_expense:.2f} {fin_res.currency}, "
                f"selisih: {fin_res.net_cashflow:.2f} {fin_res.currency}, "
                f"kategori melewati anggaran: {over_budget_count}, "
                f"hampir habis: {warning_count}.",
            )
            return RoutineRunStepResult(
                step_type=step_type,
                status="completed",
                summary=summary,
                data={
                    "currency": fin_res.currency,
                    "total_income": fin_res.total_income,
                    "total_expense": fin_res.total_expense,
                    "net_cashflow": fin_res.net_cashflow,
                    "over_budget_count": over_budget_count,
                    "warning_count": warning_count,
                },
            )

        if step_type == "daily_briefing":
            briefing = await get_or_generate_today_briefing(db, user_id, settings)
            return RoutineRunStepResult(
                step_type=step_type,
                status="completed",
                summary=briefing.summary_text,
                data={
                    "briefing_date": briefing.briefing_date,
                    "highlights_count": len(briefing.highlights),
                    "generated_by": briefing.generated_by,
                },
            )

        if step_type == "propose_task":
            fallback = say("Routine follow-up task", "Tugas lanjutan rutinitas")
            title = str(cfg.get("title") or "").strip() or fallback
            priority = str(cfg.get("priority") or "medium")
            auto_execute = cfg.get("auto_execute") is True

            if dry_run:
                return RoutineRunStepResult(
                    step_type=step_type,
                    status="completed",
                    summary=say(
                        f"[Dry run] Would propose task: {title}",
                        f"[Uji coba] Akan mengusulkan tugas: {title}",
                    ),
                    data={
                        "dry_run": True,
                        "title": title,
                        "priority": priority,
                        "auto_execute": auto_execute,
                    },
                )

            payload: dict[str, Any] = {"title": title, "priority": priority}
            if cfg.get("description") is not None:
                payload["description"] = str(cfg["description"])
            if cfg.get("project_tag") is not None:
                payload["project_tag"] = str(cfg["project_tag"])

            proposal = await propose_or_execute_action(
                db,
                user_id,
                action_type="create_task",
                payload=payload,
                conversation_id=conversation_id,
                actor="assistant",
                require_approval=not auto_execute,
            )
            proposals.append(proposal)
            is_done = proposal.status == "executed"
            return RoutineRunStepResult(
                step_type=step_type,
                status="completed",
                summary=say(
                    f"{'Executed' if is_done else 'Proposed'} task: {title}",
                    f"Tugas {'dibuat' if is_done else 'diusulkan'}: {title}",
                ),
                data={
                    "proposal_id": proposal.id,
                    "proposal_status": proposal.status,
                    "title": title,
                },
            )

        if step_type == "propose_reminder":
            fallback = say("Routine reminder", "Pengingat rutinitas")
            title = str(cfg.get("title") or "").strip() or fallback
            in_minutes = _safe_positive_int(
                cfg.get("in_minutes"),
                default=60,
                minimum=1,
                maximum=525600,
            )
            auto_execute = cfg.get("auto_execute") is True
            remind_at = (utcnow() + timedelta(minutes=in_minutes)).isoformat()

            if dry_run:
                return RoutineRunStepResult(
                    step_type=step_type,
                    status="completed",
                    summary=say(
                        f"[Dry run] Would propose reminder: {title}",
                        f"[Uji coba] Akan mengusulkan pengingat: {title}",
                    ),
                    data={
                        "dry_run": True,
                        "title": title,
                        "remind_at": remind_at,
                        "auto_execute": auto_execute,
                    },
                )

            proposal = await propose_or_execute_action(
                db,
                user_id,
                action_type="create_reminder",
                payload={"title": title, "remind_at": remind_at},
                conversation_id=conversation_id,
                actor="assistant",
                require_approval=not auto_execute,
            )
            proposals.append(proposal)
            is_done = proposal.status == "executed"
            return RoutineRunStepResult(
                step_type=step_type,
                status="completed",
                summary=say(
                    f"{'Executed' if is_done else 'Proposed'} reminder: {title}",
                    f"Pengingat {'dibuat' if is_done else 'diusulkan'}: {title}",
                ),
                data={
                    "proposal_id": proposal.id,
                    "proposal_status": proposal.status,
                    "title": title,
                    "remind_at": remind_at,
                },
            )

        return RoutineRunStepResult(
            step_type=step_type,
            status="failed",
            summary=f"Unsupported step type: {step_type}",
            data={},
        )
    except Exception as exc:
        return RoutineRunStepResult(
            step_type=step_type,
            status="failed",
            summary=say(f"Step failed: {exc}", f"Langkah gagal: {exc}"),
            data={"error": str(exc)},
        )


async def execute_routine(
    db: AsyncSession,
    user_id: str,
    routine_id: str,
    settings: Settings,
    *,
    dry_run: bool = False,
    conversation_id: str | None = None,
    triggered_by: str = "manual",
    run_at_utc: datetime | None = None,
) -> RoutineRunOut:
    routine = await _get_owned_routine(db, user_id, routine_id)
    if not routine.is_enabled:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "ROUTINE_DISABLED",
                "message": "Routine is disabled. Enable it before running.",
                "details": {},
            },
        )

    if conversation_id is not None:
        conv = (
            await db.execute(
                select(Conversation).where(
                    Conversation.id == conversation_id,
                    Conversation.user_id == user_id,
                )
            )
        ).scalar_one_or_none()
        if conv is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={
                    "code": "CONVERSATION_NOT_FOUND",
                    "message": "Conversation not found",
                    "details": {},
                },
            )

    effective_now = ensure_utc(run_at_utc) or utcnow()
    pref = await get_or_create_preference(db, user_id)
    is_id = _is_indonesian(pref.language)
    zone, _ = resolve_timezone(pref.timezone)
    now_local = effective_now.astimezone(zone)
    local_day_start = now_local.replace(hour=0, minute=0, second=0, microsecond=0)
    day_start_utc = local_day_start.astimezone(UTC)
    day_end_utc = (local_day_start + timedelta(days=1)).astimezone(UTC)

    step_results: list[RoutineRunStepResult] = []
    proposals: list[ActionProposalOut] = []

    raw_steps = list(routine.steps_json or [])
    for raw_step in raw_steps:
        step = RoutineStep.model_validate(raw_step)
        result = await _run_single_step(
            db,
            user_id,
            settings,
            step.step_type,
            step.config,
            dry_run=dry_run,
            is_id=is_id,
            conversation_id=conversation_id,
            day_start_utc=day_start_utc,
            day_end_utc=day_end_utc,
            proposals=proposals,
        )
        step_results.append(result)

    if step_results and all(r.status == "failed" for r in step_results):
        run_status: RoutineRunStatus = "failed"
    elif any(r.status == "failed" for r in step_results):
        run_status = "partial"
    else:
        run_status = "completed"

    # The Indonesian lines name their subject; the English ones carry the type of the step.
    summary_lines = [r.summary if is_id else f"{r.step_type}: {r.summary}" for r in step_results]
    no_steps = (
        "Rutinitas ini tidak punya langkah." if is_id else "Routine completed with no steps."
    )
    summary_text = "\n".join(summary_lines) if summary_lines else no_steps

    if dry_run:
        return RoutineRunOut(
            id="dry-run",
            routine_id=routine.id,
            status=run_status,
            summary_text=summary_text,
            step_results=step_results,
            proposals_created=0,
            proposals=[],
            triggered_by=triggered_by,
            created_at=effective_now,
        )

    run_row = RoutineRun(
        routine_id=routine.id,
        user_id=user_id,
        status=run_status,
        summary_text=summary_text,
        step_results_json=[r.model_dump(mode="json") for r in step_results],
        proposals_created=len(proposals),
        triggered_by=triggered_by,
        created_at=effective_now,
    )
    db.add(run_row)
    await db.flush()

    routine.last_run_at = effective_now
    await record_audit_log(
        db,
        user_id,
        actor="assistant" if triggered_by == "assistant" else "user",
        action_type="run_routine",
        target_type="routine",
        target_id=routine.id,
        status=run_status,
        details={
            "run_id": run_row.id,
            "proposals_created": len(proposals),
            "triggered_by": triggered_by,
        },
        commit=False,
    )
    await db.commit()
    await db.refresh(run_row)
    return to_routine_run_out(run_row, proposals=proposals)
