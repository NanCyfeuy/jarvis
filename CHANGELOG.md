# Changelog

All notable changes to JARVIS are documented in this file.

## [0.1.0] - 2026-12-06

Initial open-source release of **JARVIS — Personal AI Operating Layer** (Phase 1 Core).

### Added
- **Backend Core (`backend/`):**
  - Dual-mode database schema (11 core tables with `user_id` scoping) supporting zero-Docker SQLite and production PostgreSQL + `pgvector` via SQLAlchemy async + Alembic migrations.
  - Local authentication with First-Run Owner Setup, Argon2 password hashing, JWT access/refresh token rotation with replay rejection, and `ALLOW_SIGNUP=false` single-user default gate.
  - Hybrid BYOK multi-provider LLM configuration (`smart` and `fast` slots) for Gemini, OpenAI, Anthropic, OpenRouter, and keyless Ollama with Fernet encryption at rest, masked API responses, and `/test` connection probing.
  - Core productivity & memory REST APIs: Tasks, Reminders, Personal Memories, User Preferences, and aggregated Dashboard Summary.
  - Risk-tiered Autonomy Engine (Levels 0–4) with inline Action Proposals (`/approve` with payload override, `/reject`, idempotent `/undo`) and Audit Logs.
  - Deterministic Context Assembly + Conversational Orchestrator with 11 assistant tools and real-time Server-Sent Events (SSE) chat streaming (`POST /api/v1/conversations/{id}/messages`).
  - Runtime security guard refusing default/placeholder secrets outside `development`, strict integer validation for `autonomy_rules`, input trimming/email validation, and uniform JSON `500 INTERNAL_ERROR` responses.
  - Production `backend/Dockerfile` running `alembic upgrade head` automatically before starting `uvicorn`, plus `docker-compose.yml`.
  - Isolated cross-process HTTP/SSE smoke verification script (`backend/scripts/smoke_e2e.py`).
- **Mobile & Web Client (`mobile/`):**
  - Dual-mode Flutter design system (`Graphite Folio` dark + `Pocket Field Ledger` light) with persisted theme preference and Flutter Web target support (`mobile/web/`).
  - Auth & Server URL Gate with health/status probing, URL edit invalidation, and OS-backed secure token storage (`flutter_secure_storage`) with concurrent `401` refresh lock.
  - 4-Tab Command Center (`Home`, `Chat`, `Tasks`, `Profile`):
    - **Home:** Today's tasks, overdue indicators, upcoming reminders, pending Approval Cards, one-tap Undo strips, quick capture bar, and live `smart` slot status pill.
    - **Chat:** Streaming SSE conversation UI with auto-scroll, conversation switcher, inline Approval/Executed action cards, and structured `Fields`/`JSON` payload editor.
    - **Tasks & Reminders:** Full CRUD with custom date/time pickers, device-local timestamp display, and Android offline local notification sync (`flutter_local_notifications`).
    - **Profile:** Personal Memory CRUD/filter/search/toggle, BYOK AI slot editor & connection test, Autonomy Policy toggles (`4 <-> 3`), Audit Log viewer, theme toggle, and Sign Out.
- **Documentation (`docs/`, `README.md`, `PRODUCT.md`, `DESIGN.md`):**
  - Technical architecture (`docs/ARCHITECTURE.md`), Phase 1 API & UX specification (`docs/PHASE1_SPEC.md`), and UI design system & visual references (`docs/design/`).

### Verification
- Backend: `ruff check backend` clean, `pytest backend/tests` (36 passed), `backend/scripts/smoke_e2e.py` (`SMOKE_E2E: PASS`).
- Mobile/Web: `flutter analyze` clean (0 issues), `flutter test` (40 passed).
