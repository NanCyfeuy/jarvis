from fastapi import APIRouter, Depends

from app.api.v1.achievements import router as achievements_router
from app.api.v1.actions import router as actions_router
from app.api.v1.audit_logs import router as audit_logs_router
from app.api.v1.auth import router as auth_router
from app.api.v1.backup import router as backup_router
from app.api.v1.briefings import router as briefings_router
from app.api.v1.calendar import router as calendar_router
from app.api.v1.cards import router as cards_router
from app.api.v1.classes import router as classes_router
from app.api.v1.classes import semesters_router
from app.api.v1.conversations import router as conversations_router
from app.api.v1.dashboard import router as dashboard_router
from app.api.v1.debts import router as debts_router
from app.api.v1.drive import router as drive_router
from app.api.v1.events import router as events_router
from app.api.v1.finance import router as finance_router
from app.api.v1.focus import router as focus_router
from app.api.v1.gmail import router as gmail_router
from app.api.v1.grades import router as grades_router
from app.api.v1.habits import router as habits_router
from app.api.v1.health_log import router as health_log_router
from app.api.v1.integrations import router as integrations_router
from app.api.v1.journal import router as journal_router
from app.api.v1.llm_configs import router as llm_configs_router
from app.api.v1.memories import router as memories_router
from app.api.v1.notes import router as notes_router
from app.api.v1.notion import router as notion_router
from app.api.v1.preferences import router as preferences_router
from app.api.v1.reminders import router as reminders_router
from app.api.v1.routines import router as routines_router
from app.api.v1.search import router as search_router
from app.api.v1.statistics import router as statistics_router
from app.api.v1.subscriptions import router as subscriptions_router
from app.api.v1.tasks import router as tasks_router
from app.api.v1.vision import router as vision_router
from app.api.v1.weekly_summary import router as weekly_summary_router
from app.api.v1.workouts import router as workouts_router
from app.core.input_guard import reject_unstorable_text

api_v1_router = APIRouter(
    prefix="/api/v1", tags=["v1"], dependencies=[Depends(reject_unstorable_text)]
)


@api_v1_router.get("/info")
async def api_info() -> dict[str, str]:
    return {
        "api": "v1",
        "service": "jarvis-backend",
    }


api_v1_router.include_router(auth_router)
api_v1_router.include_router(llm_configs_router)
api_v1_router.include_router(tasks_router)
api_v1_router.include_router(reminders_router)
api_v1_router.include_router(habits_router)
api_v1_router.include_router(classes_router)
api_v1_router.include_router(events_router)
api_v1_router.include_router(semesters_router)
api_v1_router.include_router(notes_router)
api_v1_router.include_router(debts_router)
api_v1_router.include_router(subscriptions_router)
api_v1_router.include_router(journal_router)
api_v1_router.include_router(health_log_router)
api_v1_router.include_router(cards_router)
api_v1_router.include_router(achievements_router)
api_v1_router.include_router(statistics_router)
api_v1_router.include_router(search_router)
api_v1_router.include_router(workouts_router)
api_v1_router.include_router(focus_router)
api_v1_router.include_router(grades_router)
api_v1_router.include_router(weekly_summary_router)
api_v1_router.include_router(memories_router)
api_v1_router.include_router(preferences_router)
api_v1_router.include_router(dashboard_router)
api_v1_router.include_router(briefings_router)
api_v1_router.include_router(actions_router)
api_v1_router.include_router(audit_logs_router)
api_v1_router.include_router(conversations_router)
api_v1_router.include_router(integrations_router)
api_v1_router.include_router(calendar_router)
api_v1_router.include_router(gmail_router)
api_v1_router.include_router(drive_router)
api_v1_router.include_router(notion_router)
api_v1_router.include_router(finance_router)
api_v1_router.include_router(vision_router)
api_v1_router.include_router(routines_router)
api_v1_router.include_router(backup_router)
