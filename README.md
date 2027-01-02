# JARVIS

[![CI](https://github.com/NanCyfeuy/jarvis/actions/workflows/ci.yml/badge.svg)](https://github.com/NanCyfeuy/jarvis/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/NanCyfeuy/jarvis)](https://github.com/NanCyfeuy/jarvis/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A personal assistant for Android that keeps your day in one place: tasks, reminders, habits, classes, notes and money. Tell it what to do by typing or speaking, and it asks before anything that matters. Your data stays on your phone or on your own server.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/app-dark.png">
  <img src="docs/screenshots/app-light.png" alt="Six pages of the app: Home, the chat, the voice panel over another app, Plan, Habits and Money" width="820">
</picture>

## Install on Android

1. Download the APK from the [latest release](https://github.com/NanCyfeuy/jarvis/releases/latest). It needs Android 7.0 or later on a 64-bit ARM phone.
2. Open it, and choose to keep everything on this phone. No server and no account are needed.
3. For the chat and voice requests, connect an AI service in Settings: paste a key of Gemini, OpenAI, Anthropic or OpenRouter, or enter the address of your own Ollama. Everything else works without one.

The app speaks Indonesian and English. Make a backup in *Settings → Backup* before you change phones; it is one encrypted file.

**User guide:** [Bahasa Indonesia](docs/PANDUAN.md) · [English](docs/USER_GUIDE.md)

## What it does

**Assistant**
- Adds, changes and finds things in nearly every part of the app, by chat, by voice, or from a small panel over other apps.
- Shows every action as a card. Everyday ones can be undone, and deleting always asks first.
- Remembers what you allow it to remember. You can read, change and switch off each memory.
- Sees the photos that you send in the chat, reads receipts, notes and documents from them, writes a daily briefing, and runs routines that you put together.

**Day and study**
- A home page that you arrange: a list, tiles or one line by the clock, with your own sections.
- Tasks with steps, to-dos, reminders that ring while the app is closed, and a calendar by month or week with your own activities, also offline.
- Habits with streaks, symbols and colours of your own, workouts with the progress of each exercise, sleep, water, weight and a journal.
- Classes by semester, notes with photos, flash cards on the FSRS schedule, focus sessions, and grades with a target.
- Search over everything, a look back at the week, statistics that compare your days, and achievements.

**Money**
- Wallets, transfers, budgets, savings goals, recurring transactions, charts and a calendar, with CSV export.
- Debts, split bills, and subscriptions with a reminder before each payment.

**Around the app**
- Share text, links and pictures from other apps to JARVIS; a receipt or payment screenshot fills a money entry for you to check.
- Home screen widgets, a quick settings button, a sound for each kind of notification, and an app lock with fingerprint or PIN.
- Your activities can be kept in step with a calendar of the phone, which needs no Google sign-in. Optional connections to Google Calendar, Gmail, Google Drive and Notion use your own credentials.

## Privacy and control

- **On the phone** nothing is sent anywhere until you connect a service. The local server inside the app answers only the app.
- **Voice:** speech is turned into text by the speech service of the phone, which may use the internet.
- **AI service:** a question goes to the provider you chose, with the data that is needed for the answer. The text of the journal is sent only when you speak about the journal. With Ollama it stays on your own machine.
- **Levels of autonomy:** for each kind of action you choose whether JARVIS asks first or acts and offers *Undo*. After it has read a mail, a file, a page or an invitation, every change in the same answer needs your approval. All actions are listed in the history.
- **Keys** are encrypted, and the app shows only their last characters.

## Run your own server

The app contains the server, so this is only needed to use JARVIS on a server or in the browser, or to develop it.

### 1. Backend with SQLite, without Docker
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

### 2. Backend with Docker Compose (PostgreSQL)
```bash
cp .env.example .env
# Set strong POSTGRES_PASSWORD, JARVIS_JWT_SECRET, and JARVIS_ENCRYPTION_KEY in .env
docker compose up -d --build
```
The container automatically runs `alembic upgrade head` before starting `uvicorn`.

The server itself speaks plain HTTP. Before it can be reached from the internet, put it behind HTTPS, with a reverse proxy or a hosting service, or reach it through a private network such as Tailscale. The app warns before signing in to an `http://` address outside a private network.

### 3. Android app and web client (Flutter)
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

## Tests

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

## How it is built

```text
backend/     FastAPI server: SQLAlchemy, Alembic, SQLite or PostgreSQL
mobile/      Flutter app for Android, and a web client; the APK contains the backend
docs/        architecture, API, deployment
```

- [Architecture](docs/ARCHITECTURE.md)
- [API](docs/API.md) and [Finance API](docs/FINANCE_API.md)
- [On-device mode](docs/ON_DEVICE.md)
- [Free cloud deployment](docs/DEPLOY_FREE.md)
- [Signing the APK](docs/ANDROID_SIGNING.md)
- [Design system](DESIGN.md)
- [First product requirements](docs/ref/PRD.md), from before the first version
- [Changelog](CHANGELOG.md)

## Security

Please report a vulnerability in private, as described in [SECURITY.md](SECURITY.md).

## License

MIT, see [LICENSE](LICENSE).
