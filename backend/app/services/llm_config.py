import time
from dataclasses import dataclass
from typing import Any

import httpx
from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.core.security import decrypt_secret, encrypt_secret, mask_secret
from app.models.user import LLMConfig
from app.schemas.llm_config import (
    LLMConfigListResponse,
    LLMConfigSlotStatus,
    LLMConfigSource,
    LLMConfigTestResponse,
    LLMConfigUpsertRequest,
    LLMSlot,
)


@dataclass
class ResolvedLLMConfig:
    slot: LLMSlot
    provider: str
    model_name: str
    base_url: str | None
    api_key: str
    source: LLMConfigSource


def _sanitize_message(message: str, secret: str) -> str:
    if not secret:
        return message
    return message.replace(secret, "[REDACTED]")


async def resolve_llm_slot(
    db: AsyncSession,
    user_id: str,
    slot: LLMSlot,
    settings: Settings,
    *,
    fallback_to_smart: bool = False,
) -> ResolvedLLMConfig | None:
    result = await db.execute(
        select(LLMConfig).where(
            LLMConfig.user_id == user_id,
            LLMConfig.slot == slot,
            LLMConfig.is_active,
        )
    )
    row = result.scalar_one_or_none()
    if row is not None:
        decrypted_key = ""
        if row.encrypted_api_key:
            try:
                decrypted_key = decrypt_secret(
                    row.encrypted_api_key, settings.jarvis_encryption_key
                )
            except Exception:
                decrypted_key = ""
        if row.provider == "ollama" or (decrypted_key and decrypted_key.strip() != ""):
            return ResolvedLLMConfig(
                slot=slot,
                provider=row.provider,
                model_name=row.model_name,
                base_url=row.base_url,
                api_key=decrypted_key,
                source="db",
            )

    if slot == "smart":
        env_provider = settings.jarvis_llm_smart_provider
        env_model = settings.jarvis_llm_smart_model
        env_key = settings.jarvis_llm_smart_api_key
        env_base_url = settings.jarvis_llm_smart_base_url
    else:
        env_provider = settings.jarvis_llm_fast_provider
        env_model = settings.jarvis_llm_fast_model
        env_key = settings.jarvis_llm_fast_api_key
        env_base_url = settings.jarvis_llm_fast_base_url

    if env_model and env_model.strip():
        if env_provider == "ollama" or (env_key and env_key.strip()):
            return ResolvedLLMConfig(
                slot=slot,
                provider=env_provider,
                model_name=env_model,
                base_url=env_base_url or None,
                api_key=env_key,
                source="env",
            )

    if fallback_to_smart and slot == "fast":
        return await resolve_llm_slot(
            db, user_id, "smart", settings, fallback_to_smart=False
        )

    return None


async def get_slot_status(
    db: AsyncSession,
    user_id: str,
    slot: LLMSlot,
    settings: Settings,
) -> LLMConfigSlotStatus:
    resolved = await resolve_llm_slot(db, user_id, slot, settings, fallback_to_smart=False)
    if resolved is not None:
        return LLMConfigSlotStatus(
            slot=slot,
            provider=resolved.provider,
            model_name=resolved.model_name,
            base_url=resolved.base_url,
            masked_api_key=mask_secret(resolved.api_key),
            has_api_key=bool(resolved.api_key),
            source=resolved.source,
            is_active=True,
        )

    return LLMConfigSlotStatus(
        slot=slot,
        provider="",
        model_name="",
        base_url=None,
        masked_api_key="",
        has_api_key=False,
        source="unconfigured",
        is_active=False,
    )


async def list_llm_configs(
    db: AsyncSession,
    user_id: str,
    settings: Settings,
) -> LLMConfigListResponse:
    items = [
        await get_slot_status(db, user_id, "smart", settings),
        await get_slot_status(db, user_id, "fast", settings),
    ]
    return LLMConfigListResponse(items=items)


async def upsert_llm_config(
    db: AsyncSession,
    user_id: str,
    slot: LLMSlot,
    req: LLMConfigUpsertRequest,
    settings: Settings,
) -> LLMConfigSlotStatus:
    result = await db.execute(
        select(LLMConfig).where(LLMConfig.user_id == user_id, LLMConfig.slot == slot)
    )
    existing = result.scalar_one_or_none()

    has_new_key = req.api_key is not None and req.api_key.strip() != ""
    has_existing_key = existing is not None and bool(existing.encrypted_api_key)

    if req.provider != "ollama":
        if not has_new_key and not (req.api_key is None and has_existing_key):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "API_KEY_REQUIRED",
                    "message": f"API key is required for provider '{req.provider}'",
                    "details": {"provider": req.provider, "slot": slot},
                },
            )

    if req.api_key is not None:
        if req.api_key.strip() == "":
            encrypted_key = ""
        else:
            encrypted_key = encrypt_secret(req.api_key.strip(), settings.jarvis_encryption_key)
    else:
        encrypted_key = existing.encrypted_api_key if existing else ""

    if existing is not None:
        existing.provider = req.provider
        existing.model_name = req.model_name
        existing.base_url = req.base_url
        existing.is_active = req.is_active
        if req.api_key is not None:
            existing.encrypted_api_key = encrypted_key
    else:
        new_row = LLMConfig(
            user_id=user_id,
            slot=slot,
            provider=req.provider,
            model_name=req.model_name,
            base_url=req.base_url,
            encrypted_api_key=encrypted_key,
            is_active=req.is_active,
        )
        db.add(new_row)

    await db.commit()
    return await get_slot_status(db, user_id, slot, settings)


async def delete_llm_config(
    db: AsyncSession,
    user_id: str,
    slot: LLMSlot,
    settings: Settings,
) -> LLMConfigSlotStatus:
    result = await db.execute(
        select(LLMConfig).where(LLMConfig.user_id == user_id, LLMConfig.slot == slot)
    )
    existing = result.scalar_one_or_none()
    if existing is not None:
        await db.delete(existing)
        await db.commit()
    return await get_slot_status(db, user_id, slot, settings)


async def test_llm_config(
    db: AsyncSession,
    user_id: str,
    slot: LLMSlot,
    settings: Settings,
) -> LLMConfigTestResponse:
    resolved = await resolve_llm_slot(db, user_id, slot, settings, fallback_to_smart=False)
    if resolved is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "LLM_NOT_CONFIGURED",
                "message": f"LLM slot '{slot}' is not configured",
                "details": {"slot": slot},
            },
        )

    start_time = time.perf_counter()
    provider = resolved.provider
    model_name = resolved.model_name
    api_key = resolved.api_key
    base_url = (resolved.base_url or "").rstrip("/")

    url = ""
    headers: dict[str, str] = {}
    payload: dict[str, Any] = {}

    if provider == "gemini":
        root = base_url or "https://generativelanguage.googleapis.com"
        url = f"{root}/v1beta/models/{model_name}:generateContent"
        if api_key:
            headers["x-goog-api-key"] = api_key
        payload = {
            "contents": [{"parts": [{"text": "ping"}]}],
            "generationConfig": {"maxOutputTokens": 8},
        }
    elif provider in ("openai", "openrouter"):
        default_root = (
            "https://api.openai.com/v1"
            if provider == "openai"
            else "https://openrouter.ai/api/v1"
        )
        root = base_url or default_root
        url = f"{root}/chat/completions"
        if api_key:
            headers["Authorization"] = f"Bearer {api_key}"
        payload = {
            "model": model_name,
            "messages": [{"role": "user", "content": "ping"}],
            "max_tokens": 8,
        }
    elif provider == "ollama":
        root = base_url or "http://localhost:11434"
        url = (
            f"{root}/chat/completions"
            if root.endswith("/v1")
            else f"{root}/v1/chat/completions"
        )
        if api_key:
            headers["Authorization"] = f"Bearer {api_key}"
        payload = {
            "model": model_name,
            "messages": [{"role": "user", "content": "ping"}],
            "max_tokens": 8,
        }
    elif provider == "anthropic":
        root = base_url or "https://api.anthropic.com"
        url = f"{root}/messages" if root.endswith("/v1") else f"{root}/v1/messages"
        headers["anthropic-version"] = "2023-06-01"
        if api_key:
            headers["x-api-key"] = api_key
        payload = {
            "model": model_name,
            "max_tokens": 8,
            "messages": [{"role": "user", "content": "ping"}],
        }
    else:
        latency_ms = max(0, int((time.perf_counter() - start_time) * 1000))
        return LLMConfigTestResponse(
            ok=False,
            slot=slot,
            provider=provider,
            model_name=model_name,
            source=resolved.source,
            latency_ms=latency_ms,
            message=f"Unsupported provider: {provider}",
        )

    try:
        async with httpx.AsyncClient(timeout=15.0) as client:
            resp = await client.post(url, headers=headers, json=payload)

        latency_ms = max(0, int((time.perf_counter() - start_time) * 1000))

        if resp.is_success:
            return LLMConfigTestResponse(
                ok=True,
                slot=slot,
                provider=provider,
                model_name=model_name,
                source=resolved.source,
                latency_ms=latency_ms,
                message="Connection successful",
            )

        raw_msg = f"HTTP {resp.status_code}: {resp.text[:300]}"
        safe_msg = _sanitize_message(raw_msg, api_key)
        return LLMConfigTestResponse(
            ok=False,
            slot=slot,
            provider=provider,
            model_name=model_name,
            source=resolved.source,
            latency_ms=latency_ms,
            message=safe_msg,
        )
    except httpx.HTTPError as exc:
        latency_ms = max(0, int((time.perf_counter() - start_time) * 1000))
        raw_msg = f"HTTP error: {exc}"
        safe_msg = _sanitize_message(raw_msg, api_key)
        return LLMConfigTestResponse(
            ok=False,
            slot=slot,
            provider=provider,
            model_name=model_name,
            source=resolved.source,
            latency_ms=latency_ms,
            message=safe_msg,
        )
    except Exception as exc:
        latency_ms = max(0, int((time.perf_counter() - start_time) * 1000))
        raw_msg = f"Error: {exc}"
        safe_msg = _sanitize_message(raw_msg, api_key)
        return LLMConfigTestResponse(
            ok=False,
            slot=slot,
            provider=provider,
            model_name=model_name,
            source=resolved.source,
            latency_ms=latency_ms,
            message=safe_msg,
        )
