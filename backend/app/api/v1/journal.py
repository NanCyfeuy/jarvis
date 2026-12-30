from datetime import date

from fastapi import APIRouter, Query, status

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.journal import Day, JournalDay, JournalMonth, JournalUpdate
from app.services import journal

router = APIRouter(prefix="/journal", tags=["journal"])


@router.get("", response_model=JournalMonth)
async def get_journal(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    month: str | None = Query(default=None, pattern=r"^20\d{2}-(0[1-9]|1[0-2])$"),
) -> JournalMonth:
    first = date.fromisoformat(f"{month}-01") if month else None
    return await journal.get_month(db, current_user.id, first)


@router.get("/{day}", response_model=JournalDay)
async def get_journal_day(day: Day, current_user: CurrentUserDep, db: DbSessionDep) -> JournalDay:
    return await journal.get_day(db, current_user.id, day)


@router.patch("/{day}", response_model=JournalDay)
async def patch_journal_day(
    day: Day, req: JournalUpdate, current_user: CurrentUserDep, db: DbSessionDep
) -> JournalDay:
    await journal.write_day(db, current_user.id, day, req)
    return await journal.get_day(db, current_user.id, day)


@router.delete("/{day}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_journal_day(day: Day, current_user: CurrentUserDep, db: DbSessionDep) -> None:
    await journal.delete_day(db, current_user.id, day)
