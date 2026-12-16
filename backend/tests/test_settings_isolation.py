from app.core.config import Settings


def test_settings_do_not_pick_up_real_llm_keys() -> None:
    cfg = Settings(database_url="sqlite+aiosqlite:///:memory:")
    # Compare outside the assert so a failure never prints the key.
    key_loaded = bool(cfg.jarvis_llm_smart_api_key or cfg.jarvis_llm_fast_api_key)
    assert not key_loaded
