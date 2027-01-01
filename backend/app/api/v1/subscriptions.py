from datetime import date

from fastapi import APIRouter, Query, status

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.subscription import (
    PeriodRef,
    SubscriptionAdopt,
    SubscriptionCreate,
    SubscriptionListResponse,
    SubscriptionOut,
    SubscriptionUpdate,
)
from app.services import subscription as subscriptions

router = APIRouter(prefix="/subscriptions", tags=["subscriptions"])


@router.get("", response_model=SubscriptionListResponse)
async def get_subscriptions(
    current_user: CurrentUserDep, db: DbSessionDep
) -> SubscriptionListResponse:
    return await subscriptions.list_subscriptions(db, current_user.id)


@router.post("", response_model=SubscriptionOut, status_code=status.HTTP_201_CREATED)
async def post_subscription(
    req: SubscriptionCreate, current_user: CurrentUserDep, db: DbSessionDep
) -> SubscriptionOut:
    return await subscriptions.create_subscription(db, current_user.id, req)


@router.post("/adopt", response_model=SubscriptionOut)
async def post_adopt(
    req: SubscriptionAdopt, current_user: CurrentUserDep, db: DbSessionDep
) -> SubscriptionOut:
    return await subscriptions.adopt_recurring(db, current_user.id, req)


@router.get("/{subscription_id}", response_model=SubscriptionOut)
async def get_subscription(
    subscription_id: str, current_user: CurrentUserDep, db: DbSessionDep
) -> SubscriptionOut:
    return await subscriptions.get_subscription(db, current_user.id, subscription_id)


@router.patch("/{subscription_id}", response_model=SubscriptionOut)
async def patch_subscription(
    subscription_id: str,
    req: SubscriptionUpdate,
    current_user: CurrentUserDep,
    db: DbSessionDep,
) -> SubscriptionOut:
    return await subscriptions.update_subscription(db, current_user.id, subscription_id, req)


@router.delete("/{subscription_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_subscription(
    subscription_id: str,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    delete_transactions: bool | None = Query(default=None),
) -> None:
    await subscriptions.delete_subscription(
        db, current_user.id, subscription_id, delete_transactions=delete_transactions
    )


@router.post("/{subscription_id}/paid", response_model=SubscriptionOut)
async def post_paid(
    subscription_id: str, req: PeriodRef, current_user: CurrentUserDep, db: DbSessionDep
) -> SubscriptionOut:
    return await subscriptions.settle_period(
        db, current_user.id, subscription_id, req.due_on, is_paid=True
    )


@router.post("/{subscription_id}/skipped", response_model=SubscriptionOut)
async def post_skipped(
    subscription_id: str, req: PeriodRef, current_user: CurrentUserDep, db: DbSessionDep
) -> SubscriptionOut:
    return await subscriptions.settle_period(
        db, current_user.id, subscription_id, req.due_on, is_paid=False
    )


@router.delete("/{subscription_id}/periods/{due_on}", response_model=SubscriptionOut)
async def delete_period(
    subscription_id: str, due_on: date, current_user: CurrentUserDep, db: DbSessionDep
) -> SubscriptionOut:
    return await subscriptions.reopen_period(db, current_user.id, subscription_id, due_on)


@router.post("/{subscription_id}/used", response_model=SubscriptionOut)
async def post_used(
    subscription_id: str, current_user: CurrentUserDep, db: DbSessionDep
) -> SubscriptionOut:
    return await subscriptions.mark_used(db, current_user.id, subscription_id)
