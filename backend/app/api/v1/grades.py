from fastapi import APIRouter, status

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.grade import (
    EarlierSemesterFields,
    EarlierSemesterOut,
    GradeCreate,
    GradeOut,
    GradesOut,
    GradeUpdate,
    LimitsIn,
    TargetIn,
)
from app.services import grade as service

router = APIRouter(prefix="/grades", tags=["grades"])


@router.get("", response_model=GradesOut)
async def get_grades(current_user: CurrentUserDep, db: DbSessionDep) -> GradesOut:
    return await service.get_grades(db, current_user.id)


@router.post("", response_model=GradeOut, status_code=status.HTTP_201_CREATED)
async def post_grade(req: GradeCreate, current_user: CurrentUserDep, db: DbSessionDep) -> GradeOut:
    return await service.create_grade(db, current_user.id, req)


@router.put("/limits", response_model=GradesOut)
async def put_limits(req: LimitsIn, current_user: CurrentUserDep, db: DbSessionDep) -> GradesOut:
    await service.set_limits(db, current_user.id, req)
    return await service.get_grades(db, current_user.id)


@router.put("/target", response_model=GradesOut)
async def put_target(req: TargetIn, current_user: CurrentUserDep, db: DbSessionDep) -> GradesOut:
    await service.set_target(db, current_user.id, req)
    return await service.get_grades(db, current_user.id)


@router.delete("/target", status_code=status.HTTP_204_NO_CONTENT)
async def delete_target(current_user: CurrentUserDep, db: DbSessionDep) -> None:
    await service.set_target(db, current_user.id, None)


@router.post("/earlier", response_model=EarlierSemesterOut, status_code=status.HTTP_201_CREATED)
async def post_earlier_semester(
    req: EarlierSemesterFields, current_user: CurrentUserDep, db: DbSessionDep
) -> EarlierSemesterOut:
    return await service.save_earlier_semester(db, current_user.id, req)


@router.put("/earlier/{earlier_id}", response_model=EarlierSemesterOut)
async def put_earlier_semester(
    earlier_id: str, req: EarlierSemesterFields, current_user: CurrentUserDep, db: DbSessionDep
) -> EarlierSemesterOut:
    return await service.save_earlier_semester(db, current_user.id, req, earlier_id)


@router.delete("/earlier/{earlier_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_earlier_semester_by_id(
    earlier_id: str, current_user: CurrentUserDep, db: DbSessionDep
) -> None:
    await service.delete_earlier_semester(db, current_user.id, earlier_id)


@router.patch("/{grade_id}", response_model=GradeOut)
async def patch_grade(
    grade_id: str, req: GradeUpdate, current_user: CurrentUserDep, db: DbSessionDep
) -> GradeOut:
    return await service.update_grade(db, current_user.id, grade_id, req)


@router.delete("/{grade_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_grade_by_id(grade_id: str, current_user: CurrentUserDep, db: DbSessionDep) -> None:
    await service.delete_grade(db, current_user.id, grade_id)
