from sqlalchemy import delete, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.briefing import DailyBriefing
from app.models.user import UserPreference
from app.schemas.preference import (
    DEFAULT_AUTONOMY_RULES,
    UserPreferenceOut,
    UserPreferenceUpdate,
)


def _to_preference_out(pref: UserPreference) -> UserPreferenceOut:
    custom_rules = pref.autonomy_rules_json if isinstance(pref.autonomy_rules_json, dict) else {}
    merged_rules = {**DEFAULT_AUTONOMY_RULES, **custom_rules}
    return UserPreferenceOut(
        timezone=pref.timezone,
        language=pref.language,
        autonomy_rules=merged_rules,
        quiet_hours=pref.quiet_hours_json,
        proactivity_level=pref.proactivity_level,  # type: ignore[arg-type]
        updated_at=pref.updated_at,
    )


async def get_or_create_preference(db: AsyncSession, user_id: str) -> UserPreference:
    result = await db.execute(select(UserPreference).where(UserPreference.user_id == user_id))
    pref = result.scalar_one_or_none()
    if pref is None:
        pref = UserPreference(
            user_id=user_id,
            timezone="UTC",
            language="en",
            autonomy_rules_json={},
            quiet_hours_json=None,
            proactivity_level="balanced",
        )
        db.add(pref)
        await db.commit()
        await db.refresh(pref)
    return pref


async def get_user_preferences(db: AsyncSession, user_id: str) -> UserPreferenceOut:
    pref = await get_or_create_preference(db, user_id)
    return _to_preference_out(pref)


async def update_user_preferences(
    db: AsyncSession,
    user_id: str,
    req: UserPreferenceUpdate,
) -> UserPreferenceOut:
    pref = await get_or_create_preference(db, user_id)
    prev_tz = pref.timezone
    prev_lang = pref.language
    fields = req.model_fields_set

    if "timezone" in fields and req.timezone is not None:
        pref.timezone = req.timezone
    if "language" in fields and req.language is not None:
        pref.language = req.language
    if "proactivity_level" in fields and req.proactivity_level is not None:
        pref.proactivity_level = req.proactivity_level
    if "quiet_hours" in fields:
        pref.quiet_hours_json = req.quiet_hours
    if "autonomy_rules" in fields:
        current_rules = dict(pref.autonomy_rules_json or {})
        if req.autonomy_rules:
            current_rules.update(req.autonomy_rules)
        pref.autonomy_rules_json = current_rules

    if pref.timezone != prev_tz or pref.language != prev_lang:
        await db.execute(delete(DailyBriefing).where(DailyBriefing.user_id == user_id))

    await db.commit()
    await db.refresh(pref)
    return _to_preference_out(pref)
