import asyncio
import logging
import re
from datetime import UTC, datetime
from typing import Any

from sqlalchemy import or_, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.models.base import utcnow
from app.models.routine import Routine
from app.schemas.routine import RoutineRunOut
from app.services.briefing import is_quiet_hours_active
from app.services.common import ensure_utc, resolve_timezone
from app.services.finance_recurring import run_due_recurring_transactions
from app.services.preference import get_or_create_preference
from app.services.routine import execute_routine

logger = logging.getLogger(__name__)

_HHMM_RE = re.compile(r"^([01]\d|2[0-3]):[0-5]\d$")


def _compute_scheduled_start_utc(
    routine: Routine,
    *,
    now_utc: datetime,
    user_timezone: str,
    quiet_hours: dict[str, Any] | None = None,
    window_minutes: int = 15,
) -> datetime | None:
    if not routine.is_enabled or routine.trigger_type != "schedule":
        return None
    if not isinstance(routine.schedule_time, str) or not _HHMM_RE.fullmatch(
        routine.schedule_time
    ):
        return None

    now_utc_aware = ensure_utc(now_utc)
    if now_utc_aware is None:
        return None

    zone, _ = resolve_timezone(user_timezone)
    now_local = now_utc_aware.astimezone(zone)

    if is_quiet_hours_active(quiet_hours, now_local):
        return None

    if routine.schedule_days and now_local.weekday() not in routine.schedule_days:
        return None

    sched_hour = int(routine.schedule_time[:2])
    sched_min = int(routine.schedule_time[3:5])
    scheduled_local = now_local.replace(
        hour=sched_hour,
        minute=sched_min,
        second=0,
        microsecond=0,
    )

    delta_sec = (now_local - scheduled_local).total_seconds()
    if not (0 <= delta_sec < window_minutes * 60):
        return None

    scheduled_start_utc = scheduled_local.astimezone(UTC)
    if routine.last_run_at is not None:
        last_run_utc = ensure_utc(routine.last_run_at)
        if last_run_utc is not None and last_run_utc >= scheduled_start_utc:
            return None

    return scheduled_start_utc


def is_routine_due(
    routine: Routine,
    *,
    now_utc: datetime,
    user_timezone: str,
    quiet_hours: dict[str, Any] | None = None,
    window_minutes: int = 15,
) -> bool:
    return (
        _compute_scheduled_start_utc(
            routine,
            now_utc=now_utc,
            user_timezone=user_timezone,
            quiet_hours=quiet_hours,
            window_minutes=window_minutes,
        )
        is not None
    )


async def run_due_scheduled_routines(
    db: AsyncSession,
    settings: Settings,
    *,
    now_utc: datetime | None = None,
    user_id: str | None = None,
    window_minutes: int = 15,
) -> list[RoutineRunOut]:
    effective_now = ensure_utc(now_utc) or utcnow()

    stmt = select(Routine).where(
        Routine.is_enabled.is_(True),
        Routine.trigger_type == "schedule",
    )
    if user_id is not None:
        stmt = stmt.where(Routine.user_id == user_id)

    routines = (await db.execute(stmt)).scalars().all()
    prefs_by_user: dict[str, tuple[str, dict[str, Any] | None]] = {}
    due_targets: list[tuple[str, str, datetime]] = []

    for routine in routines:
        pref_data = prefs_by_user.get(routine.user_id)
        if pref_data is None:
            pref = await get_or_create_preference(db, routine.user_id)
            pref_data = (pref.timezone, pref.quiet_hours_json)
            prefs_by_user[routine.user_id] = pref_data

        user_tz, quiet_hours = pref_data
        scheduled_start_utc = _compute_scheduled_start_utc(
            routine,
            now_utc=effective_now,
            user_timezone=user_tz,
            quiet_hours=quiet_hours,
            window_minutes=window_minutes,
        )
        if scheduled_start_utc is not None:
            due_targets.append((routine.id, routine.user_id, scheduled_start_utc))

    executed: list[RoutineRunOut] = []
    for routine_id, routine_user_id, scheduled_start_utc in due_targets:
        try:
            claim_stmt = (
                update(Routine)
                .where(
                    Routine.id == routine_id,
                    Routine.user_id == routine_user_id,
                    Routine.is_enabled.is_(True),
                    or_(
                        Routine.last_run_at.is_(None),
                        Routine.last_run_at < scheduled_start_utc,
                    ),
                )
                .values(last_run_at=effective_now)
            )
            claim_res = await db.execute(claim_stmt)
            await db.commit()
            if (claim_res.rowcount or 0) != 1:
                continue

            run_out = await execute_routine(
                db,
                routine_user_id,
                routine_id,
                settings,
                dry_run=False,
                triggered_by="schedule",
                run_at_utc=effective_now,
            )
            executed.append(run_out)
        except Exception:
            await db.rollback()
            logger.warning(
                "Failed to execute scheduled routine %s for user %s",
                routine_id,
                routine_user_id,
                exc_info=True,
            )

    return executed


async def routine_scheduler_loop(
    session_factory: Any,
    settings: Settings,
    stop_event: asyncio.Event,
    *,
    tick_lock: asyncio.Lock | None = None,
) -> None:
    poll_seconds = max(5, settings.jarvis_routine_scheduler_poll_seconds)
    lock = tick_lock or asyncio.Lock()
    while not stop_event.is_set():
        if lock.locked():
            logger.debug("Skipping routine scheduler tick: previous tick is still running")
        else:
            async with lock:
                try:
                    async with session_factory() as db:
                        await run_due_scheduled_routines(db, settings)
                except Exception:
                    logger.warning("Routine scheduler tick failed", exc_info=True)
                try:
                    async with session_factory() as db:
                        await run_due_recurring_transactions(db)
                except Exception:
                    logger.warning("Recurring finance scheduler tick failed", exc_info=True)

        try:
            await asyncio.wait_for(stop_event.wait(), timeout=poll_seconds)
        except TimeoutError:
            pass
