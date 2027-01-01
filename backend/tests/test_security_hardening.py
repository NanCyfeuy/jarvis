"""Acceptance tests for Production Security & Scale Hardening (R54)."""

import asyncio
import base64
import json
import threading
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

import httpx
import pytest
from cryptography.fernet import Fernet
from fastapi import HTTPException
from httpx import ASGITransport, AsyncClient
from sqlalchemy import select

from app.core.config import Settings
from app.core.rate_limit import SlidingWindowRateLimiter
from app.core.url_safety import (
    clear_dns_cache,
    validate_ics_url,
    validate_ics_url_async,
)
from app.main import create_app
from app.models.routine import RoutineRun
from app.services import routine_scheduler as sched_mod
from app.services.routine_scheduler import (
    routine_scheduler_loop,
    run_due_scheduled_routines,
)
from tests.test_calendar import SAMPLE_ICS, _patch_httpx, _run_alembic_upgrade

JPEG_BYTES = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xff\xd9"
JPEG_B64 = base64.b64encode(JPEG_BYTES).decode("ascii")
_REAL_ASYNC_CLIENT = httpx.AsyncClient


class _FakeClock:
    def __init__(self, initial: float = 1000.0) -> None:
        self.now = initial

    def __call__(self) -> float:
        return self.now

    def advance(self, seconds: float) -> None:
        self.now += seconds


async def _make_app_client(
    db_path: Path,
    **settings_overrides: Any,
) -> tuple[AsyncClient, Any, Settings]:
    _run_alembic_upgrade(db_path)
    defaults: dict[str, Any] = {
        "database_url": f"sqlite+aiosqlite:///{db_path.as_posix()}",
        "jarvis_env": "test",
        "jarvis_jwt_secret": "security-hardening-jwt-secret-min-32-chars",
        "jarvis_encryption_key": Fernet.generate_key().decode("utf-8"),
    }
    defaults.update(settings_overrides)
    cfg = Settings(**defaults)
    application = create_app(settings=cfg)
    client = AsyncClient(
        transport=ASGITransport(app=application),
        base_url="http://testserver",
    )
    return client, application, cfg


async def _setup_owner(client: AsyncClient) -> tuple[dict[str, str], str]:
    resp = await client.post(
        "/api/v1/auth/setup",
        json={
            "email": "owner@example.com",
            "username": "owner",
            "password": "OwnerPassword123!",
        },
    )
    assert resp.status_code == 201, resp.text
    data = resp.json()
    return {"Authorization": f"Bearer {data['access_token']}"}, data["user"]["id"]


def test_settings_allow_private_ics_urls_defaults_and_overrides() -> None:
    dev_cfg = Settings(jarvis_env="development", jarvis_allow_private_ics_urls=None)
    test_cfg = Settings(jarvis_env="test", jarvis_allow_private_ics_urls=None)
    prod_cfg = Settings(jarvis_env="production", jarvis_allow_private_ics_urls=None)
    staging_cfg = Settings(jarvis_env="staging", jarvis_allow_private_ics_urls=None)
    dev_strict = Settings(jarvis_env="development", jarvis_allow_private_ics_urls=False)
    prod_relaxed = Settings(jarvis_env="production", jarvis_allow_private_ics_urls=True)

    assert dev_cfg.allow_private_ics_urls is True
    assert test_cfg.allow_private_ics_urls is True
    assert prod_cfg.allow_private_ics_urls is False
    assert staging_cfg.allow_private_ics_urls is False
    assert dev_strict.allow_private_ics_urls is False
    assert prod_relaxed.allow_private_ics_urls is True
    assert prod_cfg.jarvis_vision_rate_limit_per_minute == 10


def test_validate_ics_url_rejects_ssrf_vectors_and_allows_public() -> None:
    malformed_urls = [
        "",
        "file:///etc/passwd",
        "ftp://example.com/calendar.ics",
        "https://user:pass@example.com/calendar.ics",
        "https://example.com/cal.ics\r\n",
        "https://example.com/my cal.ics",
        "https:///no-host.ics",
    ]
    for bad_url in malformed_urls:
        with pytest.raises(HTTPException) as exc_info:
            validate_ics_url(bad_url, allow_private=True)
        assert exc_info.value.status_code == 400
        assert exc_info.value.detail["code"] == "INVALID_ICS_URL"

    private_urls = [
        "http://localhost/cal.ics",
        "http://sub.localhost/cal.ics",
        "http://printer.local/cal.ics",
        "http://service.internal/cal.ics",
        "http://metadata.google.internal/computeMetadata/v1/",
        "http://127.0.0.1/cal.ics",
        "http://[::1]/cal.ics",
        "http://10.0.0.1/cal.ics",
        "http://172.16.0.1/cal.ics",
        "http://192.168.1.5/cal.ics",
        "http://169.254.169.254/latest/meta-data/",
        "http://[fe80::1]/cal.ics",
        "http://[::ffff:127.0.0.1]/cal.ics",
        "http://0.0.0.0/cal.ics",
        "http://224.0.0.1/cal.ics",
    ]
    for target in private_urls:
        with pytest.raises(HTTPException) as exc_info:
            validate_ics_url(target, allow_private=False)
        assert exc_info.value.status_code == 400
        assert exc_info.value.detail["code"] == "INVALID_ICS_URL"

    # DNS resolving to private IP must be rejected.
    with pytest.raises(HTTPException) as exc_dns_priv:
        validate_ics_url(
            "https://rebind.example.com/cal.ics",
            allow_private=False,
            resolve_host=lambda _h: ["10.1.2.3"],
        )
    assert exc_dns_priv.value.status_code == 400
    assert exc_dns_priv.value.detail["code"] == "INVALID_ICS_URL"

    # DNS resolution failure (OSError) must be rejected.
    def _fail_dns(_host: str) -> list[str]:
        raise OSError("Name or service not known")

    with pytest.raises(HTTPException) as exc_dns_err:
        validate_ics_url(
            "https://nonexistent.example.invalid/cal.ics",
            allow_private=False,
            resolve_host=_fail_dns,
        )
    assert exc_dns_err.value.status_code == 400
    assert exc_dns_err.value.detail["code"] == "INVALID_ICS_URL"

    # Public DNS resolution succeeds.
    ok_url = validate_ics_url(
        "https://calendar.example.com/public.ics",
        allow_private=False,
        resolve_host=lambda _h: ["93.184.216.34"],
    )
    assert ok_url == "https://calendar.example.com/public.ics"

    # Private URL is permitted when allow_private=True.
    dev_url = validate_ics_url("http://127.0.0.1:8080/dev.ics", allow_private=True)
    assert dev_url == "http://127.0.0.1:8080/dev.ics"


@pytest.mark.anyio
async def test_ics_connect_and_fetch_ssrf_and_redirect_guard(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(
        "app.core.url_safety._default_resolve_host",
        lambda host: ["93.184.216.34"] if host.endswith("example.com") else ["127.0.0.1"],
    )

    client, app, _cfg = await _make_app_client(
        tmp_path / "ssrf_prod.db",
        jarvis_env="production",
        jarvis_allow_private_ics_urls=None,
    )
    try:
        async with client:
            headers, _uid = await _setup_owner(client)

            # 1) Direct connect rejects metadata IP in production.
            bad_conn = await client.post(
                "/api/v1/integrations/google_calendar/connect",
                headers=headers,
                json={
                    "auth_type": "ics_url",
                    "credential": "http://169.254.169.254/latest/meta-data/",
                    "account_label": "Evil Metadata",
                },
            )
            assert bad_conn.status_code == 400, bad_conn.text
            assert bad_conn.json()["error"]["code"] == "INVALID_ICS_URL"

            # 2) Direct connect accepts public ICS URL.
            ok_conn = await client.post(
                "/api/v1/integrations/google_calendar/connect",
                headers=headers,
                json={
                    "auth_type": "ics_url",
                    "credential": "https://calendar.example.com/feed.ics",
                    "account_label": "Public Calendar",
                },
            )
            assert ok_conn.status_code == 200, ok_conn.text

            # 3) Redirect to metadata IP during fetch is rejected with 400 INVALID_ICS_URL.
            requested_urls: list[str] = []

            def _redirect_to_metadata(request: httpx.Request) -> httpx.Response:
                requested_urls.append(str(request.url))
                return httpx.Response(
                    302,
                    headers={"Location": "http://169.254.169.254/latest/meta-data/"},
                )

            _patch_httpx(monkeypatch, _redirect_to_metadata)
            ev_resp = await client.get(
                "/api/v1/calendar/events",
                headers=headers,
                params={
                    "time_min": "2026-12-23T00:00:00Z",
                    "time_max": "2026-12-24T00:00:00Z",
                },
            )
            assert ev_resp.status_code == 200, ev_resp.text
            assert ev_resp.json()["warning_code"] == "INVALID_ICS_URL"
            assert requested_urls == ["https://calendar.example.com/feed.ics"]

            # 4) Safe public redirect succeeds and returns parsed events.
            def _redirect_to_public(request: httpx.Request) -> httpx.Response:
                if str(request.url) == "https://calendar.example.com/feed.ics":
                    return httpx.Response(
                        302,
                        headers={"Location": "https://cdn.example.com/final.ics"},
                    )
                if str(request.url) == "https://cdn.example.com/final.ics":
                    return httpx.Response(200, text=SAMPLE_ICS)
                return httpx.Response(404)

            _patch_httpx(monkeypatch, _redirect_to_public)
            ok_ev = await client.get(
                "/api/v1/calendar/events",
                headers=headers,
                params={
                    "time_min": "2026-12-23T00:00:00Z",
                    "time_max": "2026-12-24T00:00:00Z",
                },
            )
            assert ok_ev.status_code == 200, ok_ev.text
            assert ok_ev.json()["total"] == 2

            # 4b) Redirect chain exceeding max 3 hops fails. The events of JARVIS are still told.
            def _redirect_loop(request: httpx.Request) -> httpx.Response:
                return httpx.Response(
                    302,
                    headers={"Location": "https://cdn.example.com/hop.ics"},
                )

            _patch_httpx(monkeypatch, _redirect_loop)
            loop_ev = await client.get(
                "/api/v1/calendar/events",
                headers=headers,
                params={
                    "time_min": "2026-12-23T00:00:00Z",
                    "time_max": "2026-12-24T00:00:00Z",
                },
            )
            assert loop_ev.status_code == 200, loop_ev.text
            assert loop_ev.json()["warning_code"] == "CALENDAR_UPSTREAM_UNAVAILABLE"
            assert loop_ev.json()["items"] == []
    finally:
        await app.state.db_engine.dispose()

    # 5) Explicit override allows private ICS URLs in production/dev.
    dev_client, dev_app, _dev_cfg = await _make_app_client(
        tmp_path / "ssrf_dev_override.db",
        jarvis_env="production",
        jarvis_allow_private_ics_urls=True,
    )
    try:
        async with dev_client:
            headers, _uid = await _setup_owner(dev_client)
            dev_conn = await dev_client.post(
                "/api/v1/integrations/google_calendar/connect",
                headers=headers,
                json={
                    "auth_type": "ics_url",
                    "credential": "http://127.0.0.1:8080/local.ics",
                    "account_label": "Local ICS",
                },
            )
            assert dev_conn.status_code == 200, dev_conn.text
    finally:
        await dev_app.state.db_engine.dispose()


def test_sliding_window_rate_limiter_unit_window_and_pruning() -> None:
    clock = _FakeClock(100.0)
    limiter = SlidingWindowRateLimiter(clock=clock)

    assert limiter.check_and_record("user-a", limit=2, window_seconds=60.0) == (True, 0)
    clock.advance(10.0)
    assert limiter.check_and_record("user-a", limit=2, window_seconds=60.0) == (True, 0)

    # 3rd request within 60s window is blocked with Retry-After >= 1.
    allowed, retry_after = limiter.check_and_record("user-a", limit=2, window_seconds=60.0)
    assert allowed is False
    assert retry_after == 50

    # Other user is isolated.
    assert limiter.check_and_record("user-b", limit=2, window_seconds=60.0) == (True, 0)

    # Advance past full window for user-a and user-b; stale keys are pruned.
    clock.advance(61.0)
    assert limiter.check_and_record("user-c", limit=2, window_seconds=60.0) == (True, 0)
    assert "user-a" not in limiter._buckets
    assert "user-b" not in limiter._buckets

    # limit <= 0 disables rate limiting.
    assert limiter.check_and_record("user-c", limit=0, window_seconds=60.0) == (True, 0)


@pytest.mark.anyio
async def test_vision_analyze_rate_limit_429_isolation_and_window_recovery(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    clock = _FakeClock(500.0)
    client, app, _cfg = await _make_app_client(
        tmp_path / "vision_ratelimit.db",
        allow_signup=True,
        jarvis_vision_rate_limit_per_minute=2,
    )
    app.state.vision_rate_limiter = SlidingWindowRateLimiter(clock=clock)

    llm_calls = 0
    reply_json = json.dumps(
        {
            "detected_kind": "general",
            "summary": "A coffee cup on a desk.",
            "extracted_text": "",
            "items": [],
        }
    )

    def _handle_llm(request: httpx.Request) -> httpx.Response:
        nonlocal llm_calls
        llm_calls += 1
        return httpx.Response(
            200,
            json={
                "candidates": [
                    {"content": {"role": "model", "parts": [{"text": reply_json}]}}
                ]
            },
        )

    monkeypatch.setattr(
        httpx,
        "AsyncClient",
        lambda **_kwargs: _REAL_ASYNC_CLIENT(transport=httpx.MockTransport(_handle_llm)),
    )

    payload = {
        "image_base64": JPEG_B64,
        "mime_type": "image/jpeg",
        "mode": "auto",
        "prompt": "Describe this image",
    }

    try:
        async with client:
            headers_a, _uid_a = await _setup_owner(client)
            reg_b = await client.post(
                "/api/v1/auth/register",
                json={
                    "email": "userb@example.com",
                    "username": "userb",
                    "password": "UserBPassword123!",
                },
            )
            assert reg_b.status_code == 201, reg_b.text
            headers_b = {"Authorization": f"Bearer {reg_b.json()['access_token']}"}

            for hdrs in (headers_a, headers_b):
                cfg_resp = await client.put(
                    "/api/v1/llm-configs/smart",
                    headers=hdrs,
                    json={
                        "provider": "gemini",
                        "model_name": "vision-stub-model",
                        "api_key": "demo-vision-key",
                    },
                )
                assert cfg_resp.status_code == 200, cfg_resp.text

            # User A: 2 requests succeed.
            r1 = await client.post("/api/v1/vision/analyze", headers=headers_a, json=payload)
            r2 = await client.post("/api/v1/vision/analyze", headers=headers_a, json=payload)
            assert r1.status_code == 200, r1.text
            assert r2.status_code == 200, r2.text
            assert llm_calls == 2

            # User A: 3rd request hits 429 RATE_LIMIT_EXCEEDED with Retry-After, LLM not called.
            r3 = await client.post("/api/v1/vision/analyze", headers=headers_a, json=payload)
            assert r3.status_code == 429, r3.text
            assert r3.json()["error"]["code"] == "RATE_LIMIT_EXCEEDED"
            assert "retry-after" in {k.lower() for k in r3.headers}
            assert int(r3.headers["Retry-After"]) >= 1
            assert llm_calls == 2

            # User B is unaffected by User A's rate limit.
            rb = await client.post("/api/v1/vision/analyze", headers=headers_b, json=payload)
            assert rb.status_code == 200, rb.text
            assert llm_calls == 3

            # After 60 seconds elapse, User A is permitted again.
            clock.advance(61.0)
            r4 = await client.post("/api/v1/vision/analyze", headers=headers_a, json=payload)
            assert r4.status_code == 200, r4.text
            assert llm_calls == 4
    finally:
        await app.state.db_engine.dispose()


@pytest.mark.anyio
async def test_scheduler_overlap_lock_skips_when_previous_tick_running(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    entered = asyncio.Event()
    release = asyncio.Event()
    tick_calls = 0

    class _DummySessionCtx:
        async def __aenter__(self) -> object:
            return object()

        async def __aexit__(self, *_args: object) -> None:
            return None

    async def _slow_run_due(_db: Any, _settings: Any) -> list[Any]:
        nonlocal tick_calls
        tick_calls += 1
        entered.set()
        await release.wait()
        return []

    monkeypatch.setattr(sched_mod, "run_due_scheduled_routines", _slow_run_due)

    shared_lock = asyncio.Lock()
    stop_1 = asyncio.Event()
    stop_2 = asyncio.Event()
    cfg = Settings(jarvis_env="test", jarvis_routine_scheduler_poll_seconds=5)

    task_1 = asyncio.create_task(
        routine_scheduler_loop(
            lambda: _DummySessionCtx(),
            cfg,
            stop_1,
            tick_lock=shared_lock,
        )
    )
    await asyncio.wait_for(entered.wait(), timeout=2.0)
    assert shared_lock.locked()

    # Second concurrent loop tick sees lock busy and skips without stacking.
    task_2 = asyncio.create_task(
        routine_scheduler_loop(
            lambda: _DummySessionCtx(),
            cfg,
            stop_2,
            tick_lock=shared_lock,
        )
    )
    await asyncio.sleep(0.05)
    stop_2.set()
    await asyncio.wait_for(task_2, timeout=2.0)
    assert tick_calls == 1

    release.set()
    stop_1.set()
    await asyncio.wait_for(task_1, timeout=2.0)
    assert tick_calls == 1


@pytest.mark.anyio
async def test_scheduler_concurrent_multi_worker_claim_executes_once(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    client, app, cfg = await _make_app_client(tmp_path / "sched_concurrent.db")
    try:
        async with client:
            headers, _uid = await _setup_owner(client)
            pref_resp = await client.patch(
                "/api/v1/preferences",
                headers=headers,
                json={
                    "timezone": "UTC",
                    "quiet_hours": {"enabled": False, "start": "22:00", "end": "07:00"},
                },
            )
            assert pref_resp.status_code == 200, pref_resp.text

            installed = await client.post(
                "/api/v1/routines/presets/morning_kickoff/install",
                headers=headers,
            )
            assert installed.status_code == 200, installed.text
            rid = installed.json()["id"]

        # Synchronize two workers so both observe the due routine before attempting atomic claim.
        real_get_pref = sched_mod.get_or_create_preference
        arrived = 0
        both_ready = asyncio.Event()

        async def _barrier_get_pref(db: Any, user_id: str) -> Any:
            nonlocal arrived
            pref = await real_get_pref(db, user_id)
            arrived += 1
            if arrived >= 2:
                both_ready.set()
            await asyncio.wait_for(both_ready.wait(), timeout=3.0)
            return pref

        monkeypatch.setattr(sched_mod, "get_or_create_preference", _barrier_get_pref)

        due_time = datetime(2026, 12, 23, 8, 5, tzinfo=UTC)

        async def _worker() -> list[Any]:
            async with app.state.db_session_factory() as db:
                return await run_due_scheduled_routines(db, cfg, now_utc=due_time)

        runs_a, runs_b = await asyncio.gather(_worker(), _worker())
        assert len(runs_a) + len(runs_b) == 1

        async with app.state.db_session_factory() as db:
            all_runs = (
                await db.execute(select(RoutineRun).where(RoutineRun.routine_id == rid))
            ).scalars().all()
            assert len(all_runs) == 1
    finally:
        await app.state.db_engine.dispose()


@pytest.mark.anyio
async def test_holdout_ics_ipv4_mapped_v6_credentials_and_redirect_limit(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    from fastapi import HTTPException

    from app.core.url_safety import validate_ics_url
    from app.services.calendar import _fetch_ics_with_safe_redirects

    for bad_url in (
        "http://[::ffff:127.0.0.1]/feed.ics",
        "http://[::ffff:169.254.169.254]/latest/meta-data/",
        "https://user:secret@calendar.example.com/feed.ics",
        "https://calendar.example.com/feed.ics\r\nX-Injected: 1",
    ):
        with pytest.raises(HTTPException) as exc_info:
            validate_ics_url(
                bad_url,
                allow_private=False,
                resolve_host=lambda _h: ["93.184.216.34"],
            )
        assert exc_info.value.status_code == 400
        assert exc_info.value.detail["code"] == "INVALID_ICS_URL"

    monkeypatch.setattr(
        "app.core.url_safety._default_resolve_host",
        lambda _host: ["93.184.216.34"],
    )

    hop_count = 0

    def _infinite_redirect(request: httpx.Request) -> httpx.Response:
        nonlocal hop_count
        hop_count += 1
        return httpx.Response(
            302,
            headers={"Location": f"https://calendar.example.com/hop-{hop_count}.ics"},
        )

    async with _REAL_ASYNC_CLIENT(transport=httpx.MockTransport(_infinite_redirect)) as client:
        with pytest.raises(HTTPException) as exc_info:
            await _fetch_ics_with_safe_redirects(
                client,
                "https://calendar.example.com/start.ics",
                allow_private=False,
                max_redirects=3,
            )
        assert exc_info.value.status_code == 503
        assert exc_info.value.detail["code"] == "CALENDAR_UPSTREAM_UNAVAILABLE"
        assert hop_count == 4


def test_holdout_rate_limiter_disabled_when_limit_zero() -> None:
    limiter = SlidingWindowRateLimiter()
    for _ in range(25):
        allowed, retry_after = limiter.check_and_record("user-1", limit=0, window_seconds=60.0)
        assert allowed is True
        assert retry_after == 0


@pytest.mark.anyio
async def test_validate_ics_url_async_does_not_block_event_loop() -> None:
    started = threading.Event()
    release = threading.Event()
    main_thread_id = threading.get_ident()
    resolver_thread_ids: list[int] = []

    def _slow_sync_resolve(_host: str) -> list[str]:
        resolver_thread_ids.append(threading.get_ident())
        started.set()
        release.wait(timeout=5.0)
        return ["93.184.216.34"]

    validate_task = asyncio.create_task(
        validate_ics_url_async(
            "https://slow.example.com/calendar.ics",
            allow_private=False,
            resolve_host=_slow_sync_resolve,
        )
    )

    ticks = 0
    while not started.is_set():
        await asyncio.sleep(0.01)

    for _ in range(3):
        assert not validate_task.done()
        ticks += 1
        await asyncio.sleep(0.01)

    release.set()
    resolved_url = await validate_task
    assert resolved_url == "https://slow.example.com/calendar.ics"
    assert ticks == 3
    assert resolver_thread_ids and resolver_thread_ids[0] != main_thread_id

    async def _async_resolve(_host: str) -> list[str]:
        await asyncio.sleep(0)
        return ["93.184.216.34"]

    async_url = await validate_ics_url_async(
        "https://async.example.com/calendar.ics",
        allow_private=False,
        resolve_host=_async_resolve,
    )
    assert async_url == "https://async.example.com/calendar.ics"


@pytest.mark.anyio
async def test_validate_ics_url_async_dns_cache_ttl_and_ssrf_guards(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    clear_dns_cache()
    clock = _FakeClock(100.0)
    monkeypatch.setattr("app.core.url_safety._dns_clock", clock)

    resolve_calls: list[str] = []

    def _counting_resolve(host: str) -> list[str]:
        resolve_calls.append(host)
        return ["93.184.216.34"]

    monkeypatch.setattr("app.core.url_safety._default_resolve_host", _counting_resolve)

    # First call resolves; second call within TTL hits cache.
    url1 = await validate_ics_url_async(
        "https://cached.example.com/feed.ics",
        allow_private=False,
        cache_ttl_seconds=30.0,
    )
    assert url1 == "https://cached.example.com/feed.ics"
    assert len(resolve_calls) == 1

    clock.now = 115.0
    url2 = await validate_ics_url_async(
        "https://cached.example.com/feed.ics",
        allow_private=False,
        cache_ttl_seconds=30.0,
    )
    assert url2 == "https://cached.example.com/feed.ics"
    assert len(resolve_calls) == 1

    # After TTL expires, resolver is invoked again.
    clock.now = 131.0
    url3 = await validate_ics_url_async(
        "https://cached.example.com/feed.ics",
        allow_private=False,
        cache_ttl_seconds=30.0,
    )
    assert url3 == "https://cached.example.com/feed.ics"
    assert len(resolve_calls) == 2

    # Clearing cache forces re-resolution.
    clear_dns_cache()
    url4 = await validate_ics_url_async(
        "https://cached.example.com/feed.ics",
        allow_private=False,
        cache_ttl_seconds=30.0,
    )
    assert url4 == "https://cached.example.com/feed.ics"
    assert len(resolve_calls) == 3

    # OSError failures are never cached.
    error_calls = 0

    def _failing_resolve(_host: str) -> list[str]:
        nonlocal error_calls
        error_calls += 1
        raise OSError("temporary DNS failure")

    monkeypatch.setattr("app.core.url_safety._default_resolve_host", _failing_resolve)
    for _ in range(2):
        with pytest.raises(HTTPException) as exc_err:
            await validate_ics_url_async(
                "https://broken.example.com/feed.ics",
                allow_private=False,
                cache_ttl_seconds=30.0,
            )
        assert exc_err.value.status_code == 400
        assert exc_err.value.detail["code"] == "INVALID_ICS_URL"
    assert error_calls == 2

    # Empty DNS results are never cached.
    empty_calls = 0

    def _empty_resolve(_host: str) -> list[str]:
        nonlocal empty_calls
        empty_calls += 1
        return []

    monkeypatch.setattr("app.core.url_safety._default_resolve_host", _empty_resolve)
    for _ in range(2):
        with pytest.raises(HTTPException) as exc_empty:
            await validate_ics_url_async(
                "https://empty.example.com/feed.ics",
                allow_private=False,
                cache_ttl_seconds=30.0,
            )
        assert exc_empty.value.status_code == 400
        assert exc_empty.value.detail["code"] == "INVALID_ICS_URL"
    assert empty_calls == 2

    # SSRF vectors remain rejected with 400 INVALID_ICS_URL.
    ssrf_urls = [
        "http://metadata.google.internal/computeMetadata/v1/",
        "http://169.254.169.254/latest/meta-data/",
        "http://127.0.0.1/cal.ics",
        "http://[::ffff:127.0.0.1]/cal.ics",
    ]
    for bad_url in ssrf_urls:
        with pytest.raises(HTTPException) as exc_ssrf:
            await validate_ics_url_async(bad_url, allow_private=False)
        assert exc_ssrf.value.status_code == 400
        assert exc_ssrf.value.detail["code"] == "INVALID_ICS_URL"

    # DNS resolving to private IP is rejected with 400 INVALID_ICS_URL.
    with pytest.raises(HTTPException) as exc_priv_dns:
        await validate_ics_url_async(
            "https://rebind.example.com/cal.ics",
            allow_private=False,
            resolve_host=lambda _h: ["10.1.2.3"],
        )
    assert exc_priv_dns.value.status_code == 400
    assert exc_priv_dns.value.detail["code"] == "INVALID_ICS_URL"

    # Redirect to metadata endpoint is rejected with 400 INVALID_ICS_URL.
    from app.services.calendar import _fetch_ics_with_safe_redirects

    def _redirect_metadata(_request: httpx.Request) -> httpx.Response:
        return httpx.Response(
            302,
            headers={"Location": "http://169.254.169.254/latest/meta-data/"},
        )

    async with _REAL_ASYNC_CLIENT(transport=httpx.MockTransport(_redirect_metadata)) as client:
        with pytest.raises(HTTPException) as exc_redir:
            await _fetch_ics_with_safe_redirects(
                client,
                "https://calendar.example.com/start.ics",
                allow_private=False,
            )
        assert exc_redir.value.status_code == 400
        assert exc_redir.value.detail["code"] == "INVALID_ICS_URL"

    clear_dns_cache()


@pytest.mark.anyio
async def test_holdout_validate_ics_url_async_coroutine_resolver_zero_ttl_and_capacity(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    from app.core import url_safety as url_safety_mod

    clear_dns_cache()

    async def _async_public(_host: str) -> list[str]:
        await asyncio.sleep(0)
        return ["93.184.216.34"]

    async def _async_private(_host: str) -> list[str]:
        await asyncio.sleep(0)
        return ["192.168.10.20"]

    async def _async_fail(_host: str) -> list[str]:
        await asyncio.sleep(0)
        raise OSError("async dns failure")

    assert (
        await validate_ics_url_async(
            "https://async-ok.example.com/cal.ics",
            allow_private=False,
            resolve_host=_async_public,
        )
        == "https://async-ok.example.com/cal.ics"
    )
    with pytest.raises(HTTPException) as exc_priv:
        await validate_ics_url_async(
            "https://async-priv.example.com/cal.ics",
            allow_private=False,
            resolve_host=_async_private,
        )
    assert exc_priv.value.status_code == 400
    assert exc_priv.value.detail["code"] == "INVALID_ICS_URL"

    with pytest.raises(HTTPException) as exc_fail:
        await validate_ics_url_async(
            "https://async-fail.example.com/cal.ics",
            allow_private=False,
            resolve_host=_async_fail,
        )
    assert exc_fail.value.status_code == 400
    assert exc_fail.value.detail["code"] == "INVALID_ICS_URL"

    # cache_ttl_seconds=0 bypasses cache completely.
    zero_ttl_calls = 0

    def _zero_ttl_resolver(_host: str) -> list[str]:
        nonlocal zero_ttl_calls
        zero_ttl_calls += 1
        return ["93.184.216.34"]

    monkeypatch.setattr(url_safety_mod, "_default_resolve_host", _zero_ttl_resolver)
    for _ in range(2):
        await validate_ics_url_async(
            "https://nocache.example.com/feed.ics",
            allow_private=False,
            cache_ttl_seconds=0.0,
        )
    assert zero_ttl_calls == 2

    # Cache capacity eviction keeps cache bounded at _DNS_CACHE_MAX_ENTRIES.
    clock = _FakeClock(500.0)
    monkeypatch.setattr(url_safety_mod, "_dns_clock", clock)
    monkeypatch.setattr(url_safety_mod, "_DNS_CACHE_MAX_ENTRIES", 2)
    monkeypatch.setattr(url_safety_mod, "_default_resolve_host", lambda _h: ["93.184.216.34"])

    for idx in range(3):
        clock.advance(1.0)
        await validate_ics_url_async(
            f"https://host{idx}.example.com/feed.ics",
            allow_private=False,
            cache_ttl_seconds=30.0,
        )
    assert len(url_safety_mod._DNS_CACHE) == 2
    clear_dns_cache()
