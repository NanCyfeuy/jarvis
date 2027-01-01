from app.core.database import Base
from app.models.achievement import EarnedBadge, OwnGoal
from app.models.autonomy import ActionProposal, AuditLog
from app.models.base import TimestampMixin, generate_uuid, utcnow
from app.models.briefing import DailyBriefing
from app.models.card import Card, CardDeck, CardSettings
from app.models.class_schedule import Semester, WeeklyClass
from app.models.conversation import Conversation, Message, MessageImage
from app.models.debt import Bill, Debt, DebtPayment
from app.models.event import DeletedEvent, Event
from app.models.finance import (
    FinanceBudget,
    FinanceCategory,
    FinanceGoal,
    FinanceRecurringTransaction,
    FinanceTransaction,
    FinanceTransfer,
    FinanceWallet,
)
from app.models.focus import FocusSession, FocusSettings
from app.models.grade import CourseGrade, EarlierSemester, GradeSettings
from app.models.habit import Habit, HabitCheck
from app.models.health import HealthSettings, SleepEntry, WaterDay, WeightEntry
from app.models.integration import IntegrationConnection
from app.models.journal import JournalEntry
from app.models.memory import Memory
from app.models.note import Note, NotePhoto
from app.models.productivity import Reminder, Task
from app.models.routine import Routine, RoutineRun
from app.models.user import LLMConfig, RefreshToken, User, UserPreference
from app.models.workout import (
    Exercise,
    Workout,
    WorkoutEntry,
    WorkoutExercise,
    WorkoutSession,
)

__all__ = [
    "ActionProposal",
    "AuditLog",
    "Base",
    "Bill",
    "Card",
    "CardDeck",
    "CardSettings",
    "Conversation",
    "CourseGrade",
    "DailyBriefing",
    "Debt",
    "DebtPayment",
    "DeletedEvent",
    "EarlierSemester",
    "EarnedBadge",
    "Event",
    "Exercise",
    "FinanceBudget",
    "FinanceCategory",
    "FinanceGoal",
    "FinanceRecurringTransaction",
    "FinanceTransaction",
    "FinanceTransfer",
    "FinanceWallet",
    "FocusSession",
    "FocusSettings",
    "GradeSettings",
    "Habit",
    "HabitCheck",
    "IntegrationConnection",
    "LLMConfig",
    "JournalEntry",
    "HealthSettings",
    "SleepEntry",
    "WaterDay",
    "WeightEntry",
    "Memory",
    "Message",
    "MessageImage",
    "Note",
    "NotePhoto",
    "OwnGoal",
    "RefreshToken",
    "Reminder",
    "Routine",
    "RoutineRun",
    "Semester",
    "Task",
    "TimestampMixin",
    "User",
    "UserPreference",
    "WeeklyClass",
    "Workout",
    "WorkoutEntry",
    "WorkoutExercise",
    "WorkoutSession",
    "generate_uuid",
    "utcnow",
]
