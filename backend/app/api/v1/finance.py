from datetime import datetime

from fastapi import APIRouter, Query, Response, status

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.finance import (
    BudgetListResponse,
    BudgetOut,
    BudgetUpsert,
    CategoryCreate,
    CategoryFilterKind,
    CategoryListResponse,
    CategoryOut,
    CategoryUpdate,
    FinanceCalendarResponse,
    FinanceStatsResponse,
    FinanceSummaryResponse,
    GoalStatus,
    RecurringCreate,
    RecurringListResponse,
    RecurringOut,
    RecurringRunResponse,
    RecurringUpdate,
    SavingsGoalCreate,
    SavingsGoalListResponse,
    SavingsGoalOut,
    SavingsGoalUpdate,
    StatsBucketParam,
    TransactionCreate,
    TransactionListResponse,
    TransactionOut,
    TransactionType,
    TransactionUpdate,
    TransferCreate,
    TransferListResponse,
    TransferOut,
    TransferUpdate,
    WalletCreate,
    WalletListResponse,
    WalletOrderUpdate,
    WalletOut,
    WalletUpdate,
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
from app.services.finance_categories import (
    create_category,
    delete_category,
    list_categories,
    update_category,
)
from app.services.finance_recurring import (
    create_recurring_transaction,
    delete_recurring_transaction,
    export_finance_csv,
    list_recurring_transactions,
    run_due_recurring_transactions,
    update_recurring_transaction,
)
from app.services.finance_stats import (
    get_finance_calendar,
    get_finance_stats,
)
from app.services.finance_wallets import (
    create_transfer,
    create_wallet,
    delete_transfer,
    delete_wallet,
    list_transfers,
    list_wallets,
    reorder_wallets,
    update_transfer,
    update_wallet,
)

router = APIRouter(prefix="/finance", tags=["finance"])


@router.get("/wallets", response_model=WalletListResponse)
async def get_wallets(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    include_archived: bool = False,
) -> WalletListResponse:
    return await list_wallets(db, current_user.id, include_archived=include_archived)


@router.post("/wallets", response_model=WalletOut, status_code=status.HTTP_201_CREATED)
async def post_wallet(
    req: WalletCreate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> WalletOut:
    return await create_wallet(db, current_user.id, req)


@router.put("/wallets/order", response_model=WalletListResponse)
async def put_wallets_order(
    req: WalletOrderUpdate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> WalletListResponse:
    return await reorder_wallets(db, current_user.id, req)


@router.patch("/wallets/{wallet_id}", response_model=WalletOut)
async def patch_wallet(
    wallet_id: str,
    req: WalletUpdate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> WalletOut:
    return await update_wallet(db, current_user.id, wallet_id, req)


@router.delete("/wallets/{wallet_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_wallet_by_id(
    wallet_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> None:
    await delete_wallet(db, current_user.id, wallet_id)


@router.get("/transfers", response_model=TransferListResponse)
async def get_transfers(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    wallet_id: str | None = None,
    month: str | None = None,
    limit: int = Query(default=100, ge=1, le=500),
    offset: int = Query(default=0, ge=0, le=1_000_000_000),
) -> TransferListResponse:
    return await list_transfers(
        db,
        current_user.id,
        wallet_id=wallet_id,
        month=month,
        limit=limit,
        offset=offset,
    )


@router.post("/transfers", response_model=TransferOut, status_code=status.HTTP_201_CREATED)
async def post_transfer(
    req: TransferCreate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> TransferOut:
    return await create_transfer(db, current_user.id, req)


@router.patch("/transfers/{transfer_id}", response_model=TransferOut)
async def patch_transfer(
    transfer_id: str,
    req: TransferUpdate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> TransferOut:
    return await update_transfer(db, current_user.id, transfer_id, req)


@router.delete("/transfers/{transfer_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_transfer_by_id(
    transfer_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> None:
    await delete_transfer(db, current_user.id, transfer_id)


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
    wallet_id: str | None = None,
    month: str | None = None,
    start_date: datetime | None = None,
    end_date: datetime | None = None,
    q: str | None = None,
    limit: int = Query(default=100, ge=1, le=500),
    offset: int = Query(default=0, ge=0, le=1_000_000_000),
) -> TransactionListResponse:
    return await list_transactions(
        db,
        current_user.id,
        tx_type=tx_type,
        category=category,
        wallet_id=wallet_id,
        month=month,
        start_date=start_date,
        end_date=end_date,
        q=q,
        limit=limit,
        offset=offset,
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


@router.get("/categories", response_model=CategoryListResponse)
async def get_categories(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    kind: CategoryFilterKind | None = None,
) -> CategoryListResponse:
    return await list_categories(db, current_user.id, kind=kind)


@router.post("/categories", response_model=CategoryOut, status_code=status.HTTP_201_CREATED)
async def post_category(
    req: CategoryCreate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> CategoryOut:
    return await create_category(db, current_user.id, req)


@router.patch("/categories/{category_id}", response_model=CategoryOut)
async def patch_category(
    category_id: str,
    req: CategoryUpdate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> CategoryOut:
    return await update_category(db, current_user.id, category_id, req)


@router.delete("/categories/{category_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_category_by_id(
    category_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    move_to: str | None = None,
) -> None:
    await delete_category(db, current_user.id, category_id, move_to=move_to)


@router.get("/stats", response_model=FinanceStatsResponse)
async def get_stats(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    month: str | None = None,
    start_date: str | None = None,
    end_date: str | None = None,
    wallet_id: str | None = None,
    currency: str | None = None,
    bucket: StatsBucketParam = "auto",
) -> FinanceStatsResponse:
    return await get_finance_stats(
        db,
        current_user.id,
        month=month,
        start_date=start_date,
        end_date=end_date,
        wallet_id=wallet_id,
        currency=currency,
        bucket=bucket,
    )


@router.get("/calendar", response_model=FinanceCalendarResponse)
async def get_calendar(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    month: str | None = None,
    wallet_id: str | None = None,
    currency: str | None = None,
) -> FinanceCalendarResponse:
    return await get_finance_calendar(
        db,
        current_user.id,
        month=month,
        wallet_id=wallet_id,
        currency=currency,
    )


@router.get("/summary", response_model=FinanceSummaryResponse)
async def get_summary(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    month: str | None = None,
    days: int | None = Query(default=None, ge=1, le=365),
) -> FinanceSummaryResponse:
    return await get_finance_summary(db, current_user.id, month=month, days=days)


@router.get("/recurring", response_model=RecurringListResponse)
async def get_recurring(
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> RecurringListResponse:
    return await list_recurring_transactions(db, current_user.id)


@router.post("/recurring", response_model=RecurringOut, status_code=status.HTTP_201_CREATED)
async def post_recurring(
    req: RecurringCreate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> RecurringOut:
    return await create_recurring_transaction(db, current_user.id, req)


@router.post("/recurring/run-due", response_model=RecurringRunResponse)
async def post_recurring_run_due(
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> RecurringRunResponse:
    return await run_due_recurring_transactions(db, user_id=current_user.id)


@router.patch("/recurring/{recurring_id}", response_model=RecurringOut)
async def patch_recurring(
    recurring_id: str,
    req: RecurringUpdate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> RecurringOut:
    return await update_recurring_transaction(db, current_user.id, recurring_id, req)


@router.delete("/recurring/{recurring_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_recurring_by_id(
    recurring_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> None:
    await delete_recurring_transaction(db, current_user.id, recurring_id)


@router.get("/export.csv")
async def get_export_csv(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    start_date: str | None = None,
    end_date: str | None = None,
    wallet_id: str | None = None,
    tx_type: TransactionType | None = None,
    category: str | None = None,
    include_transfers: bool = True,
) -> Response:
    payload, filename = await export_finance_csv(
        db,
        current_user.id,
        start_date=start_date,
        end_date=end_date,
        wallet_id=wallet_id,
        tx_type=tx_type,
        category=category,
        include_transfers=include_transfers,
    )
    return Response(
        content=payload,
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": f'attachment; filename="{filename}"'},
    )
