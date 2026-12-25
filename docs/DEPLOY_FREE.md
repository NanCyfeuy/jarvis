# Free Cloud Deployment Guide (Render / Koyeb + Neon / Supabase + Gemini)

Deploy JARVIS backend on free cloud tiers without managing a VPS:

- **Database:** [Neon](https://neon.tech) or [Supabase](https://supabase.com) PostgreSQL (free tier)
- **LLM Provider:** [Google AI Studio](https://aistudio.google.com) Gemini API (free tier)
- **Backend Host:** [Render](https://render.com) (Blueprint via `render.yaml`) or [Koyeb](https://www.koyeb.com) (Docker)

## 1. Provision Free PostgreSQL (Neon or Supabase)

1. Create a free PostgreSQL project on **Neon** (recommended) or **Supabase**.
2. Copy the PostgreSQL connection string (for example:
   `postgresql://USER:PASSWORD@ep-example.us-east-2.aws.neon.tech/neondb?sslmode=require&channel_binding=require`).
3. No manual URL rewriting is required: JARVIS automatically converts `postgres://` and `postgresql://` to `postgresql+asyncpg://`, translates `sslmode`, `channel_binding`, and Supabase `pgbouncer` query parameters into `asyncpg` `connect_args` (including `statement_cache_size=0` when PgBouncer is enabled), and enables `pool_pre_ping=True` to handle Neon auto-suspend gracefully.

## 2. Get a Free Gemini API Key

1. Open [Google AI Studio](https://aistudio.google.com/apikey) and create an API key.
2. Default models configured in JARVIS:
   - Smart slot: `gemini-3.5-flash-lite`
   - Fast slot: `gemini-3.5-flash-lite`
3. You can supply the key via environment variables at deploy time or override/manage provider keys later inside the JARVIS mobile app (**Profile -> Advanced Settings -> AI Models**).

## 3. Deploy the Backend

### Option A: Render (Blueprint via `render.yaml`)

1. Push or fork this repository on GitHub.
2. In the Render dashboard, choose **New + -> Blueprint** and select the repository.
3. Render reads [`render.yaml`](../render.yaml) (`plan: free`, `backend/Dockerfile`, `dockerContext: ./backend`, `healthCheckPath: /health`) and auto-generates `JARVIS_JWT_SECRET` and `JARVIS_ENCRYPTION_KEY`.
4. Fill in the prompted `sync: false` environment variables:
   - `DATABASE_URL`: your Neon or Supabase PostgreSQL connection string
   - `JARVIS_LLM_SMART_API_KEY`: your Google AI Studio API key
   - `JARVIS_LLM_FAST_API_KEY`: your Google AI Studio API key (can be the same key)
5. Click **Apply** and wait for the Docker build and Alembic migrations (`alembic upgrade head`) to finish.

### Option B: Koyeb (Docker Service)

1. In the Koyeb dashboard, click **Create Web Service -> GitHub** and select this repository.
2. Configure the Docker build:
   - **Builder:** Dockerfile
   - **Dockerfile location:** `backend/Dockerfile`
   - **Build context / Work directory:** `backend`
   - **Port:** `8000` (the container binds to `${PORT:-8000}`)
   - **Health check path:** `/health`
3. Generate two strong random secrets locally:
   ```bash
   python -c "import secrets; print(secrets.token_urlsafe(48))"
   python -c "from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())"
   ```
4. Set environment variables in Koyeb:
   - `JARVIS_ENV=production`
   - `ALLOW_SIGNUP=false`
   - `JARVIS_CORS_ORIGINS=*`
   - `JARVIS_JWT_SECRET=<generated-jwt-secret>`
   - `JARVIS_ENCRYPTION_KEY=<generated-fernet-key>`
   - `DATABASE_URL=<your-neon-or-supabase-url>`
   - `JARVIS_LLM_SMART_PROVIDER=gemini`
   - `JARVIS_LLM_SMART_MODEL=gemini-3.5-flash-lite`
   - `JARVIS_LLM_SMART_API_KEY=<your-gemini-api-key>`
   - `JARVIS_LLM_FAST_PROVIDER=gemini`
   - `JARVIS_LLM_FAST_MODEL=gemini-3.5-flash-lite`
   - `JARVIS_LLM_FAST_API_KEY=<your-gemini-api-key>`
5. Deploy the service.

## 4. Verify the Deployment

Check the health endpoint on your public HTTPS URL:

```bash
curl https://<your-service-domain>/health
```

Expected response (HTTP `200`):

```json
{"status":"ok","version":"0.1.0","db":"postgresql"}
```

## 5. Build and Connect the Android APK

Build a release APK pointing at your deployed backend URL:

```bash
python mobile/tool/build_apk.py --release --dart-define=JARVIS_DEFAULT_SERVER_URL=https://<your-service-domain>
```

Install the generated APK (`mobile/build/app/outputs/flutter-apk/app-release.apk`) on your Android device:

1. Open JARVIS — because the APK was built with `--dart-define=JARVIS_DEFAULT_SERVER_URL=...`, it automatically detects and connects to your backend without manually typing the URL (tap **Change** only if you want to switch servers).
2. Complete the one-time **Owner Setup** form to create your account (subsequent public signups stay blocked while `ALLOW_SIGNUP=false`).

## Free-Tier Operational Notes

- **Cold Starts:** Render free web services spin down after ~15 minutes of inactivity; the first request after idle can take 30–60 seconds while the container and Neon compute wake up.
- **Database Auto-Suspend:** Neon suspends idle compute automatically. `pool_pre_ping=True` validates pooled connections before queries so stalled sockets recover cleanly.
- **Security:** Keep `JARVIS_ENV=production` and `ALLOW_SIGNUP=false` so startup security checks enforce strong secrets and block unauthorized registrations.
