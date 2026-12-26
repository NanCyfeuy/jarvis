from fastapi import APIRouter, status

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.class_schedule import ClassCreate, ClassListResponse, ClassOut, ClassUpdate
from app.services.class_schedule import create_classes, delete_class, list_classes, update_class

router = APIRouter(prefix="/classes", tags=["classes"])


@router.get("", response_model=ClassListResponse)
async def get_classes(current_user: CurrentUserDep, db: DbSessionDep) -> ClassListResponse:
    return await list_classes(db, current_user.id)


@router.post("", response_model=ClassListResponse, status_code=status.HTTP_201_CREATED)
async def post_classes(
    req: ClassCreate, current_user: CurrentUserDep, db: DbSessionDep
) -> ClassListResponse:
    return await create_classes(db, current_user.id, req)


@router.patch("/{class_id}", response_model=ClassOut)
async def patch_class(
    class_id: str, req: ClassUpdate, current_user: CurrentUserDep, db: DbSessionDep
) -> ClassOut:
    return await update_class(db, current_user.id, class_id, req)


@router.delete("/{class_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_class_by_id(class_id: str, current_user: CurrentUserDep, db: DbSessionDep) -> None:
    await delete_class(db, current_user.id, class_id)
