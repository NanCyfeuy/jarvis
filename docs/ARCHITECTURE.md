# JARVIS — Technical Architecture Specification

## 1. System Overview

JARVIS is an open-source, self-hostable Personal AI Operating Layer built around a mobile-first Android client and a server-side orchestration backend.

### Core Architectural Properties
- **Self-Hostable & Zero-Vendor Lock-In:** Runs locally or on a personal server with zero mandatory third-party cloud dependencies.
- **Single-User Default, Multi-Tenant Ready:** Defaults to a single owner account (`ALLOW_SIGNUP=false`) while scoping every domain table by `user_id` to support multi-user deployment without schema rewrites.
- **Privacy-First:** Personal memories, tasks, reminders, audit trails, and encrypted provider keys remain on the user's own database.
- **Model Flexibility (BYOK):** Supports Gemini, OpenAI, Anthropic, OpenRouter, and local Ollama/OpenAI-compatible endpoints via a unified provider adapter with two configurable model slots (`fast` and `smart`).
- **Supervised Autonomy:** Enforces a five-level permission model (Levels 0–4) with risk-tiered defaults, explicit approval cards, undo support, and structured audit logging.

---

## 2. High-Level Architecture

```mermaid
flowchart TB
    subgraph Mobile["Client Layer (Flutter — Android First)"]
        UI["5-Tab UI: Today | Tasks | JARVIS | Habits | Money"]
        SSE["HTTP + SSE Stream Client"]
        LocalStore["Local Cache + Secure Storage (Android Keystore)"]
        Notif["Local Notification Scheduler (Exact Alarms)"]
    end

    subgraph Backend["Backend API & Orchestration Layer (Python FastAPI)"]
        Auth["Auth & Security (JWT Access/Refresh, First-Run Setup)"]
        API["REST + SSE API (/api/v1)"]
        Orch["Assistant Orchestrator (Context Builder, Tool Loop)"]
        Autonomy["Autonomy & Approval Engine (Levels 0-4, Undo, Audit)"]
        CoreSvc["Core Services (Tasks, Reminders, Memory, Preferences)"]
    end

    subgraph Intel["Intelligence Layer (BYOK Adapter)"]
        Router["Model Router (fast / smart slots)"]
        Providers["Gemini | OpenAI | Anthropic | OpenRouter | Ollama"]
    end

    subgraph Data["Data & Security Layer"]
        DB["Dual-Mode DB via SQLAlchemy + Alembic\n(SQLite Quick-Start | PostgreSQL + pgvector Prod)"]
        Vault["Fernet Encrypted Key Store (AES-128-CBC + HMAC)"]
    end

    UI --> SSE
    UI --> LocalStore
    UI --> Notif
    SSE <--> API
    API --> Auth
    API --> Orch
    API --> CoreSvc
    Orch --> Autonomy
    Orch --> Router
    Router --> Providers
    Autonomy --> CoreSvc
    CoreSvc --> DB
    Auth --> DB
    Router --> Vault
    Vault --> DB
```

---

## 3. Technology Stack

| Layer | Technology | Rationale |
|---|---|---|
| **Mobile Client** | Flutter (Dart) | Single codebase targeting Android first with smooth chat/dashboard UI, mature Android notification/storage/voice/camera plugins, and future iOS/Web portability. |
| **Backend Framework** | Python 3.12 + FastAPI + `uv` | Fast async HTTP & SSE streaming, first-class Pydantic v2 schema validation, strongest AI/LLM/MCP ecosystem, reproducible `uv` dependency management. |
| **ORM & Migrations** | SQLAlchemy 2.0 (async) + Alembic | Portable abstraction supporting both SQLite and PostgreSQL with versioned migrations. |
| **Database (Quick-Start)** | SQLite (`aiosqlite`) | Zero-setup local execution without Docker for quick evaluation and single-machine self-hosting. |
| **Database (Production)** | PostgreSQL 16 + `pgvector` (`docker-compose.yml`) | Full ACID concurrency, FTS + vector similarity search for semantic memory (Phase 2), and multi-user scalability. |
| **LLM Abstraction** | Provider-agnostic HTTP/SDK adapter (`httpx` / official OpenAI-compatible + Gemini + Anthropic adapters) | Clean control over streaming, tool calling, timeouts, and error normalization across cloud BYOK and local Ollama. |
| **Auth & Crypto** | Argon2/bcrypt password hashing, JWT (HS256) Access/Refresh tokens, Fernet symmetric encryption | Zero external auth dependency; credentials encrypted at rest and masked in API responses. |
| **Mobile Notifications** | `flutter_local_notifications` + `timezone` | Offline-capable scheduled reminders on Android with zero Firebase/FCM setup required for self-hosters. |

---

## 4. Monorepo Structure

```text
Jarvis/
├── backend/                  # Python FastAPI server (uv project)
│   ├── app/
│   │   ├── api/              # Versioned REST & SSE routers (/api/v1)
│   │   ├── core/             # Config, security, encryption, database setup
│   │   ├── models/           # SQLAlchemy ORM models
│   │   ├── schemas/          # Pydantic request/response DTOs
│   │   ├── services/         # Domain logic (tasks, reminders, memory, autonomy)
│   │   └── intelligence/     # LLM adapters, model router, tool definitions
│   ├── alembic/              # Database migration scripts
│   ├── tests/                # Pytest unit & integration tests
│   └── pyproject.toml
├── mobile/                   # Flutter Android-first application
│   ├── lib/
│   │   ├── core/             # API client, SSE parser, secure storage, theme
│   │   ├── features/         # auth, home, chat, tasks, profile (memory & settings)
│   │   └── shared/           # Reusable widgets (action/approval cards)
│   ├── test/                 # Flutter unit & widget tests
│   └── pubspec.yaml
├── docs/                     # Product & technical specifications
│   ├── ARCHITECTURE.md
│   └── PHASE1_SPEC.md
├── docker-compose.yml        # Production-ready FastAPI + PostgreSQL (pgvector)
├── .env.example              # Environment template (never commit .env)
└── README.md
```

---

## 5. Data Architecture

All domain entities include `id` (UUID string), `user_id` (UUID FK to `users.id`), `created_at`, and `updated_at` (UTC timestamps).

### Core Entities

| Table | Key Columns | Purpose |
|---|---|---|
| `users` | `id`, `email`, `username`, `password_hash`, `role` (`owner\|user`), `is_active` | Local user accounts; single owner on first-run setup. |
| `refresh_tokens` | `id`, `user_id`, `token_hash`, `expires_at`, `revoked_at` | Rotatable session management and remote logout. |
| `llm_configs` | `id`, `user_id`, `slot` (`fast\|smart`), `provider`, `model_name`, `base_url`, `encrypted_api_key`, `is_active` | Per-user hybrid BYOK configuration overriding server `.env` defaults. |
| `user_preferences` | `user_id`, `timezone`, `language`, `autonomy_rules_json`, `quiet_hours_json`, `proactivity_level` | Personalization, autonomy overrides, and notification boundaries. |
| `conversations` | `id`, `user_id`, `title`, `last_message_at` | Chat threads. |
| `messages` | `id`, `conversation_id`, `user_id`, `role` (`user\|assistant\|tool`), `content`, `metadata_json` | Message history including tool call traces and linked action cards. |
| `memories` | `id`, `user_id`, `category` (`profile\|persistent\|contextual`), `content`, `tags_json`, `is_active`, `source_message_id`, `embedding_json` (nullable; `vector` column in Postgres Phase 2) | Controlled personal memory with explicit lifecycle management. |
| `tasks` | `id`, `user_id`, `title`, `description`, `status` (`todo\|in_progress\|done\|archived`), `priority` (`low\|medium\|high\|urgent`), `due_at`, `project_tag`, `parent_task_id` | Productivity and task tracking, supporting milestone breakdowns. |
| `reminders` | `id`, `user_id`, `task_id` (nullable), `note_id` (nullable), `debt_id` (nullable), `recurring_id` (nullable), `title`, `remind_at`, `status` (`scheduled\|sent\|dismissed\|completed`), `recurrence_rule` | Scheduled reminders synced to Android local alarms; `recurrence_rule` repeats them daily, weekly, or monthly. |
| `classes` | `id`, `user_id`, `course`, `weekday` (1–7), `start_time`, `end_time` (local `HH:MM`), `place`, `note`, `remind_minutes`, `until` | Weekly classes shown between the calendar events; their reminders are local Android alarms. |
| `notes` | `id`, `user_id`, `title`, `body`, `course`, `is_pinned` | Notes as plain text, in which a line `- [ ]` can be ticked and a line `# ` is a heading. |
| `note_photos` | `id`, `note_id`, `mime_type`, `size`, `content` | Photos of a note. They lie in the database, so a backup of it holds them. |
| `bills` | `id`, `user_id`, `title`, `total`, `own_amount`, `currency`, `occurred_on`, `transaction_id` (nullable) | A bill that the user paid and split. The parts of the others are `debts`. |
| `debts` | `id`, `user_id`, `bill_id` (nullable), `person`, `direction` (`lent\|borrowed`), `amount`, `currency`, `note`, `occurred_on`, `promised_on`, `transaction_id` (nullable) | Money that somebody owes the user, or that the user owes. |
| `debt_payments` | `id`, `debt_id`, `amount`, `paid_on`, `transaction_id` (nullable) | What was given back. A debt is settled when the payments reach its amount. |
| `journal_entries` | `id`, `user_id`, `day` (unique per user), `mood` (1–5, nullable), `text` | How a day was. A day with neither has no row. The text is left out of briefings, notifications and widgets, and `read_journal` works only in a chat that speaks about the journal. |
| `sleep_entries` | `id`, `user_id`, `day` (unique per user), `start_time`, `end_time`, `minutes` | A night, on the day the user woke up. The times are local; `minutes` is counted when it is written, with the change of the clock in it. |
| `water_days` | `id`, `user_id`, `day` (unique per user), `glasses` | Glasses of a day, changed in one statement so that two requests at once both count. |
| `weight_entries` | `id`, `user_id`, `day` (unique per user), `kg` | One weight a day. |
| `health_settings` | `user_id`, `water_goal`, `weight_target` (nullable) | What the user aims for. Without a row the goal is 8 glasses and there is no target. |
| `finance_recurring_transactions` | `id`, `user_id`, `wallet_id`, `tx_type`, `amount`, `frequency`, `interval`, `start_date`, `next_due_date`, `is_active`, `is_subscription`, `remind_days` (nullable), `last_used_on` (nullable), … | Rules that write a transaction on every date. A subscription uses the same dates, but is written only when the user marks it as paid. |
| `card_decks` | `id`, `user_id`, `name`, `course` | Decks of flash cards. |
| `cards` | `id`, `deck_id`, `note_id` (nullable), `question`, `answer`, `due_at`, `reviews`, `reviewed_at`, `step`, `stability`, `difficulty`, `is_relearning` | Flash cards with what the FSRS schedule knows about each (`app/services/fsrs.py`). |
| `card_settings` | `user_id`, `remind_time` | When to remind of cards that wait. |
| `earned_badges` | `user_id`, `key`, `day` | Badges that were reached. Points and level are not stored; `app/services/achievement.py` computes them and holds the table of badges with their rules. |
| `action_proposals` | `id`, `user_id`, `conversation_id`, `action_type`, `risk_level`, `payload_json`, `status` (`pending\|approved\|rejected\|executed\|undone\|failed`), `result_json`, `undo_payload_json` | State machine for Level 2–4 actions, approvals, and undo rollbacks. |
| `audit_logs` | `id`, `user_id`, `actor` (`user\|assistant`), `action_type`, `target_type`, `target_id`, `status`, `details_json` | Immutable transparency log of all assistant actions and user decisions. |

---

## 6. Autonomy & Permission Engine

JARVIS enforces five autonomy levels across all tool invocations:

| Level | Name | Behavior |
|---|---|---|
| **0** | Observe | Read-only access to authorized data (`list_tasks`, `search_memories`). |
| **1** | Suggest | Text recommendation only; no state mutation or proposal record. |
| **2** | Prepare | Creates an `action_proposal` draft without executing. |
| **3** | Execute with Approval | Creates a `pending` `action_proposal` rendered as an interactive Approval Card (`Approve`, `Edit`, `Reject`). Executes only upon user confirmation. |
| **4** | Trusted Automation | Executes immediately, records an `executed` proposal with `undo_payload_json`, logs to `audit_logs`, and surfaces a one-tap **Undo** card. |

### Risk-Tiered Phase 1 Defaults (User-Configurable)

| Action Category | Default Level | Rationale |
|---|---|---|
| Read queries (`list_tasks`, `list_reminders`, `search_memories`) | Level 0 | Safe observation. |
| Single explicit create (`create_task`, `create_reminder`, explicit `save_memory`) | Level 4 (with Undo) | Low friction for daily capture; reversible via one-tap Undo. |
| Single update/complete (`update_task`, `complete_task`) | Level 4 (with Undo) | Reversible state change when explicitly requested. |
| Batch operations (`propose_task_breakdown`, multi-task edits) | Level 3 (Approval Card) | Prevents unwanted list clutter from large generated plans. |
| Implicit memory extraction (inferred from conversation without explicit request) | Level 3 (Approval Card) | Prevents memory pollution and inaccurate assumptions. |
| Destructive actions (`delete_task`, `delete_reminder`, `delete_memory`) | Level 3 (Approval Card) | Protects against accidental data loss. |
| External integrations (Phase 3: Calendar write, Gmail draft/send) | Level 2–3 (Always gated) | External side effects never execute silently by default. |

---

## 7. Intelligence Layer & Model Routing

### Dual-Slot Routing
- **`smart` slot:** Primary conversational response, complex reasoning, multi-step planning, and tool selection.
- **`fast` slot:** Lightweight background/auxiliary operations such as conversation title generation, implicit memory candidate extraction, and context summarization. Falls back to `smart` if unconfigured.

### Supported Providers (BYOK)
1. **Google Gemini** (native REST/SDK or OpenAI-compatible endpoint)
2. **OpenAI** (official API)
3. **Anthropic** (Messages API)
4. **OpenRouter** (OpenAI-compatible)
5. **Ollama / LM Studio / Local OpenAI-compatible** (custom `base_url`, API key optional)

### Hybrid Key Resolution Order
1. Active encrypted user configuration in `llm_configs` (configured via mobile Settings -> AI model).
2. Fallback to server `.env` variables (`JARVIS_LLM_SMART_*`, `JARVIS_LLM_FAST_*`).
3. If neither is configured, the API returns a structured `LLM_NOT_CONFIGURED` error prompting setup in Settings.

---

## 8. Security & Privacy Baseline

1. **Authentication:** Local account registration is disabled by default (`ALLOW_SIGNUP=false`). On a fresh database, `POST /api/v1/auth/setup` creates the single owner account and locks itself permanently once an owner exists.
2. **Token Storage:** Passwords hashed with Argon2id (or bcrypt). Short-lived JWT access tokens (15–30 min) + hashed refresh tokens stored in DB. Flutter stores tokens exclusively in `flutter_secure_storage` (Android Keystore).
3. **Secrets at Rest:** User-supplied LLM API keys are encrypted with Fernet using `JARVIS_ENCRYPTION_KEY` from server environment. API responses return only a masked suffix (e.g. `****7890`).
4. **Input & Tool Guardrails:** All tool arguments are validated against strict Pydantic schemas; `user_id` is injected exclusively from the verified JWT context (never trusted from LLM tool arguments).
5. **Auditability:** Every action execution, approval, rejection, and undo writes an immutable entry in `audit_logs`.
6. **App Lock:** An optional cover above the navigator of the Flutter app (`features/app_lock`). It hides the pages and does not encrypt them; the work behind it goes on. Every start is locked, and the time out of sight is the longest of three clocks, one of them `SystemClock.elapsedRealtime`. The PIN is stored as PBKDF2-HMAC-SHA256 with 100,000 rounds and a random salt in the secure storage, beside the number of wrong tries, which is written before a try is checked. The lock belongs to the phone and is not part of a backup.

---

## 9. Roadmap Evolution Compatibility

The Phase 1 architecture deliberately prepares clean extension points without over-engineering v1:
- **Phase 2 (Personal Intelligence):**
  - *Semantic Memory:* Add `pgvector` embeddings to `memories` and upgrade retrieval from keyword/tag matching to hybrid BM25 + cosine similarity.
  - *Voice Assistant:* Add STT/TTS abstraction on Flutter (on-device Android SpeechRecognizer/TTS or backend Whisper/cloud TTS) feeding the exact same `/conversations/{id}/messages` stream.
  - *Proactive Intelligence:* Add APScheduler/worker loop on backend + Android WorkManager periodic sync + pluggable push channel (`ntfy`, `UnifiedPush`, or optional `FCM`).
- **Phase 3 (Connected JARVIS):**
  - Add `oauth_connections` table (encrypted tokens) and connector plugins for Google Calendar, Gmail, Google Drive, and Notion wired into the existing Autonomy Engine.
- **Phase 4 (Personal Digital Control Center):**
  - Add Finance domain module, custom routines, and modular dashboard cards.
