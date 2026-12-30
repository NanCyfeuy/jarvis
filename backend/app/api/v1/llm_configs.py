from fastapi import APIRouter

from app.api.deps import CurrentUserDep, DbSessionDep, SettingsDep
from app.schemas.llm_config import (
    LLMConfigListResponse,
    LLMConfigSlotStatus,
    LLMConfigTestResponse,
    LLMConfigUpsertRequest,
    LLMSlot,
)
from app.services.llm_config import (
    delete_llm_config,
    list_llm_configs,
    test_llm_config,
    upsert_llm_config,
)

router = APIRouter(prefix="/llm-configs", tags=["llm-configs"])


@router.get("", response_model=LLMConfigListResponse)
async def get_all_llm_configs(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> LLMConfigListResponse:
    return await list_llm_configs(db, current_user.id, settings)


@router.put("/{slot}", response_model=LLMConfigSlotStatus)
async def put_llm_config(
    slot: LLMSlot,
    req: LLMConfigUpsertRequest,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> LLMConfigSlotStatus:
    return await upsert_llm_config(db, current_user.id, slot, req, settings)


@router.delete("/{slot}", response_model=LLMConfigSlotStatus)
async def delete_llm_config_slot(
    slot: LLMSlot,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
) -> LLMConfigSlotStatus:
    return await delete_llm_config(db, current_user.id, slot, settings)


@router.post("/{slot}/test", response_model=LLMConfigTestResponse)
async def test_llm_config_slot(
    slot: LLMSlot,
    current_user: CurrentUserDep,
    db: DbSessionDep,
    settings: SettingsDep,
    candidate: LLMConfigUpsertRequest | None = None,
) -> LLMConfigTestResponse:
    return await test_llm_config(db, current_user.id, slot, settings, candidate)
