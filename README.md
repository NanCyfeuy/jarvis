# JARVIS — Personal AI Operating Layer

JARVIS is an open-source, self-hostable personal AI assistant designed as a mobile-first digital control center. It unifies conversational AI, controlled personal memory, task & reminder management, and risk-tiered action approvals under full user control.

## Key Features (Phase 1 Core)
- **Self-Hostable & Privacy-First:** Single-user default (`ALLOW_SIGNUP=false`) with multi-tenant-ready schema (`user_id` scoping) and local JWT auth.
- **Dual-Mode Storage:** Zero-setup SQLite quick-start or production PostgreSQL + `pgvector` via Docker Compose.
- **Model Flexibility (BYOK):** Multi-provider adapter supporting Google Gemini, OpenAI, Anthropic, OpenRouter, and local Ollama with `smart` and `fast` model slots.
- **Supervised Autonomy:** Five-level permission model (Levels 0–4) with one-tap Undo for low-risk actions, Approval Cards for destructive/batch/implicit actions, and immutable audit logs.
- **Mobile-First Android Client:** Flutter app with 4-tab Command Center UX (`Home`, `Chat`, `Tasks`, `Profile`), SSE streaming responses, and offline-capable local scheduled reminders.

## Repository Layout
```text
Jarvis/
├── backend/             # Python 3.12 FastAPI server (uv + SQLAlchemy + Alembic)
├── mobile/              # Flutter Android-first client
├── docs/                # Technical architecture & specifications
│   ├── ARCHITECTURE.md
│   └── PHASE1_SPEC.md
├── docker-compose.yml   # FastAPI + PostgreSQL (pgvector) stack
└── .env.example         # Environment configuration template
```

## Quick Start (Zero-Docker SQLite Mode)

### 1. Backend
```bash
cp .env.example .env
cd backend
uv sync
uv run alembic upgrade head
uv run uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
```
Verify health endpoint:
```bash
curl http://localhost:8000/health
```

### 2. Production / Docker Compose (PostgreSQL + pgvector)
```bash
cp .env.example .env
# Edit .env to set strong POSTGRES_PASSWORD, JARVIS_JWT_SECRET, and JARVIS_ENCRYPTION_KEY
docker compose up -d --build
```

### 3. Mobile & Web Client (Flutter)
```bash
cd mobile
flutter pub get
flutter test
flutter run             # Android device / emulator
flutter run -d chrome   # Flutter Web
```

### 4. Cross-Process HTTP/SSE Smoke Verification
Runs an isolated end-to-end check against a real `uvicorn` process (`JARVIS_ENV=production`), a temporary Alembic-migrated SQLite database, and a local OpenAI-compatible stub server (Auth/JWT rotation, keyless Ollama BYOK, real HTTP SSE streaming + `create_task` tool execution, Undo, Dashboard summary, and Audit logs):
```bash
# From repository root
uv run --project backend python backend/scripts/smoke_e2e.py

# Or from backend/
cd backend
uv run python scripts/smoke_e2e.py
```

## Documentation
- [Technical Architecture](docs/ARCHITECTURE.md)
- [Phase 1 Specification & API Contract](docs/PHASE1_SPEC.md)
- [Free Cloud Deployment Guide (Render/Koyeb + Neon)](docs/DEPLOY_FREE.md)
- [Product Requirements Document](docs/ref/PRD%20Jarvis.md)

## License
MIT — see [LICENSE](LICENSE).
