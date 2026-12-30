from fastapi import APIRouter, Query, status

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.debt import (
    BillCreate,
    BillWithShares,
    DebtCreate,
    DebtListResponse,
    DebtOut,
    DebtUpdate,
    PaymentCreate,
)
from app.services import debt as debts

router = APIRouter(prefix="/debts", tags=["debts"])


@router.get("", response_model=DebtListResponse)
async def get_debts(current_user: CurrentUserDep, db: DbSessionDep) -> DebtListResponse:
    return await debts.list_debts(db, current_user.id)


@router.post("", response_model=DebtOut, status_code=status.HTTP_201_CREATED)
async def post_debt(req: DebtCreate, current_user: CurrentUserDep, db: DbSessionDep) -> DebtOut:
    return await debts.create_debt(db, current_user.id, req)


@router.post("/bills", response_model=BillWithShares, status_code=status.HTTP_201_CREATED)
async def post_bill(
    req: BillCreate, current_user: CurrentUserDep, db: DbSessionDep
) -> BillWithShares:
    return await debts.create_bill(db, current_user.id, req)


@router.get("/bills/{bill_id}", response_model=BillWithShares)
async def get_bill(bill_id: str, current_user: CurrentUserDep, db: DbSessionDep) -> BillWithShares:
    return await debts.get_bill(db, current_user.id, bill_id)


@router.delete("/bills/{bill_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_bill(
    bill_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    delete_transactions: bool | None = Query(default=None),
) -> None:
    await debts.delete_bill(
        db, current_user.id, bill_id, delete_transactions=delete_transactions
    )


@router.get("/{debt_id}", response_model=DebtOut)
async def get_debt(debt_id: str, current_user: CurrentUserDep, db: DbSessionDep) -> DebtOut:
    return await debts.get_debt(db, current_user.id, debt_id)


@router.patch("/{debt_id}", response_model=DebtOut)
async def patch_debt(
    debt_id: str, req: DebtUpdate, current_user: CurrentUserDep, db: DbSessionDep
) -> DebtOut:
    return await debts.update_debt(db, current_user.id, debt_id, req)


@router.delete("/{debt_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_debt(
    debt_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    delete_transactions: bool | None = Query(default=None),
) -> None:
    await debts.delete_debt(
        db, current_user.id, debt_id, delete_transactions=delete_transactions
    )


@router.post("/{debt_id}/payments", response_model=DebtOut, status_code=status.HTTP_201_CREATED)
async def post_payment(
    debt_id: str, req: PaymentCreate, current_user: CurrentUserDep, db: DbSessionDep
) -> DebtOut:
    return (await debts.add_payment(db, current_user.id, debt_id, req))[0]


@router.delete("/{debt_id}/payments/{payment_id}", response_model=DebtOut)
async def delete_payment(
    debt_id: str, payment_id: str, current_user: CurrentUserDep, db: DbSessionDep
) -> DebtOut:
    return await debts.delete_payment(db, current_user.id, debt_id, payment_id)
