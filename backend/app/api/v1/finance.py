from datetime import datetime

from fastapi import APIRouter, Query, status

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.finance import (
    BudgetListResponse,
    BudgetOut,
    BudgetUpsert,
    FinanceSummaryResponse,
    GoalStatus,
    SavingsGoalCreate,
    SavingsGoalListResponse,
    SavingsGoalOut,
    SavingsGoalUpdate,
    TransactionCreate,
    TransactionListResponse,
    TransactionOut,
    TransactionType,
    TransactionUpdate,
)
from app.services.finance import (
    create_savings_goal,
    create_transaction,
    delete_budget,
    delete_savings_goal,
    delete_transaction,
    get_finance_summary,
    list_budgets,
    list_savings_goals,
    list_transactions,
    update_savings_goal,
    update_transaction,
    upsert_budget,
)

router = APIRouter(prefix="/finance", tags=["finance"])


@router.post("/transactions", response_model=TransactionOut, status_code=status.HTTP_201_CREATED)
async def post_transaction(
    req: TransactionCreate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> TransactionOut:
    return await create_transaction(db, current_user.id, req)


@router.get("/transactions", response_model=TransactionListResponse)
async def get_transactions(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    tx_type: TransactionType | None = None,
    category: str | None = None,
    month: str | None = None,
    start_date: datetime | None = None,
    end_date: datetime | None = None,
    limit: int = Query(default=100, ge=1, le=500),
) -> TransactionListResponse:
    return await list_transactions(
        db,
        current_user.id,
        tx_type=tx_type,
        category=category,
        month=month,
        start_date=start_date,
        end_date=end_date,
        limit=limit,
    )


@router.patch("/transactions/{transaction_id}", response_model=TransactionOut)
async def patch_transaction(
    transaction_id: str,
    req: TransactionUpdate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> TransactionOut:
    return await update_transaction(db, current_user.id, transaction_id, req)


@router.delete("/transactions/{transaction_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_transaction_by_id(
    transaction_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> None:
    await delete_transaction(db, current_user.id, transaction_id)


@router.put("/budgets", response_model=BudgetOut)
async def put_budget(
    req: BudgetUpsert,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> BudgetOut:
    return await upsert_budget(db, current_user.id, req)


@router.get("/budgets", response_model=BudgetListResponse)
async def get_budgets(
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> BudgetListResponse:
    return await list_budgets(db, current_user.id)


@router.delete("/budgets/{budget_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_budget_by_id(
    budget_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> None:
    await delete_budget(db, current_user.id, budget_id)


@router.post("/goals", response_model=SavingsGoalOut, status_code=status.HTTP_201_CREATED)
async def post_goal(
    req: SavingsGoalCreate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> SavingsGoalOut:
    return await create_savings_goal(db, current_user.id, req)


@router.get("/goals", response_model=SavingsGoalListResponse)
async def get_goals(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    status: GoalStatus | None = None,
) -> SavingsGoalListResponse:
    return await list_savings_goals(db, current_user.id, status_filter=status)


@router.patch("/goals/{goal_id}", response_model=SavingsGoalOut)
async def patch_goal(
    goal_id: str,
    req: SavingsGoalUpdate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> SavingsGoalOut:
    return await update_savings_goal(db, current_user.id, goal_id, req)


@router.delete("/goals/{goal_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_goal_by_id(
    goal_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> None:
    await delete_savings_goal(db, current_user.id, goal_id)


@router.get("/summary", response_model=FinanceSummaryResponse)
async def get_summary(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    month: str | None = None,
    days: int | None = Query(default=None, ge=1, le=365),
) -> FinanceSummaryResponse:
    return await get_finance_summary(db, current_user.id, month=month, days=days)
