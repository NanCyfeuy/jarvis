from fastapi import HTTPException, status
from sqlalchemy import func, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm.exc import StaleDataError

from app.models.finance import (
    FinanceBudget,
    FinanceCategory,
    FinanceRecurringTransaction,
    FinanceTransaction,
)
from app.schemas.finance import (
    CategoryCreate,
    CategoryFilterKind,
    CategoryKind,
    CategoryListResponse,
    CategoryOut,
    CategoryUpdate,
)
from app.services.audit import record_audit_log

DEFAULT_CATEGORY_ICON = "category"
DEFAULT_CATEGORY_COLOR = "#64748B"

BUILTIN_CATEGORIES: tuple[CategoryOut, ...] = (
    CategoryOut(
        id=None,
        key="food",
        name="Food",
        kind="expense",
        icon="restaurant",
        color="#F97316",
        is_builtin=True,
    ),
    CategoryOut(
        id=None,
        key="transport",
        name="Transport",
        kind="expense",
        icon="directions_car",
        color="#3B82F6",
        is_builtin=True,
    ),
    CategoryOut(
        id=None,
        key="bills",
        name="Bills",
        kind="expense",
        icon="receipt_long",
        color="#EF4444",
        is_builtin=True,
    ),
    CategoryOut(
        id=None,
        key="shopping",
        name="Shopping",
        kind="expense",
        icon="shopping_bag",
        color="#EC4899",
        is_builtin=True,
    ),
    CategoryOut(
        id=None,
        key="health",
        name="Health",
        kind="expense",
        icon="medical_services",
        color="#10B981",
        is_builtin=True,
    ),
    CategoryOut(
        id=None,
        key="entertainment",
        name="Entertainment",
        kind="expense",
        icon="movie",
        color="#8B5CF6",
        is_builtin=True,
    ),
    CategoryOut(
        id=None,
        key="salary",
        name="Salary",
        kind="income",
        icon="payments",
        color="#22C55E",
        is_builtin=True,
    ),
    CategoryOut(
        id=None,
        key="other",
        name="Other",
        kind="both",
        icon="category",
        color="#64748B",
        is_builtin=True,
    ),
)

BUILTIN_CATEGORY_MAP: dict[str, CategoryOut] = {c.key: c for c in BUILTIN_CATEGORIES}
RESERVED_CATEGORY_KEYS: frozenset[str] = frozenset({"overall"})


def to_category_out(row: FinanceCategory) -> CategoryOut:
    return CategoryOut(
        id=row.id,
        key=row.key,
        name=row.name,
        kind=row.kind,  # type: ignore[arg-type]
        icon=row.icon,
        color=row.color,
        is_builtin=False,
    )


def _category_not_found() -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_404_NOT_FOUND,
        detail={"code": "CATEGORY_NOT_FOUND", "message": "Category not found", "details": {}},
    )


def _matches_kind(category_kind: CategoryKind, filter_kind: CategoryFilterKind | None) -> bool:
    if filter_kind is None:
        return True
    return category_kind == filter_kind or category_kind == "both"


async def list_categories(
    db: AsyncSession,
    user_id: str,
    *,
    kind: CategoryFilterKind | None = None,
) -> CategoryListResponse:
    builtins = [c for c in BUILTIN_CATEGORIES if _matches_kind(c.kind, kind)]

    query = select(FinanceCategory).where(FinanceCategory.user_id == user_id)
    if kind is not None:
        query = query.where(FinanceCategory.kind.in_((kind, "both")))
    query = query.order_by(
        func.lower(FinanceCategory.name).asc(),
        FinanceCategory.name.asc(),
        FinanceCategory.id.asc(),
    )
    custom_rows = (await db.execute(query)).scalars().all()
    items = builtins + [to_category_out(r) for r in custom_rows]
    return CategoryListResponse(items=items, total=len(items))


async def create_category(
    db: AsyncSession,
    user_id: str,
    req: CategoryCreate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> CategoryOut:
    key = req.name.strip().lower()
    if key in BUILTIN_CATEGORY_MAP or key in RESERVED_CATEGORY_KEYS:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "CATEGORY_EXISTS",
                "message": f"Category key '{key}' is reserved or already exists",
                "details": {"key": key},
            },
        )

    existing = (
        await db.execute(
            select(FinanceCategory.id)
            .where(
                FinanceCategory.user_id == user_id,
                FinanceCategory.key == key,
            )
            .limit(1)
        )
    ).scalar_one_or_none()
    if existing is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "CATEGORY_EXISTS",
                "message": f"Category key '{key}' already exists",
                "details": {"key": key},
            },
        )

    row = FinanceCategory(
        user_id=user_id,
        key=key,
        name=req.name,
        kind=req.kind,
        icon=req.icon,
        color=req.color,
    )
    if db.new or db.dirty or db.deleted:
        await db.flush()
    try:
        async with db.begin_nested():
            db.add(row)
            await db.flush()
    except IntegrityError as exc:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "CATEGORY_EXISTS",
                "message": f"Category key '{key}' already exists",
                "details": {"key": key},
            },
        ) from exc

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="create_category",
            target_type="finance_category",
            target_id=row.id,
            status="success",
            details={"key": row.key, "name": row.name, "kind": row.kind},
            commit=False,
        )

    if commit:
        await db.commit()
        await db.refresh(row)

    return to_category_out(row)


async def update_category(
    db: AsyncSession,
    user_id: str,
    category_id: str,
    req: CategoryUpdate,
    *,
    record_audit: bool = True,
    commit: bool = True,
) -> CategoryOut:
    row = (
        await db.execute(
            select(FinanceCategory).where(
                FinanceCategory.id == category_id,
                FinanceCategory.user_id == user_id,
            )
        )
    ).scalar_one_or_none()
    if row is None:
        raise _category_not_found()

    fields_set = req.model_fields_set
    if "name" in fields_set and req.name is not None:
        row.name = req.name
    if "kind" in fields_set and req.kind is not None:
        row.kind = req.kind
    if "icon" in fields_set and req.icon is not None:
        row.icon = req.icon
    if "color" in fields_set and req.color is not None:
        row.color = req.color

    try:
        await db.flush()
    except StaleDataError as exc:  # deleted by a concurrent request
        await db.rollback()
        raise _category_not_found() from exc

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="update_category",
            target_type="finance_category",
            target_id=row.id,
            status="success",
            details={"fields": sorted(fields_set)},
            commit=False,
        )

    if commit:
        await db.commit()
        await db.refresh(row)

    return to_category_out(row)


async def _category_is_in_use(db: AsyncSession, user_id: str, key: str) -> bool:
    tx_used = (
        await db.execute(
            select(FinanceTransaction.id)
            .where(
                FinanceTransaction.user_id == user_id,
                FinanceTransaction.category == key,
            )
            .limit(1)
        )
    ).scalar_one_or_none()
    if tx_used is not None:
        return True

    budget_used = (
        await db.execute(
            select(FinanceBudget.id)
            .where(
                FinanceBudget.user_id == user_id,
                FinanceBudget.category == key,
            )
            .limit(1)
        )
    ).scalar_one_or_none()
    if budget_used is not None:
        return True

    recurring_used = (
        await db.execute(
            select(FinanceRecurringTransaction.id)
            .where(
                FinanceRecurringTransaction.user_id == user_id,
                FinanceRecurringTransaction.category == key,
            )
            .limit(1)
        )
    ).scalar_one_or_none()
    return recurring_used is not None


async def _validate_move_target(
    db: AsyncSession,
    user_id: str,
    source_key: str,
    raw_move_to: str,
) -> str:
    target_key = raw_move_to.strip().lower()
    if not target_key or target_key == source_key or target_key in RESERVED_CATEGORY_KEYS:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "INVALID_MOVE_TARGET",
                "message": "move_to must name another existing category",
                "details": {"move_to": raw_move_to},
            },
        )
    if target_key in BUILTIN_CATEGORY_MAP:
        return target_key

    target_custom = (
        await db.execute(
            select(FinanceCategory.id)
            .where(
                FinanceCategory.user_id == user_id,
                FinanceCategory.key == target_key,
            )
            .limit(1)
        )
    ).scalar_one_or_none()
    if target_custom is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "INVALID_MOVE_TARGET",
                "message": f"Target category '{target_key}' does not exist",
                "details": {"move_to": raw_move_to},
            },
        )
    return target_key


async def delete_category(
    db: AsyncSession,
    user_id: str,
    category_id: str,
    *,
    move_to: str | None = None,
    record_audit: bool = True,
    commit: bool = True,
) -> None:
    row = (
        await db.execute(
            select(FinanceCategory).where(
                FinanceCategory.id == category_id,
                FinanceCategory.user_id == user_id,
            )
        )
    ).scalar_one_or_none()
    if row is None:
        raise _category_not_found()

    target_key: str | None = None
    if move_to is not None:
        target_key = await _validate_move_target(db, user_id, row.key, move_to)

    in_use = await _category_is_in_use(db, user_id, row.key)
    if in_use and target_key is None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "CATEGORY_IN_USE",
                "message": (
                    "Category is used by transactions, budgets, or recurring rules; "
                    "pass move_to to reassign before deleting"
                ),
                "details": {"key": row.key},
            },
        )

    if target_key is not None:
        await db.execute(
            update(FinanceTransaction)
            .where(
                FinanceTransaction.user_id == user_id,
                FinanceTransaction.category == row.key,
            )
            .values(category=target_key)
        )
        await db.execute(
            update(FinanceRecurringTransaction)
            .where(
                FinanceRecurringTransaction.user_id == user_id,
                FinanceRecurringTransaction.category == row.key,
            )
            .values(category=target_key)
        )

        budgets = (
            await db.execute(
                select(FinanceBudget).where(
                    FinanceBudget.user_id == user_id,
                    FinanceBudget.category.in_((row.key, target_key)),
                )
            )
        ).scalars().all()
        taken = {budget.wallet_id for budget in budgets if budget.category == target_key}
        for src_budget in (budget for budget in budgets if budget.category == row.key):
            if src_budget.wallet_id in taken:
                await db.delete(src_budget)
            else:
                src_budget.category = target_key

    await db.delete(row)
    await db.flush()

    if record_audit:
        await record_audit_log(
            db,
            user_id,
            actor="user",
            action_type="delete_category",
            target_type="finance_category",
            target_id=category_id,
            status="success",
            details={"deleted_category_key": row.key, "move_to": target_key},
            commit=False,
        )

    if commit:
        await db.commit()


# What the app calls the built-in categories in Indonesian.
_INDONESIAN_NAMES = {
    "food": "Makan",
    "transport": "Transportasi",
    "bills": "Tagihan",
    "shopping": "Belanja",
    "health": "Kesehatan",
    "entertainment": "Hiburan",
    "salary": "Gaji",
    "other": "Lainnya",
}
_KEY_OF_INDONESIAN = {name.casefold(): key for key, name in _INDONESIAN_NAMES.items()}


def shown_category_name(category: CategoryOut, language: str) -> str:
    """The name as the app shows it in this language."""
    if category.is_builtin and language.lower().startswith("id"):
        return _INDONESIAN_NAMES.get(category.key, category.name)
    return category.name


async def resolve_category_key(
    db: AsyncSession,
    user_id: str,
    raw_category: str | None,
) -> str | None:
    if raw_category is None:
        return None
    cleaned = raw_category.strip()
    if not cleaned:
        return None
    lowered = cleaned.lower()
    if lowered in BUILTIN_CATEGORY_MAP or lowered in RESERVED_CATEGORY_KEYS:
        return lowered

    custom_rows = (
        (
            await db.execute(
                select(FinanceCategory).where(FinanceCategory.user_id == user_id)
            )
        )
        .scalars()
        .all()
    )
    for row in custom_rows:
        if row.key == lowered:
            return row.key
    folded = cleaned.casefold()
    for row in custom_rows:
        if row.name.strip().casefold() == folded:
            return row.key
    return _KEY_OF_INDONESIAN.get(folded, lowered)
