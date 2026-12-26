# Product

<!-- impeccable:product-schema 1 -->

## Platform

android

## Users
Tech-savvy individuals and self-hosters who run JARVIS on their own server or VPS and want a private, daily personal AI assistant and productivity command center on Android without cloud vendor lock-in.

## Product Purpose
JARVIS is an open-source, self-hostable Personal AI Operating Layer that unifies conversational AI, task and reminder management, personal memory, and risk-tiered autonomous actions inside one mobile client connected to a user-owned FastAPI backend. Success means a user can glance at today's workload, approve or undo assistant actions in one tap, capture tasks or reminders through chat or manual controls, and inspect every memory and audit record transparently.

## Positioning
Unlike closed SaaS assistants or raw chat wrappers, JARVIS runs on a self-hosted backend with hybrid encrypted BYOK (Bring Your Own Key) multi-provider LLM routing (`smart` and `fast` slots across Gemini, OpenAI, Anthropic, OpenRouter, and Ollama), explicit Personal Memory lifecycle controls (`profile`, `persistent`, `contextual` with active toggles), and a Risk-Tiered Autonomy Engine (Level 4 auto-execution with one-tap Undo for safe single actions; Level 3 inline Approval Cards with Approve, Edit, and Reject for destructive, batch, or implicit-memory actions) backed by an immutable audit trail.

## Operating Context
- **Dual daily rhythm:** Used both for fast, one-handed checks throughout the day (morning/evening triage, quick chat entry, one-tap Approve/Undo) and for deeper planning sessions when opened fully (reviewing task lists, editing proposals, curating personal memory, configuring AI providers, and inspecting audit logs).
- **Self-hosted connection lifecycle:** First-run flow validates the user's server URL via `GET /health`, detects first-run owner setup vs login via `GET /api/v1/auth/status`, and stores JWT tokens securely on-device via Android Keystore (`flutter_secure_storage`).
- **Offline reminder reliability:** Scheduled reminders reconcile into local Android alarms (`flutter_local_notifications`) so alerts still fire without continuous internet connectivity or Firebase/FCM setup.

## Capabilities and Constraints
- **Navigation:** five tabs, with Settings behind the round button on Today.
  - Connection & Auth Gate (Server URL validation, First-Run Owner Setup, Login, optional Register when `ALLOW_SIGNUP=true`).
  - **Today:** ask or speak, approvals, schedule, nearest tasks, to-dos of the day, the planned workout, habits of the day.
  - **Tasks:** three parts. Tasks (three states, course, date given, deadline, note, steps, remembered filters), To-do (today and someday), Reminders (synced to Android alarms).
  - **JARVIS (chat):** Conversation drawer + new chat, live SSE streaming responses (`message_start`, `tool_status`, `token`, `action_executed`, `action_proposal`, `done`, `error`), inline Action Executed Cards (`Undo`) and Approval Cards (`Approve`, `Edit`, `Reject`).
  - **Habits:** two parts. Habits (list per day of the week, month calendar, streaks, reminders), Workouts (weekly plan, trainings with sets and reps or seconds, progress, reminders; never sent to an AI provider).
  - **Money:** transactions, wallets, budgets, statistics.
  - **Settings:** Personal Memory Manager (browse by category, search, active toggle, CRUD), BYOK AI Model Settings (`smart`/`fast` provider, model, custom `base_url`, masked API key, Test Connection), Autonomy Settings (per-action Level 3/4 toggle), Server URL, Audit Log Viewer, and Logout.
- **Explicit Phase 1 exclusions:** No voice STT/TTS (Phase 2), no semantic vector search UI (Phase 2), no push/WorkManager briefings (Phase 2), no Google Calendar/Gmail/Notion integrations (Phase 3).
- **Language:** Indonesian UI by default with English as an option in Settings; user chat, tasks, reminders, and memories support free-form Indonesian and English content.
- **Technical stack:** Flutter (Dart) mobile client (`mobile/`) communicating via REST + SSE with Python 3.12 FastAPI backend (`backend/`). Target Android viewports: `390x844` and `360x800`.

## Brand Commitments
- **Name:** JARVIS (open-source MIT project).
- **Voice:** Clear, calm, honest, and concise — never fabricates personal data, always distinguishes executed actions (with Undo) from pending approvals.

## Evidence on Hand
- Backend Phase 1 REST & SSE API implemented and verified (`backend/`, 31 passing tests covering Auth, BYOK LLM Configs, Tasks, Reminders, Memories, Preferences, Dashboard Summary, Autonomy Proposals, Audit Logs, and Multi-Provider SSE Chat).
- Architecture & API contract specifications: `docs/ARCHITECTURE.md`, `docs/PHASE1_SPEC.md`.
- No existing visual brand kit, custom icons, or customer testimonials yet; demonstration states must be realistic synthetic personal productivity data without invented claims.

## Product Principles
1. **Fast glance, deep control:** Surface today's priorities and pending approvals immediately on Home while keeping full editing, memory curation, and audit trails one tap away.
2. **Visible, reversible autonomy:** Users always know what JARVIS already did (with immediate Undo) versus what waits for explicit permission (Approve, Edit, Reject).
3. **Privacy and ownership first:** Self-hosted server URL, masked BYOK keys, active/inactive memory controls, and immutable audit logs are first-class features, never buried.
4. **Honest states over decoration:** Loading streams, running tools, unconfigured LLM slots, offline reminders, and empty lists communicate clearly without misleading chrome.
