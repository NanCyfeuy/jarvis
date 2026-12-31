# JARVIS — Personal AI Operating Layer

[![CI](https://github.com/NanCyfeuy/jarvis/actions/workflows/ci.yml/badge.svg)](https://github.com/NanCyfeuy/jarvis/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/NanCyfeuy/jarvis)](https://github.com/NanCyfeuy/jarvis/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

JARVIS is an open-source, self-hostable personal AI assistant built as a mobile-first digital control center. It unifies conversational AI, hybrid personal memory, productivity workflows, connected workspace tools, personal finance, visual receipt/note extraction, and user-defined routines behind a risk-tiered supervised autonomy engine.

---

## Key Capabilities (`v0.10.0`)

- **On-Device Mode:** the Android app can run without a server: all data stays on the phone, it works offline, and an encrypted backup file moves it to another phone. See [On-Device Mode](docs/ON_DEVICE.md).

### Core Intelligence & Autonomy
- **Self-Hostable & Privacy-First:** Single-user default (`ALLOW_SIGNUP=false`) with `user_id`-scoped multi-tenant schema, Argon2 password hashing, JWT access/refresh rotation, and Fernet encryption at rest for API keys and OAuth tokens.
- **Dual-Mode Database:** Zero-Docker SQLite quick-start or production PostgreSQL + `pgvector` via Docker Compose and reversible Alembic migrations (`0001`–`0022`).
- **Multi-Provider BYOK LLM Adapter:** Supports **Google Gemini**, **OpenAI**, **Anthropic**, **OpenRouter**, and local keyless **Ollama** across `smart` and `fast` slots (text, tool calling, reasoning signatures, and multimodal image analysis).
- **Supervised Autonomy (Levels 0–4):** Low-risk explicit actions execute with one-tap **Undo**; destructive, batch, implicit memory, vision-extracted, and external write actions always require explicit confirmation via inline **Approval Cards** (`Approve` / `Edit` / `Reject`) with immutable **Audit Logs**.

### Personal Intelligence
- **Daily Briefing & Proactive Insights:** Timezone-aware daily briefings with caching, LLM narrative generation + deterministic fallback, `proactivity_level` controls, and cross-midnight `quiet_hours`.
- **Smart Personal Memory:** Local 64-dim hybrid retrieval (`BM25/IDF + cosine + tag + recency`), exact deduplication with undo safety, and explicit vs implicit memory gates.
- **On-Device Voice & Background Sync:** Zero-cost Android/Web Speech-to-Text (`speech_to_text`), Text-to-Speech (`flutter_tts`) with auto-read toggle, a quick voice button for the home screen and quick settings that answers in a panel over other apps, home screen widgets for the day, the next class and to-dos, Android scheduled local reminder alarms, and `WorkManager` periodic background sync.

### Connected Workspace
- **Google Calendar:** Dual-mode connector supporting OAuth2 Google Calendar REST v3 (read + approval-gated write) and read-only RFC 5545 `.ics` feeds, repeating events, a week view with overlaps, and the Home agenda.
- **Gmail Intelligence:** Search, read, and summarize inbox threads, extract deadlines/tasks strictly as `pending` proposals, and create drafts or send emails through CRLF-hardened Approval Cards.
- **Google Drive & Notion (Read-Only):** Search and read Docs/Slides/Sheets/text files in Google Drive and pages/blocks in Notion directly from Chat assistant tools.

### Personal Digital Control Center
- **Focus & Grades:** Focus sessions with breaks and study time by course, and grades with the weighted average, a target and a simulation of the final exam.
- **Habits, Workouts & Classes:** Habits with streaks and quiet reminders, workout plans with the progress of each exercise, a weekly class schedule by semester, and a page that looks back at the week.
- **Notes & Search:** Notes with lines to tick, photos, a course and a reminder, an AI summary on request, and one search over tasks, notes, flash cards, classes, grades, transactions, debts, subscriptions, habits, health and the journal.
- **Debts & Split Bills:** Who owes whom, payments in parts, and bills split evenly or by amounts. The money moves in a wallet only when that is chosen, and never counts as income or spending.
- **Subscriptions:** Next dates with a reminder, one touch to record a payment, and what they all cost per month and per year.
- **Journal:** A mood and a text for each day, and the month in colours. The AI provider gets the text only when the user asks about the journal in the chat.
- **Health:** Nights of sleep, glasses of water with a goal, and weight with a target of one's own, each usable alone and by voice.
- **App Lock:** Fingerprint, the lock of the phone, or a PIN of the app; nothing of the app is seen while it is locked, and nobody loses data over a forgotten PIN.
- **Flash Cards:** Decks with questions and answers, written by hand or made from a note by the AI model and corrected before they are stored, reviewed on the FSRS schedule without a connection.
- **Achievements:** A level and badges for what was really done, computed from the data; undone work gives its points back, and a break costs nothing.
- **Statistics:** Days after a long night, with a workout or of a weekend next to the others, with the number of days on both sides and no claim about a cause. Computed without AI; the assistant gets the summary on request.
- **Personal Finance:** Decimal-accurate (`Numeric(14, 2)`) expense/income tracking, deterministic auto-categorization, multiple wallets with transfers, custom categories, recurring transactions, statistics and a calendar, CSV export, monthly budgets with Daily Briefing alerts, savings goals, assistant tools, and a Home `Finance Snapshot` card.
- **Camera & Visual Input:** Snap or pick photos of receipts, notes, or documents (`JPEG`/`PNG`/`WEBP`, magic-byte verified, 5 MiB limit) from Chat or 1-tap `Scan Receipt` on Home to extract `pending` transactions, tasks, reminders, or memories.
- **User-Defined Routines & Scheduler:** Built-in idempotent presets (*Morning Kickoff*, *Evening Wrap-Up*, *Weekly Review*), custom multi-step pipelines across Tasks/Calendar/Gmail/Finance/Briefing, `dry_run` preview, `auto_execute` trusted automation vs approval gates, and an automatic `asyncio` server-side routine scheduler (`POST /api/v1/routines/run-due`).

---

## Architecture & Repository Layout

```text
Jarvis/
├── backend/                  # Python 3.12 FastAPI server (uv + SQLAlchemy + Alembic)
│   ├── app/
│   │   ├── api/v1/           # REST & SSE endpoints (auth, chat, tasks, finance, vision, routines, integrations)
│   │   ├── core/             # Settings, dual-mode DB, JWT & Fernet security
│   │   ├── models/           # SQLAlchemy ORM models
│   │   ├── schemas/          # Pydantic v2 contracts & validators
│   │   └── services/         # Domain logic, LLM adapter, Autonomy Engine, Routine Scheduler
│   ├── alembic/              # Reversible schema migrations (0001–0022)
│   ├── scripts/smoke_e2e.py  # Cross-process real HTTP/SSE end-to-end smoke check
│   └── tests/                # Pytest async test suite, on SQLite and PostgreSQL
├── mobile/                   # Flutter Android-first & Web client
│   ├── lib/                  # App (Today, Tasks, JARVIS chat, Habits, Finance, Settings)
│   └── test/                 # Flutter unit & widget test suite
├── docs/                     # Architecture, API spec, deploy guide, design assets, PRD
├── docker-compose.yml        # FastAPI + PostgreSQL (pgvector) production stack
├── render.yaml               # One-click Docker deployment blueprint
├── CHANGELOG.md              # Release history (v0.1.0 – v0.10.0)
└── .env.example              # Environment configuration template
```

---

## Quick Start

### 1. Backend (Zero-Docker SQLite Mode)
Requires **Python 3.12+** and [`uv`](https://docs.astral.sh/uv/).
```bash
cp .env.example .env
# Optional: set JARVIS_LLM_SMART_API_KEY in .env, or configure BYOK keys later in the mobile app
cd backend
uv sync
uv run alembic upgrade head
uv run uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
```
Verify the server is running:
```bash
curl http://localhost:8000/health
```

### 2. Backend (Production Docker Compose — PostgreSQL + pgvector)
```bash
cp .env.example .env
# Set strong POSTGRES_PASSWORD, JARVIS_JWT_SECRET, and JARVIS_ENCRYPTION_KEY in .env
docker compose up -d --build
```
The container automatically runs `alembic upgrade head` before starting `uvicorn`.

The server itself speaks plain HTTP. Before it can be reached from the internet, put it behind HTTPS, with a reverse proxy or a hosting service, or reach it through a private network such as Tailscale. The app warns before signing in to an `http://` address outside a private network.

### 3. Mobile & Web Client (Flutter)
Requires **Flutter 3.x** (Dart SDK `^3.11.5`). The Android app contains the backend, so that it can work without a server ([On-Device Mode](docs/ON_DEVICE.md)). Build it with `tool/build_apk.py`, which also needs [uv](https://docs.astral.sh/uv/) and a JDK; plain `flutter build apk` and `flutter run` fail for Android. It supports 64-bit ARM phones.
```bash
cd mobile
flutter pub get
flutter test
python tool/build_apk.py run        # Android phone
flutter run -d chrome               # Flutter Web
```
To build an Android release APK with a prefilled server URL:
```bash
cd mobile
python tool/build_apk.py --release --dart-define=JARVIS_DEFAULT_SERVER_URL=https://your-jarvis-host.example.com
```
Without a release key the APK is signed with the debug key of your machine. That works for your own phone. To give the APK to others, see [Signing the Android APK](docs/ANDROID_SIGNING.md).

---

## Verification & Testing

```bash
# Backend lint & test suite
uv run --project backend ruff check backend
uv run --project backend pytest backend

# The same suite on a PostgreSQL server; the user must be allowed to create databases
TEST_POSTGRES_URL=postgresql+asyncpg://user:password@localhost:5432/postgres uv run --project backend pytest backend

# Cross-process real HTTP/SSE end-to-end smoke test (uvicorn + temp SQLite + stub LLM)
uv run --project backend python backend/scripts/smoke_e2e.py

# Mobile static analysis & test suite
cd mobile
flutter analyze
flutter test
```

---

## Documentation
- [Technical Architecture](docs/ARCHITECTURE.md)
- [Phase 1 Specification & API Contract](docs/PHASE1_SPEC.md)
- [Finance API](docs/FINANCE_API.md)
- [On-Device Mode](docs/ON_DEVICE.md)
- [Free Cloud Deployment Guide](docs/DEPLOY_FREE.md)
- [Signing the Android APK](docs/ANDROID_SIGNING.md)
- [Changelog](CHANGELOG.md)
- [Product Requirements Document](docs/ref/PRD%20Jarvis.md)

## Security

Please report a vulnerability in private, as described in [SECURITY.md](SECURITY.md).

## License
MIT — see [LICENSE](LICENSE).
