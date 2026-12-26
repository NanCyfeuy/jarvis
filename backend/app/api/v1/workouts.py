from datetime import date
from typing import Annotated

from fastapi import APIRouter, Query, status

from app.api.deps import CurrentUserDep, DbSessionDep
from app.schemas.workout import (
    ExerciseCreate,
    ExerciseListResponse,
    ExerciseOut,
    ExerciseResultsResponse,
    ExerciseUpdate,
    SessionListResponse,
    SessionOut,
    SessionSave,
    WorkoutCreate,
    WorkoutListResponse,
    WorkoutOrder,
    WorkoutOut,
    WorkoutPlan,
    WorkoutUpdate,
)
from app.services import workout as service

router = APIRouter(tags=["workouts"])

Limit = Annotated[int, Query(ge=1, le=1000)]


@router.get("/workouts", response_model=WorkoutListResponse)
async def get_workouts(current_user: CurrentUserDep, db: DbSessionDep) -> WorkoutListResponse:
    return await service.list_workouts(db, current_user.id)


@router.post("/workouts", response_model=WorkoutOut, status_code=status.HTTP_201_CREATED)
async def post_workout(
    req: WorkoutCreate, current_user: CurrentUserDep, db: DbSessionDep
) -> WorkoutOut:
    return await service.create_workout(db, current_user.id, req)


@router.post(
    "/workouts/plan", response_model=WorkoutListResponse, status_code=status.HTTP_201_CREATED
)
async def post_plan(
    req: WorkoutPlan, current_user: CurrentUserDep, db: DbSessionDep
) -> WorkoutListResponse:
    return await service.add_plan(db, current_user.id, req)


@router.put("/workouts/order", response_model=WorkoutListResponse)
async def put_workout_order(
    req: WorkoutOrder, current_user: CurrentUserDep, db: DbSessionDep
) -> WorkoutListResponse:
    return await service.order_workouts(db, current_user.id, req)


@router.patch("/workouts/{workout_id}", response_model=WorkoutOut)
async def patch_workout(
    workout_id: str, req: WorkoutUpdate, current_user: CurrentUserDep, db: DbSessionDep
) -> WorkoutOut:
    return await service.update_workout(db, current_user.id, workout_id, req)


@router.delete("/workouts/{workout_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_workout_by_id(
    workout_id: str, current_user: CurrentUserDep, db: DbSessionDep
) -> None:
    await service.delete_workout(db, current_user.id, workout_id)


@router.get("/exercises", response_model=ExerciseListResponse)
async def get_exercises(current_user: CurrentUserDep, db: DbSessionDep) -> ExerciseListResponse:
    return await service.list_exercises(db, current_user.id)


@router.post("/exercises", response_model=ExerciseOut, status_code=status.HTTP_201_CREATED)
async def post_exercise(
    req: ExerciseCreate, current_user: CurrentUserDep, db: DbSessionDep
) -> ExerciseOut:
    return await service.create_exercise(db, current_user.id, req)


@router.patch("/exercises/{exercise_id}", response_model=ExerciseOut)
async def patch_exercise(
    exercise_id: str, req: ExerciseUpdate, current_user: CurrentUserDep, db: DbSessionDep
) -> ExerciseOut:
    return await service.update_exercise(db, current_user.id, exercise_id, req)


@router.delete("/exercises/{exercise_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_exercise_by_id(
    exercise_id: str, current_user: CurrentUserDep, db: DbSessionDep
) -> None:
    await service.delete_exercise(db, current_user.id, exercise_id)


@router.get("/exercises/{exercise_id}/results", response_model=ExerciseResultsResponse)
async def get_exercise_results(
    exercise_id: str, current_user: CurrentUserDep, db: DbSessionDep, limit: Limit = 1000
) -> ExerciseResultsResponse:
    return await service.list_results(db, current_user.id, exercise_id, limit)


@router.get("/workout-sessions", response_model=SessionListResponse)
async def get_sessions(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    start: date | None = None,
    end: date | None = None,
    limit: Limit = 100,
) -> SessionListResponse:
    return await service.list_sessions(db, current_user.id, start=start, end=end, limit=limit)


@router.put("/workout-sessions", response_model=SessionOut)
async def put_session(
    req: SessionSave, current_user: CurrentUserDep, db: DbSessionDep
) -> SessionOut:
    return await service.save_session(db, current_user.id, req)


@router.delete("/workout-sessions/{session_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_session_by_id(
    session_id: str, current_user: CurrentUserDep, db: DbSessionDep
) -> None:
    await service.delete_session(db, current_user.id, session_id)
