# On-Device Mode

## 1. Goal

JARVIS runs on one Android phone without a separate server. Data is stored on the phone. Tasks, reminders, finance, routines, and memory work offline. Chat, Google, Notion, and calendar links work when the phone is online. Syncing between devices is out of scope.

## 2. Approach

The existing FastAPI backend and SQLite run inside the app process through [`serious_python`](https://pub.dev/packages/serious_python) (Apache 2.0, embedded CPython 3.14). The Flutter client keeps using the same HTTP API, on `127.0.0.1`.

| Option | Result |
|---|---|
| **Embed the backend (chosen)** | One implementation of every rule; the backend tests keep covering it. Cost: slower cold start and a larger APK. |
| Rewrite the services in Dart | Probably starts faster (not measured), but duplicates about 10,500 lines of service code that would have to stay in step. |
| Offline cache only | Small change, but a server is still required. |

Measured on an Infinix X6853 (Android 16, 8 GB RAM, battery at 10%) with the unchanged backend in a test app:

| Measure | Result | Target |
|---|---|---|
| Server ready, first start after install | 5.7 s | 10 s |
| Server ready, later cold starts (median of 4) | 3.9 s | 3 s, **missed, accepted** |
| Memory (PSS) | 190 MB | 350 MB |
| Slowest median request | 71 ms | 100 ms |
| Test APK, arm64 | 64 MB | 100 MB |

Start times count from the moment Dart is ready. Two conditions are needed to reach them: packages are compiled to `.pyc` at build time (9.3 s without), and Alembic is only loaded when the set of migrations changed.

## 3. Two modes

The first screen offers **Use this phone** (default) and **Connect to a server**. Server mode stays as it is today. The mode is stored; server mode never starts Python.

Releases contain `arm64-v8a` only. 32-bit phones are no longer supported.

## 4. Start-up

1. Dart reads the keys from secure storage and creates them on the first run.
2. Dart starts Python with the settings in environment variables.
3. The launcher (`backend/app/on_device.py`) migrates the database if its schema is older than the app, creates the app key, binds a free port, and writes both to `server.json` in the app's private storage.
4. Dart waits for `/health`, showing a loading screen. The "free-tier server" hint is not shown in this mode.
5. If the server is not ready after 60 s, or Python fails, the screen shows the error with **Restart** and **Copy details**. The details hold no user data, keys, or tokens.

The interpreter runs once per process, so a guard prevents a second start. Migrations run on a copy that replaces the database at the end, so a failed or interrupted one leaves the data as it was.

## 5. Protecting the local port

Every app on the phone, and every web page open in its browser, can reach `127.0.0.1`.

- The server listens on `127.0.0.1` only, on a port the system picks at each start. Another app cannot occupy a known port and collect requests.
- The launcher creates a random app key at each start. Every request must carry it in the `X-Jarvis-App-Key` header; others get 403 before any route runs. `/health` and the OAuth callback are exempt; the callback is protected by its signed, single-use `state`.
- Cross-origin requests are refused in this mode.
- The JWT secret and the encryption key are kept in Android secure storage, not in a file.
- Android cloud backup is switched off for the app data, so the database does not leave the phone without the user's action.

The database file itself is protected by the Android app sandbox and device encryption, not by a password of its own.

## 6. Sign-in

There is no username or password in this mode. `POST /api/v1/auth/on-device`, available only in on-device mode and only with the app key, creates the owner on the first run and returns the tokens. The first run asks for an optional display name, which Profile can change; the time zone comes from the phone. Sign out and change password are hidden.

## 7. Alarms, routines, and recurring transactions

| Feature | While the app is closed |
|---|---|
| Reminders | Ring on time. They are Android alarm clocks, which do not need the server. Plain exact alarms are not enough: some phones hold them back while the app is frozen in the background. Up to 7 coming times are set per reminder; the background job and each app start add more. The notification has two buttons that work while the server is off: *Snooze 10 min* sets a new alarm on the phone, and *Done* is stored on the phone until the server runs again. |
| Recurring transactions | Recorded at the next background run or app start, with the right date. The server already catches up on missed dates. |
| Scheduled routines | A notification at the time of the routine opens the app, which runs it. Otherwise they run at the next background run or app start. |

The background job (WorkManager, already used) changes from 30 to 15 minutes, the shortest interval Android allows, and no longer requires a network in this mode. Android may delay it to save battery, so a routine can run late.

On a server, a routine more than 15 minutes late is skipped. In on-device mode a missed routine runs once if it is still the same day and the routine was not changed after its time.

Starting the server costs a few seconds of work, so most runs of the job do not. `POST /api/v1/routines/device-work` finishes what is due and answers with `next_wake_up_at`: the next routine, or the start of the next day. Until then the job ends at once. The app forgets that time whenever the user leaves it, because a routine may have changed.

The background job is a best effort. Measured on an Infinix X6853 (Android 16):

- While the app is still in memory, the job shares the running server and ends after a few seconds.
- When the app is closed, the battery saver of the phone delayed the job by more than two hours, or started the app and froze it after five seconds, before Python was running.
- An exact alarm rang within a second with the app closed.

Therefore the app sets one alarm per scheduled routine whenever the user leaves it, daily or for each of its weekdays, and removes them when the user returns. Routines inside the quiet hours get none, because the server holds them back.

## 8. Backup and restore

Losing or resetting the phone loses the data unless there is a backup file.

- **Export:** Settings → Backup writes one `.jarvisbackup` file to a place chosen in Android's save dialog, or hands it to the share sheet. It holds a consistent copy of the database, which includes the photos of the notes, and the encryption key, encrypted with a password the user chooses (Argon2 key derivation, authenticated encryption). A forgotten password cannot be recovered.
- **Restore:** offered on the first screen and in Settings. The file is checked completely before anything is replaced, and the current data is kept until the restored server has started. Backups from older versions are migrated; backups from newer versions are refused with a message.
- **Reminder:** the app shows a notice when the last backup that the user made or sent is older than 30 days. Automatic backups do not count, because they stay on the phone.
- **Automatic backup:** off until the user sets a password and picks a folder with Android's folder picker (`ACTION_OPEN_DOCUMENT_TREE`). The app keeps the access to that folder (`takePersistableUriPermission`), so it needs no storage permission. When the app is opened or comes back to the front and a backup is due (daily, weekly or monthly, by the calendar), it writes one a few seconds later. A closed app makes none, because background work is not reliable on phones (section 7). After a failure it tries again at the earliest an hour later, when the app is opened.
- **Files of the automatic backup:** `jarvis-auto-<date>-<time>.jarvisbackup`, the newest five in the chosen folder. The app deletes only names that it remembers having written there. The files stay after an uninstall, but the app then no longer knows the folder or the password. A lost or reset phone takes them along.
- **Copies outside the phone:** *Send a copy* opens the share sheet. The app remembers the date of the data in the newest copy that was handed over; it cannot check that the copy arrived, and says so. A file saved with the save dialog does not count as such a copy.
- **Moving from a server:** `uv run python scripts/make_backup.py <database> <new file>`, run in `backend/`, creates the same file from a SQLite server database that has exactly one account.

The file is encrypted with AES-256-GCM and an Argon2id key; `backend/app/services/backup.py` describes the layout. Sessions are left out. A restored backup is stored next to the database as `jarvis.db.restore`, and the next start swaps it in. The replaced data stays as `jarvis.db.replaced` until that start has succeeded and comes back if it fails. API keys and account credentials are encrypted again with the key of the new phone.

The password, the folder and the list of files of the automatic backup are one entry in the secure storage of the app, outside the database, so no backup holds them. Switching the automatic backup off deletes the password.

## 9. Online services

- **Language models:** unchanged, with the user's own API key.
- **Activities:** stored on the phone and usable offline. With Google sign-in, changes are sent and fetched when the calendar or *Today* is read; what was changed offline waits until then.
- **Calendar links (ICS) and Notion token:** unchanged.
- **Google sign-in:** the user's own OAuth client, entered in the app instead of in server settings. It has to be of the type *Desktop app*: Google supports the loopback redirect for that type and has [blocked it for Android clients](https://developers.google.com/identity/protocols/oauth2/resources/loopback-migration). The redirect uses the current port, and PKCE is added. The client is stored encrypted in the database, so a backup holds it. While the consent screen of the Google project has the status *Testing*, Google ends each sign-in after seven days. **To verify:** the full flow from the phone's browser back to the app.
- **Notion OAuth:** not offered in this mode; the token covers it.

## 10. Work packages

Each one is a separate pull request with tests and ends with a check on a phone.

1. **Core:** on-device mode in the backend (app key, local sign-in, launcher), first screen, start-up, packaging and CI build. Ends with a usable offline app.
2. **Background:** job without the interface, late routines, recurring transactions.
3. **Backup:** export, restore, moving from a server.
4. **Google sign-in.**

A release is only made after package 3, so that nobody keeps data in the app without a way to back it up.

## 11. Known limits

- About 4 s of loading when the app was fully closed.
- One phone, no sync.
- The app depends on `serious_python` and its Android builds of the Python packages. Versions are pinned.
- An uninstall deletes the data. The app says so on the backup screen.
