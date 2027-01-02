from typing import Any

from sqlalchemy import and_, case, func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.card import Card, CardDeck
from app.models.class_schedule import Semester
from app.models.debt import Debt
from app.models.event import Event
from app.models.finance import FinanceRecurringTransaction, FinanceTransaction, FinanceWallet
from app.models.grade import CourseGrade
from app.models.habit import Habit
from app.models.journal import JournalEntry
from app.models.productivity import Task
from app.schemas.card import CardOut
from app.schemas.journal import JournalHit
from app.schemas.search import (
    CardHit,
    GradeHit,
    HabitHit,
    SearchGroup,
    SearchResponse,
    TransactionHit,
)
from app.schemas.task import TaskOut
from app.services.card import get_overview
from app.services.class_schedule import list_classes
from app.services.debt import debts_out
from app.services.events import event_out, is_linked
from app.services.finance import to_transaction_out
from app.services.health import search_health
from app.services.note import list_notes
from app.services.subscription import subscriptions_out
from app.services.text_search import excerpt, holds_words, split_words, text_holds


async def _find(
    db: AsyncSession, model: Any, user_id: str, found: Any, order: list[Any], limit: int
) -> tuple[list[Any], int]:
    conditions = (model.user_id == user_id, found)
    total = await db.scalar(select(func.count()).select_from(model).where(*conditions))
    query = select(model).where(*conditions).order_by(*order, model.id).limit(limit)
    return list((await db.execute(query)).scalars().all()), total or 0


async def _find_grades(db: AsyncSession, user_id: str, words: list[str]) -> list[GradeHit]:
    """Grades by their course, semester or letter, those of the latest semester first."""
    rows = await db.execute(
        select(CourseGrade, Semester)
        .outerjoin(Semester, Semester.id == CourseGrade.semester_id)
        .where(CourseGrade.user_id == user_id)
        .order_by(CourseGrade.course, CourseGrade.id)
    )
    found = [
        (grade, semester)
        for grade, semester in rows
        # A letter counts as a whole: an "a" is in many words, but it is not the "A-".
        if text_holds(
            [word for word in words if word != (grade.letter or "").lower()],
            grade.course,
            semester.name if semester else None,
        )
    ]
    found.sort(key=lambda row: row[1].start_day.toordinal() if row[1] else 0, reverse=True)
    return [
        GradeHit(
            id=grade.id,
            course=grade.course,
            semester=semester.name if semester else None,
            letter=grade.letter,
        )
        for grade, semester in found
    ]


async def _find_cards(
    db: AsyncSession, user_id: str, words: list[str], limit: int
) -> SearchGroup[CardHit]:
    """Cards by their question and answer, those with the words in the question first."""
    conditions = (CardDeck.user_id == user_id, holds_words(words, Card.question, Card.answer))
    total = await db.scalar(select(func.count(Card.id)).join(CardDeck).where(*conditions))
    rows = await db.execute(
        select(Card, CardDeck.name)
        .join(CardDeck)
        .where(*conditions)
        .order_by(
            case((holds_words(words, Card.question), 0), else_=1),
            Card.created_at.desc(),
            Card.id,
        )
        .limit(limit)
    )
    return SearchGroup(
        items=[
            CardHit(
                **CardOut.model_validate(card).model_dump(),
                deck=deck,
                preview=excerpt(card.answer, words),
            )
            for card, deck in rows
        ],
        total=total or 0,
    )


async def search_everything(
    db: AsyncSession, user_id: str, q: str, *, limit: int = 20
) -> SearchResponse:
    """Everything of the user that holds each word of a query, at most limit of a kind."""
    words = split_words(q)
    if not words:
        return SearchResponse.model_validate(
            {kind: {"items": [], "total": 0} for kind in SearchResponse.model_fields}
        )
    tasks, task_total = await _find(
        db,
        Task,
        user_id,
        holds_words(words, Task.title, Task.description, Task.project_tag),
        [
            case((Task.status.in_(["done", "archived"]), 1), else_=0),
            case((holds_words(words, Task.title), 0), else_=1),
            Task.updated_at.desc(),
        ],
        limit,
    )
    transactions, transaction_total = await _find(
        db,
        FinanceTransaction,
        user_id,
        holds_words(words, FinanceTransaction.description, FinanceTransaction.notes),
        [FinanceTransaction.occurred_at.desc()],
        limit,
    )
    wallets = await db.execute(
        select(FinanceWallet.id, FinanceWallet.name).where(FinanceWallet.user_id == user_id)
    )
    wallet_names: dict[str, str] = {row.id: row.name for row in wallets}
    habits, habit_total = await _find(
        db, Habit, user_id, holds_words(words, Habit.name), [Habit.created_at], limit
    )
    notes = await list_notes(db, user_id, q=q, limit=limit)
    events, event_total = await _find(
        db,
        Event,
        user_id,
        holds_words(words, Event.title, Event.place, Event.note),
        [Event.day.desc()],
        limit,
    )
    linked = await is_linked(db, user_id)
    # A few dozen at most. The week order of the list stays, the latest term comes first.
    schedule = await list_classes(db, user_id)
    classes = sorted(
        (c for c in schedule.items if text_holds(words, c.course, c.place, c.note)),
        key=lambda c: c.until.toordinal() if c.until else float("inf"),
        reverse=True,
    )
    grades = await _find_grades(db, user_id, words)
    debts, debt_total = await _find(
        db,
        Debt,
        user_id,
        holds_words(words, Debt.person, Debt.note),
        [Debt.occurred_on.desc()],
        limit,
    )
    subscriptions, subscription_total = await _find(
        db,
        FinanceRecurringTransaction,
        user_id,
        and_(
            FinanceRecurringTransaction.is_subscription.is_(True),
            holds_words(words, FinanceRecurringTransaction.description),
        ),
        [FinanceRecurringTransaction.is_active.desc(), FinanceRecurringTransaction.next_due_date],
        limit,
    )
    entries, entry_total = await _find(
        db,
        JournalEntry,
        user_id,
        holds_words(words, JournalEntry.text),
        [JournalEntry.day.desc()],
        limit,
    )
    health = await search_health(db, user_id, words)
    overview = await get_overview(db, user_id)
    decks = [deck for deck in overview.items if text_holds(words, deck.name, deck.course)]
    return SearchResponse(
        tasks=SearchGroup(items=[TaskOut.model_validate(t) for t in tasks], total=task_total),
        notes=SearchGroup(items=notes.items, total=notes.total),
        events=SearchGroup(
            items=[event_out(event, linked=linked) for event in events], total=event_total
        ),
        classes=SearchGroup(items=classes[:limit], total=len(classes)),
        grades=SearchGroup(items=grades[:limit], total=len(grades)),
        transactions=SearchGroup(
            items=[
                TransactionHit(
                    **to_transaction_out(t).model_dump(),
                    wallet_name=wallet_names.get(t.wallet_id, ""),
                )
                for t in transactions
            ],
            total=transaction_total,
        ),
        habits=SearchGroup(
            items=[
                HabitHit(
                    id=h.id, name=h.name, icon=h.icon, color=h.color, weekdays=h.weekdays
                )
                for h in habits
            ],
            total=habit_total,
        ),
        debts=SearchGroup(items=await debts_out(db, debts), total=debt_total),
        subscriptions=SearchGroup(
            items=await subscriptions_out(db, user_id, subscriptions), total=subscription_total
        ),
        journal=SearchGroup(
            items=[
                JournalHit(day=row.day, mood=row.mood, excerpt=excerpt(row.text, words))
                for row in entries
            ],
            total=entry_total,
        ),
        health=SearchGroup(items=health[:limit], total=len(health)),
        decks=SearchGroup(items=decks[:limit], total=len(decks)),
        cards=await _find_cards(db, user_id, words, limit),
    )
