# JARVIS — Phase 1 Technical Specification (Core MVP)

## 1. Phase 1 Scope Boundary

### Included in Phase 1
- **Backend API (FastAPI + SQLAlchemy + Alembic):**
  - Health check & version metadata.
  - Local auth with First-Run Owner Setup, JWT Access/Refresh tokens, and `ALLOW_SIGNUP` gate.
  - Dual-mode database support (SQLite default for zero-setup quick-start; PostgreSQL + `pgvector` via `docker-compose.yml`).
  - Multi-provider BYOK LLM adapter (Gemini, OpenAI, Anthropic, OpenRouter, Ollama) with `fast` and `smart` slots + hybrid `.env` / encrypted DB configuration.
  - Conversational AI with SSE streaming, tool-calling status events, and persistent conversation history.
  - Personal Memory CRUD (`profile`, `persistent`, `contextual`) with active toggle, keyword/recency retrieval, and implicit memory proposal extraction.
  - Task Management CRUD (status, priority, deadline, project tag, milestone breakdown proposal).
  - Reminder Management CRUD synced to Android local notifications.
  - Risk-tiered Autonomy & Action Approval Engine (`Approve`, `Edit`, `Reject`, `Undo`) + Audit Log.
  - User Preferences (autonomy level overrides, timezone, language, names, way of speaking, look of the app).
- **Mobile Client (Flutter — Android First):**
  - Server URL configuration + First-Run Setup / Login flow.
  - 4-Tab Navigation: **Home (Command Center)**, **Chat**, **Tasks**, **Profile (Memory & Settings)**.
  - Inline streaming chat with live tool execution status and interactive Action/Approval Cards.
  - Local scheduled notifications for reminders (`flutter_local_notifications`).

### Explicitly Excluded from Phase 1
- Voice STT/TTS interaction (Phase 2).
- Semantic vector embeddings / `pgvector` similarity search (Phase 2; schema column placeholder only).
- Daily briefing & background proactive notifications / FCM / ntfy push (Phase 2).
- Google Calendar, Gmail, Google Drive, Notion integrations (Phase 3).
- Personal Finance & Camera visual input (Phase 4).

---

## 2. Backend API Contract (`/api/v1`)

All protected endpoints require `Authorization: Bearer <access_token>`. Error responses follow a uniform JSON envelope:

```json
{
  "error": {
    "code": "STRING_ERROR_CODE",
    "message": "Human-readable description",
    "details": {}
  }
}
```

### 2.1 System & Auth

| Method | Path | Auth | Description |
|---|---|---|---|
| `GET` | `/health` | Public | Returns `{ "status": "ok", "version": "0.1.0", "db": "sqlite\|postgresql" }`. |
| `GET` | `/api/v1/auth/status` | Public | Returns `{ "needs_setup": bool, "allow_signup": bool }`. |
| `POST` | `/api/v1/auth/setup` | Public (only when `needs_setup=true`) | Creates initial owner account; returns access & refresh tokens. Returns `409` if owner already exists. |
| `POST` | `/api/v1/auth/register` | Public (only when `ALLOW_SIGNUP=true`) | Registers a standard user. Returns `403` when signup is disabled. |
| `POST` | `/api/v1/auth/login` | Public | Authenticates email/username + password; returns JWT pair. |
| `POST` | `/api/v1/auth/refresh` | Public (refresh token) | Rotates refresh token and issues new access token. |
| `POST` | `/api/v1/auth/logout` | Bearer | Revokes active refresh token. |
| `GET` | `/api/v1/auth/me` | Bearer | Returns current user profile. |
| `PATCH` | `/api/v1/auth/me` | Bearer | Changes `username` and/or `email`. Body: `{ "username"?, "email"?, "current_password" }`; unknown fields and `null` give `422`. Values are normalized as in registration. Sessions stay valid. Returns the user. |
| `POST` | `/api/v1/auth/password` | Bearer | Body: `{ "current_password", "new_password" }` (new: at least 8 characters). Revokes every refresh token of the user and returns a new token pair. Access tokens already issued stay valid until they expire. |

Account errors:

| Status | Code | When |
|---|---|---|
| `400` | `INVALID_CURRENT_PASSWORD` | `current_password` is wrong (not `401`, so the session is kept). |
| `400` | `PASSWORD_UNCHANGED` | The new password equals the current one. |
| `409` | `USER_ALREADY_EXISTS` | Registration or account update uses a taken identifier. |

Identifiers share one namespace because login accepts either: an email or username may not equal, ignoring case, the email or username of another user. Validation errors (`422`) never echo the submitted values, on any endpoint.

### 2.2 Dashboard Summary

| Method | Path | Description |
|---|---|---|
| `GET` | `/api/v1/dashboard/summary` | Returns today's tasks, overdue count, upcoming reminders (next 48h), pending action approvals count, and active memory count. |

### 2.3 Conversations & Streaming Chat

| Method | Path | Description |
|---|---|---|
| `GET` | `/api/v1/conversations` | Lists user conversations, most recent first: `last_message_at` (or `created_at` when there are no messages) `DESC`, then `created_at DESC`, `id DESC`. Paged with `limit` (1-200, default 50) and `offset`; returns `items` and `total`. |
| `POST` | `/api/v1/conversations` | Creates a new conversation (optional `title`). |
| `GET` | `/api/v1/conversations/{id}` | Returns conversation metadata and one page of messages in ascending `(created_at, id)` order: the newest `limit` (1-500, default 100), or those directly before the message given by `before`. `has_more` is true while earlier messages exist; `total_messages` counts all of them. A `before` that is not a message of this conversation returns `400 INVALID_CURSOR`. Every message has `actions`: what the assistant did or proposed there, with the present state and title. |
| `DELETE` | `/api/v1/conversations/{id}` | Deletes a conversation and its messages. |
| `POST` | `/api/v1/conversations/{id}/messages` | Sends a user message and responds with `text/event-stream` (SSE). |

#### SSE Event Protocol (`POST /api/v1/conversations/{id}/messages`)

| Event Name | Payload Shape | UI Behavior |
|---|---|---|
| `message_start` | `{ "conversation_id", "user_message_id", "assistant_message_id", "title" }` | Creates assistant placeholder bubble; updates the conversation title and moves the conversation to the top of the list. |
| `tool_status` | `{ "tool", "state": "running\|completed\|failed", "summary" }` | Shows non-blocking inline progress pill (e.g. `"Checking tasks..."`). |
| `token` | `{ "delta": "text chunk" }` | Appends streaming text to assistant bubble. |
| `action_executed` | `{ "proposal_id", "action_type", "summary", "can_undo": true, "result" }` | Renders inline confirmation card with **Undo**, plus **Edit** for a created task or reminder. `result` is the stored action result (`{ "task_id", "task" }` for `create_task`, `{ "reminder_id", "reminder" }` for `create_reminder`). |
| `action_proposal` | `{ "proposal_id", "action_type", "risk_level", "summary", "payload" }` | Renders inline **Approval Card** with **Approve**, **Edit**, and **Reject** buttons. |
| `done` | `{ "message_id", "usage": { "model", "prompt_tokens", "completion_tokens" } }` | Finalizes message state. |
| `error` | `{ "code", "message" }` | Displays clear error banner without losing user input. |

### 2.4 Action Proposals & Audit Trail

| Method | Path | Description |
|---|---|---|
| `GET` | `/api/v1/actions` | Lists proposals filterable by `status` (`pending`, `executed`, etc.). For an executed `create_task` or `create_reminder`, the title inside `result` is the present title of the object; if the object was deleted, it is the title stored at execution. |
| `POST` | `/api/v1/actions/{id}/approve` | Executes a `pending` proposal; accepts optional `payload_override` when user edits fields before approving. |
| `POST` | `/api/v1/actions/{id}/reject` | Marks a `pending` proposal as `rejected` and records audit entry. |
| `POST` | `/api/v1/actions/{id}/undo` | Reverts an `executed` Level 4 proposal using stored `undo_payload_json` (idempotent). |
| `GET` | `/api/v1/audit-logs` | Paginated audit trail of assistant and user actions. |

### 2.5 Tasks & Reminders

| Method | Path | Description |
|---|---|---|
| `GET` | `/api/v1/tasks` | Lists tasks with filters: `status`, `priority`, `project_tag`, `kind`, `due_before`, `overdue_only`. |
| `POST` | `/api/v1/tasks` | Creates a task. `kind` is `task` (default), `todo` for a small thing, or `someday` for one without a day. `given_on` is the current day unless it is sent; `completed_at` follows `status`. |
| `GET` | `/api/v1/tasks/{id}` | Gets single task with subtasks and linked reminders. |
| `PATCH` | `/api/v1/tasks/{id}` | Updates fields or transitions status. Finishing a task completes its reminders that do not repeat; reopening it sets those that are still to come again. |
| `DELETE` | `/api/v1/tasks/{id}` | Deletes task (and unlinks/deletes child reminders). |
| `GET` | `/api/v1/reminders` | Lists reminders filterable by `status`, time range, and `upcoming_hours`. |
| `POST` | `/api/v1/reminders` | Creates a reminder (`title`, `remind_at` ISO-8601 UTC, optional `task_id`, `note_id` or `debt_id`, optional `recurrence_rule`). |
| `GET` | `/api/v1/reminders/{id}` | Gets a single reminder, shaped like a list item including `next_occurrences`. `404 REMINDER_NOT_FOUND` when it is missing or belongs to another user. |
| `PATCH` | `/api/v1/reminders/{id}` | Updates time, title, repeat rule, or status (`dismissed`/`completed`). |
| `DELETE` | `/api/v1/reminders/{id}` | Deletes reminder. |
| `GET` | `/api/v1/habits` | Lists habits with `current_streak`, `best_streak` and the done days from `start` to `end` (this week by default), and the `today` and `timezone` they refer to. |
| `POST` | `/api/v1/habits` | Creates a habit (`name`, `icon`, `weekdays` 1–7 from Monday, `remind_time` `HH:MM` local, `share_with_ai`). |
| `PATCH` | `/api/v1/habits/{id}` | Updates a habit. |
| `DELETE` | `/api/v1/habits/{id}` | Deletes a habit with its marks. |
| `PUT` / `DELETE` | `/api/v1/habits/{id}/days/{YYYY-MM-DD}` | Marks a day as done, or takes the mark away. A coming day is refused with `400 HABIT_DAY_IN_FUTURE`. |
| `GET` | `/api/v1/classes` | Lists the weekly classes in the order of the week, and the `timezone` in which their days and times are meant. |
| `POST` | `/api/v1/classes` | Creates one class for each of `weekdays` (1–7 from Monday) and returns them as `items`: `course`, `start_time` and `end_time` `HH:MM` local, `place`, `note`, `remind_minutes` (0–180 before the start), `until` (last day), `semester_id` and `follows_semester`. A class with a semester takes place from its first to its last day (`since`, `until`), and has its reminder when `follows_semester` is set. Classes may overlap. |
| `PATCH` | `/api/v1/classes/{id}` | Updates a class (`weekday` for its day). An end that is not after the start is refused with `422 CLASS_END_BEFORE_START`. |
| `DELETE` | `/api/v1/classes/{id}` | Deletes a class. |
| `GET` | `/api/v1/weekly-summary` | Looks back at the week, Monday to Sunday in the zone of the user, that holds `week` (`YYYY-MM-DD`, today by default): `tasks` (`done`, `due_next`), `workouts` (`done`, `planned`, `extra`, `missed` names), `habits` (`percent` of the days on which they were due, `best`), `expenses` in the currency of the default wallet (`total`, seven `days`, `top_category`) and `next_week` with the open tasks due in the week after. A part without data is `null`. A coming week or one before 2000 is refused with `400 WEEK_OUT_OF_RANGE`. |
| `GET` | `/api/v1/achievements` | Computes the `points` and the `level` from the stored data: `points_by_kind` with what `each` is worth and how many there were this week, and all `badges` with `goal`, `progress` and `earned_on`. Badges that were reached since the last request are stored and stay. |
| `GET` | `/api/v1/statistics?period=month\|semester\|year` | Compares two kinds of days: with at least seven hours of sleep and less, with and without a workout, weekends and other days. The period ends with the day before the present one. Each of the `comparisons` has a `measure`, a `split`, the number of `days` and the `value` of both sides, and `is_clear`, by the rank test of Mann and Whitney. `value` is an average, or for `spending` the median by the rule of the finance statistics; it is `null` while one side has fewer than `least_days`. Days without a record are left out. The `sleep` split by workouts is that of the night after the day. |
| `POST` | `/api/v1/semesters` | Creates a semester: `name`, `start_day`, `end_day` (after the first day) and `remind_minutes`. `GET /api/v1/classes` lists them as `semesters`. |
| `PUT` | `/api/v1/semesters/{id}` | Replaces the fields of a semester. |
| `DELETE` | `/api/v1/semesters/{id}` | Deletes a semester with its classes. |
| `GET` | `/api/v1/notes` | Lists notes, pinned ones first, then the latest changed; filters `q` (every word must occur), `course`, `limit` and `offset`. An item has the `name` (title, or else the first line), a short `preview`, `ticks_done` of `ticks_total` and `photo_ids`, but not the text. |
| `POST` | `/api/v1/notes` | Creates a note: `title`, `body` (plain text, at most 100,000 characters; a line `- [ ] …` or `- [x] …` is one to tick), `course` and `is_pinned`. All are optional. |
| `GET` / `PATCH` / `DELETE` | `/api/v1/notes/{id}` | Reads a note with its `body`, updates it, or deletes it with its photos and reminders. |
| `POST` | `/api/v1/notes/{id}/photos` | Adds a photo (`image_base64`, `mime_type`: JPEG, PNG or WebP). At most 2 MB each, 20 for a note and 50 MB for a user. |
| `GET` / `DELETE` | `/api/v1/notes/{id}/photos/{photo_id}` | Returns the picture itself, or deletes it. |
| `POST` | `/api/v1/notes/{id}/summary` | Summarizes the text with the `fast` slot, or `smart` without one. Nothing is stored. `503 LLM_NOT_CONFIGURED` without a model. |
| `GET` | `/api/v1/debts` | Lists the debts (`direction` `lent` or `borrowed`, `amount`, `paid`, `remaining`, `payments`), open ones first, the `bills`, and per currency the `totals` still open. `today` is the day of the user. |
| `POST` | `/api/v1/debts` | Writes a debt down: `person`, `direction`, `amount`, optional `note`, `occurred_on`, `promised_on` and `wallet_id`. With a wallet the money also moves in it, as a transaction with `is_loan`. The same optional `id` twice is one debt. |
| `GET` / `PATCH` / `DELETE` | `/api/v1/debts/{id}` | Reads, changes or deletes a debt. When it has transactions, deleting needs `delete_transactions` (`true` or `false`), or it answers `409 DEBT_HAS_TRANSACTIONS`. The parts of a bill go with the bill. |
| `POST` | `/api/v1/debts/{id}/payments` | Records what was given back: `amount` (all that is left without one), `paid_on`, `wallet_id`, `id`. Never more than what is left. |
| `DELETE` | `/api/v1/debts/{id}/payments/{payment_id}` | Deletes a payment with its transaction. |
| `POST` | `/api/v1/debts/bills` | Splits a bill that the user paid: `title`, `total`, `shares` (`person`, and `amount` for everybody or for nobody), `own_amount`. Equal parts are rounded down to whole units and the user carries the rest; own amounts must add up. |
| `GET` / `DELETE` | `/api/v1/debts/bills/{id}` | Reads a bill with its `shares`, or deletes it with them; `delete_transactions` as above. |
| `GET` | `/api/v1/subscriptions` | Lists the subscriptions, the next date first and paused ones last, per currency the `totals` (`per_month`, `per_year`), and the recurring expenses that can become one (`candidates`). `needs_look` is true 60 days after `last_used_on`, or after it was added. |
| `POST` | `/api/v1/subscriptions` | Adds one: `name`, `amount`, `next_due_on`, optional `frequency`, `interval`, `wallet_id`, `category`, `remind_days` (0–30, rings at 9:00). The same optional `id` twice is one subscription. |
| `GET` / `PATCH` / `DELETE` | `/api/v1/subscriptions/{id}` | Reads, changes or deletes one; `is_active` pauses it. Its payments stay in the wallets. |
| `POST` | `/api/v1/subscriptions/{id}/paid`, `/skipped` | Settles the date `due_on` and goes on to the next one. *paid* writes the transaction. The same date twice is settled once; another date answers `409 SUBSCRIPTION_CHANGED`. |
| `DELETE` | `/api/v1/subscriptions/{id}/periods/{due_on}` | Takes back the last payment, with its transaction, or the last skip. |
| `POST` | `/api/v1/subscriptions/{id}/used` | Notes that the user still uses it. |
| `POST` | `/api/v1/subscriptions/adopt` | Turns the recurring expense `recurring_id` into a subscription. |
| `GET` | `/api/v1/journal?month=YYYY-MM` | The days of a month that have an entry (`mood`, `has_text`), `good_days` (a mood of 4 or 5) and `workouts_help`. That is true when, in the last 90 days, there are at least 10 days with a workout and 10 without, and the share of good days is at least 20 points higher with one. |
| `GET` / `PATCH` / `DELETE` | `/api/v1/journal/{day}` | Reads a day with `habits_done` and `tasks_done`, changes its `mood`, its `text` or both, or deletes its entry. A day to come answers `400 DATE_IN_FUTURE`. |
| `GET` | `/api/v1/health-log` | The nights of the last 30 days, the water of today with its `goal`, the weights of the last 365 days, `weight_target`, and `weight_change`: the latest weight against the one closest to 30 days before it, from 15 to 45 days, or `null`. |
| `POST` | `/api/v1/health-log/water` | Adds `change` glasses (1, or below zero to take some off) to `day` (today). A day holds 0 to 99, otherwise `400 TOO_MANY_GLASSES`. |
| `PUT` / `DELETE` | `/api/v1/health-log/sleep/{day}` | Writes the night that ended on this day with `start` and `end` as `HH:MM`, or deletes it. Equal times answer `400 SLEEP_WITHOUT_LENGTH`. |
| `PUT` / `DELETE` | `/api/v1/health-log/weight/{day}` | Writes `kg` (20 to 500) for this day, or deletes it. |
| `PATCH` | `/api/v1/health-log/settings` | Sets `water_goal` (1 to 30) or `weight_target`, which `null` takes away. |
| `GET` | `/api/v1/search` | Finds tasks, notes, classes, grades, transactions, debts, subscriptions, habits, days of the journal, `decks` (by name and course) and `cards` (by question and answer) that hold every word of `q`, whatever its case. In `health` it finds the latest night, water and weight by their names. A grade is found by its course, its semester or its whole letter. Each kind has at most `limit` `items` (20, up to 100) and the `total` found. |
| `GET` | `/api/v1/cards/decks` | Lists the decks of flash cards with the number of `cards` in each and of those `due` today, the `remind_time`, and in `days` how many cards wait on each of the next seven days if none is answered. |
| `POST` | `/api/v1/cards/decks` | Creates a deck: `name` and `course?`. |
| `GET` / `PATCH` / `DELETE` | `/api/v1/cards/decks/{id}` | Reads a deck with its cards, changes it, or deletes it with its cards. |
| `POST` | `/api/v1/cards/decks/{id}/cards` | Adds up to 50 cards, all or none: `items` with `question` and `answer` (4,000 characters each), and `note_id?`. A deck holds at most 2,000. |
| `PATCH` / `DELETE` | `/api/v1/cards/{id}` | Changes the text of a card, or deletes it. |
| `GET` | `/api/v1/cards/review` | Returns the cards due today, of all decks or of `deck_id`, the longest waiting first. Each has four `answers` with the `minutes` or `days` until it is asked again. |
| `POST` | `/api/v1/cards/{id}/answer` | Stores a `rating` (`again`, `hard`, `good`, `easy`) with the `asked_at` and the `reviews` of the review. The interval is the one that the review showed. `409 CARD_ALREADY_ANSWERED` for a second answer. |
| `PUT` | `/api/v1/cards/settings` | Sets `remind_time` (`HH:MM`), or `null` for no reminder. |
| `POST` | `/api/v1/cards/from-note/{note_id}` | Asks the `fast` slot, or `smart` without one, for up to 20 cards from the text of a note. Nothing is stored. |

The schedule of the cards is FSRS-6 with its default weights, a retention of 90 percent and no random part (`app/services/fsrs.py`). A new card is asked again after 1, 6 or 10 minutes, or after days with *Easy*; a forgotten one after 10 minutes. An interval of days ends at midnight in the user's time zone, so a card counts for the whole local day.

A streak counts days on which the habit is due; other days neither end it nor add to it, and today does not end it before the day is over.

#### Focus

| Method | Path | Description |
|---|---|---|
| `GET` | `/api/v1/focus` | The clock of the server (`now`), the `lengths` in minutes, the `session` that is open or ended last (`null` an hour after its end), and the `next` step. The time left follows from `ends_at`, or from `ends_at` minus `paused_at`; nothing has to run for a session to end. |
| `POST` | `/api/v1/focus/start` | Starts `kind` `focus` (with `task_id` and `course`, both optional) or the `break` that is due. Focus ends an open break. `409 FOCUS_RUNNING` while a session is open. |
| `POST` | `/api/v1/focus/pause`, `/resume`, `/stop`, `/restart` | Change the open session, else `409 FOCUS_NOT_RUNNING`. One that is stopped early counts its whole minutes; less than one leaves nothing. |
| `PUT` | `/api/v1/focus/lengths` | Sets `focus_minutes`, `break_minutes` and `long_break_minutes` from the next session on. |
| `GET` | `/api/v1/focus/stats` | The study time of the `period` `week`, `month` or `semester`: `minutes`, `buckets`, `courses` and `recent`, the work of a day with its `sessions`. A session counts for the local day on which it started. |
| `DELETE` | `/api/v1/focus/sessions/{id}` | Deletes a session that is over, so that its time no longer counts. `404 FOCUS_SESSION_NOT_FOUND` for an open one. |

#### Grades

| Method | Path | Description |
|---|---|---|
| `GET` | `/api/v1/grades` | The `average` weighted by credits, the `terms` with their `grades`, the `scale` and the `target`. A course in several semesters (`has_repeated_courses`) counts once in the average and its credits, with its best letter; each semester keeps its own average. Needed scores and averages are rounded up, so that they are enough. |
| `POST` | `/api/v1/grades` | Adds a course: `course`, `credits` (0 does not count), `semester_id`, `letter`, `target_letter` and `components` (`name`, `weight`, `score` or `null`). Weights that do not add up to 100 are refused, and so is a letter that is not in the scale (`400 GRADE_LETTER_UNKNOWN`). |
| `PATCH` / `DELETE` | `/api/v1/grades/{id}` | Updates or deletes a course. |
| `POST` | `/api/v1/grades/earlier` | Adds a semester with only `number`, `average` and `credits`. `PUT` and `DELETE` on `/api/v1/grades/earlier/{id}` change it. |
| `PUT` | `/api/v1/grades/scale` | Sets the letters, the best first, each with `points` (0 to 4) and `min_score` (0 to 100); `scale: null` brings back the usual one. `422 GRADE_SCALE_INVALID` unless both fall from letter to letter and the last starts at 0; `409 GRADE_LETTER_IN_USE` when a course has a letter that would go. |
| `PUT` / `DELETE` | `/api/v1/grades/target` | Sets the wanted `average` for the next `credits`, or for the courses without a letter when `credits` is `null`. The new letter of a course that is taken again then replaces the old one, so its credits count once. |

#### Workouts

| Method | Path | Description |
|---|---|---|
| `GET` | `/api/v1/workouts` | Lists workouts in their order, with the `today` and `timezone` they refer to. |
| `POST` | `/api/v1/workouts` | Creates a workout: `name`, `weekdays` (1–7 from Monday, may be empty), `remind_time` (`HH:MM` local) and `exercises` in the order of the training, each `{ exercise_id, target }`. |
| `PATCH` / `DELETE` | `/api/v1/workouts/{id}` | Updates a workout (`exercises` replaces the whole list), or deletes it. |
| `PUT` | `/api/v1/workouts/order` | Orders the workouts by `ids`; those left out come last. |
| `POST` | `/api/v1/workouts/plan` | Adds several workouts with their `exercises` in one step. A workout names an exercise by its position. An exercise whose name exists already is used again. |
| `GET` / `POST` | `/api/v1/exercises` | Lists exercises with their `last_result`, or creates one: `name`, `muscles`, `unit` (`reps` or `seconds`), `per_side`, `target`, `note`. |
| `PATCH` / `DELETE` | `/api/v1/exercises/{id}` | Updates an exercise, or deletes it and takes it out of every workout. |
| `GET` | `/api/v1/exercises/{id}/results` | Everything that was done of an exercise, newest first. |
| `GET` | `/api/v1/workout-sessions` | Lists trainings, newest first (`start`, `end`, `limit`), with their `total`. |
| `PUT` | `/api/v1/workout-sessions` | Stores a training: `workout_id`, `day`, `note` and all `entries` (`exercise_id`, `sets`, `amount`, `note`). It replaces the one of the same workout and day. `moved_from` names its earlier day. A coming day is refused with `400 WORKOUT_DAY_IN_FUTURE`. |
| `DELETE` | `/api/v1/workout-sessions/{id}` | Deletes a training. |

A `target` is `{ sets, min, max }`, where `max` may be `null`. In a workout, `null` means the target of the exercise. Trainings keep the names and units when their workout or exercise is deleted; the id is `null` then. Workouts are not part of the context of the assistant or the briefing; it reads them with `list_workouts`.

#### Repeating reminders

- **Rules:** `FREQ=DAILY|WEEKLY|MONTHLY`, optional `INTERVAL` (1-366), and `BYMONTHDAY` (1-31, monthly only). Any case, any part order, and an `RRULE:` prefix are accepted; the stored form is `FREQ`, `INTERVAL` (omitted when 1), `BYMONTHDAY`. A blank value means `null`; anything else returns `422`. An unsupported rule already stored stays readable and does not repeat.
- **Monthly day:** the server fills `BYMONTHDAY` from the local day of `remind_at`. A shorter month uses its last day (unlike RFC 5545, which skips it). When `remind_at` changes, the day is kept if the new local date is that day or the last day of a month too short for it; otherwise it is replaced.
- **Time zone:** repeats keep the local clock time in the user's preferred time zone (UTC when unset or unknown).
- **Next times:** every reminder has `next_occurrences`, at most 7 UTC times after now. It is `[remind_at]` for a future one-time reminder and `[]` when the status is not `scheduled`. Reading never changes a reminder, so a missed `remind_at` stays.
- **Finishing:** setting `completed` or `dismissed` on a scheduled repeating reminder moves `remind_at` to the first repeat after both now and `remind_at`, and keeps it `scheduled`. Other changes in the same request apply first; sending `recurrence_rule: null` with it finishes the reminder.
- **Upcoming:** Home, the briefing, the chat context, and `upcoming_hours` include a missed repeating reminder whose next repeat is in the window, ordered by next time.

### 2.6 Personal Memory

| Method | Path | Description |
|---|---|---|
| `GET` | `/api/v1/memories` | Lists memories with optional `category`, `is_active`, and `q` keyword query. |
| `POST` | `/api/v1/memories` | Manually adds a memory (`category`, `content`, `tags`). |
| `PATCH` | `/api/v1/memories/{id}` | Edits content, category, tags, or toggles `is_active`. |
| `DELETE` | `/api/v1/memories/{id}` | Permanently deletes a memory. |

### 2.7 Preferences & LLM Configuration

| Method | Path | Description |
|---|---|---|
| `GET` | `/api/v1/preferences` | Returns user preferences and autonomy level map. |
| `PATCH` | `/api/v1/preferences` | Updates timezone, language, or autonomy rules per action category. `assistant_name` and `user_address` are one line of at most 24 characters or `null`; `speaking_style` is `relaxed`, `formal`, `short` or `null`; `look` holds what the client stores about its look, as names with texts, and is replaced as a whole. |
| `GET` | `/api/v1/llm-configs` | Lists `fast` and `smart` slot status (provider, model, `base_url`, masked key, source `db\|env\|unconfigured`). |
| `PUT` | `/api/v1/llm-configs/{slot}` | Saves/updates encrypted provider config for `fast` or `smart`. |
| `DELETE` | `/api/v1/llm-configs/{slot}` | Removes DB override for slot (reverts to `.env` fallback). |
| `POST` | `/api/v1/llm-configs/{slot}/test` | Executes a minimal ping prompt to verify connectivity and credentials, once and without retries. With a configuration in the body, that one is tried and not stored. A failure has a `reason`: `key`, `refused`, `quota`, `network`, `model`, `busy` or `other`. |

---

## 3. Assistant Tool Specifications (Phase 1)

| Tool Name | Autonomy Default | Input Summary | Output / Side Effect |
|---|---|---|---|
| `list_tasks` | Level 0 | `status?`, `priority?`, `overdue_only?`, `limit?` | Returns matching user tasks. |
| `create_task` | Level 4 (Undo) | `title`, `description?`, `priority?`, `due_at?`, `project_tag?`, `kind?`, `given_on?` | Persists task immediately + returns undoable `action_executed`. |
| `update_task` | Level 4 (Undo) | `task_id`, partial fields | Updates task + stores previous state in `undo_payload_json`. |
| `delete_task` | Level 3 (Approve) | `task_id`, `reason` | Creates `pending` proposal; executes only after user approves. |
| `propose_task_breakdown` | Level 3 (Approve) | `project_title`, `tasks[]` | Creates single batch `pending` proposal for multiple tasks. |
| `list_habits` | Level 0 | none | Returns the habits the user shares with the assistant. |
| `mark_habit` | Level 4 (Undo) | `habit_id`, `day?`, `done?` | Marks a shared habit as done or not done. |
| `get_study_time` | Level 0 | `period?` | Returns the study time of a period and the open session. |
| `start_focus` | Level 4 (Undo) | `task_id?`, `course?` | Starts a focus session. |
| `list_grades` | Level 0 | none | Returns the grades, the averages, the scale and the target. |
| `set_grade` | Level 3 (Approve) | `course`, `letter`, `credits?`, `semester?` | Stores the letter of a course, which must be in the scale. |
| `list_classes` | Level 0 | `day?` | Returns the weekly classes, or those that take place on a day. |
| `list_reminders` | Level 0 | `status?`, `upcoming_hours?` | Returns scheduled reminders. |
| `create_reminder` | Level 4 (Undo) | `title`, `remind_at`, `task_id?`, `note_id?`, `debt_id?`, `recurrence_rule?` | Persists reminder + emits `action_executed` so Flutter schedules local alarm. |
| `delete_reminder` | Level 3 (Approve) | `reminder_id`, `reason` | Creates `pending` proposal. |
| `list_notes` | Level 0 | `query?`, `course?`, `limit?` | Returns matching notes with a short part of their text. |
| `read_note` | Level 0 | `note_id` | Returns the text of a note, at most 20,000 characters. |
| `create_note` | Level 4 (Undo) | `title`, `body?`, `course?`, `is_pinned?` | Writes a note. |
| `update_note` | Level 4 (Undo) | `note_id`, `add_text?`, `title?`, `course?`, `is_pinned?` | Adds text at the end or changes the other fields; it cannot replace the text. |
| `delete_note` | Level 3 (Approve) | `note_id`, `reason` | Creates `pending` proposal. A note that had photos cannot be brought back. |
| `list_debts` | Level 0 | `include_settled?` | Returns the debts, bills and totals. |
| `create_debt` | Level 4 (Undo) | `person`, `direction`, `amount`, `note?`, `occurred_on?`, `promised_on?`, `wallet?` | Writes a debt down. Nobody gets a message. |
| `record_debt_payment` | Level 4 (Undo) | `debt_id`, `amount?`, `paid_on?`, `wallet?` | Records a payment, of all that is left without an amount. |
| `split_bill` | Level 4 (Undo) | `title`, `total`, `shares`, `own_amount?`, `occurred_on?`, `wallet?` | Splits a bill that the user paid. |
| `delete_debt` | Level 3 (Approve) | `debt_id`, `delete_transactions?`, `reason?` | Creates `pending` proposal. Asks first what happens with the transactions. Cannot be undone. |
| `list_subscriptions` | Level 0 | — | Returns the subscriptions and their totals. |
| `create_subscription` | Level 4 (Undo) | `name`, `amount`, `frequency`, `next_due_on`, `interval?`, `wallet?`, `remind_days?` | Adds a subscription. |
| `mark_subscription` | Level 4 (Undo) | `subscription_id`, `action` (`paid`, `skipped`, `used`, `paused`, `resumed`) | Marks the next date, the use or a pause. |
| `read_journal` | Level 0 | `start?`, `end?` | Returns moods and texts of at most 31 days. Offered and carried out only when one of the last three messages of the user speaks about the journal or the mood. |
| `write_journal` | Level 4 (Undo) | `day?`, `mood?`, `text?` | Sets the mood and adds the text below what is there, without returning that. |
| `get_health` | Level 0 | none | Returns two weeks of sleep, the water of today and the last ten weights, with the target of the user. The model is told to add no judgment, advice or target. |
| `log_water` | Level 4 (Undo) | `glasses?` | Adds glasses to today. |
| `log_sleep` | Level 4 (Undo) | `start`, `end`, `day?` | Writes a night in place of the one that is there. |
| `log_weight` | Level 4 (Undo) | `kg`, `day?` | Writes a weight in place of the one that is there. |
| `list_workouts` | Level 0 | none | Returns the workouts, the library of exercises with their last result, and the last ten trainings. |
| `record_workout` | Level 4 (Undo) | `workout?`, `exercises?` (`name`, `sets`, `amount`, `unit?`, `note?`, `is_new?`), `day?`, `note?` | Adds exercises to the training of the day. A workout without exercises is recorded as planned. |
| `create_workout` | Level 4 (Undo) | `name`, `weekdays?`, `remind_time?`, `exercises?` | Plans a workout. Exercises that the library does not have are added to it. |
| `update_workout` | Level 4 (Undo) | `workout`, `name?`, `weekdays?`, `remind_time?`, `exercises?`, `remove_exercises?` | Changes a workout; exercises that are not named stay. |
| `create_habit` | Level 4 (Undo) | `name`, `weekdays?`, `remind_time?` | Adds a habit that is shared with the assistant. |
| `update_habit` | Level 4 (Undo) | `habit`, `name?`, `weekdays?`, `remind_time?` | Changes a shared habit. |
| `add_classes` | Level 3 (Approve) | `classes[]`, `semester?` | One proposal for a whole timetable, in the semester that runs or comes next. |
| `update_class` | Level 4 (Undo) | `class`, partial fields, `semester?` | Changes one weekly class. |
| `update_transaction` | Level 3 (Approve) | `transaction_id`, partial fields | The proposal holds the new values and, under `before`, the old ones. |
| `control_focus` | Level 4 (Undo) | `action` (`pause`, `resume`, `stop`) | Changes the open session. Undo works until the session has moved on. |
| `update_reminder` | Level 4 (Undo) | `reminder`, `title?`, `remind_at?`, `recurrence_rule?` | Changes a reminder, except one that follows a subscription. |
| `update_debt` | Level 3 (Approve) | `debt`, `person?`, `amount?`, `note?`, `occurred_on?`, `promised_on?` | Corrects a debt and its transaction. |
| `update_subscription` | Level 3 (Approve) | `subscription`, partial fields | Changes a subscription and its reminder. |
| `update_flash_cards` | Level 4 (Undo) | `card_id`, `question?`, `answer?`, or `deck`, `name?`, `course?` | Becomes the action `update_card` or `update_card_deck`. |
| `set_grade_target` | Level 4 (Undo) | `average`, `credits?` | Sets the target of the average; 0 takes it away. |
| `delete_item` | Always approve | `kind` (`habit`, `class`, `workout`, `subscription`, `flash_card`, `deck`, `grade`, `journal`, `sleep`, `weight`), `item` | Creates a `pending` proposal of the type `delete_<kind>`, which says what is lost. It can be undone, except for a journal entry and a deck of more than 500 cards. |
| `list_card_decks` | Level 0 | none | Returns the decks of flash cards and how many cards are due. |
| `read_card_deck` | Level 0 | `deck_id`, `limit?` | Returns the cards of a deck with their IDs, at most 200. |
| `add_cards` | Level 3 (Approve) | `deck`, `cards`, `course?`, `note_id?` | Adds cards to the deck of this name, which is made if there is none. The proposal holds the cards. |
| `get_achievements` | Level 0 | none | Returns the level, the points and the badges, without those of habits unless every habit is shared. |
| `get_statistics` | Level 0 | `period?` | Returns the comparisons that have enough days. The mood is left out unless one of the last three messages of the user speaks about the journal or the mood, and habits unless every habit is shared. |
| `search_memories` | Level 0 | `query`, `category?`, `limit?` | Keyword + recency search across active memories. |
| `save_memory` | Level 4 if explicit; Level 3 if implicit | `category`, `content`, `tags?`, `explicit: bool` | Direct save + Undo when explicitly requested; Approval Card when inferred. |
| `delete_memory` | Level 3 (Approve) | `memory_id`, `reason` | Creates `pending` proposal. |

- **Names:** a tool that takes a name or an ID refuses a name that fits several things and returns them with their IDs, so that the assistant asks which one is meant.
- **Deleting:** every action whose type starts with `delete_` creates a proposal at any level.
- **Text of others:** after a tool that reads mails, files, pages, invitations or runs a routine, every change in the same turn needs approval, whatever its level.

---

## 4. Context Assembly & Memory Lifecycle (Phase 1)

On every chat turn, the Orchestrator constructs the LLM prompt in deterministic order:
1. **System Core Instructions:** JARVIS persona, honesty rules (never fabricate personal data), autonomy protocol, current UTC + user local timestamp.
2. **Active Profile Memory:** All active `profile` memories (capped at concise token budget).
3. **Relevant Persistent & Contextual Memories:** Top-K active memories matched via keyword extraction / FTS + most recent contextual items.
4. **Active Workload Snapshot (Compact):** Count of overdue tasks, top 5 due-soon tasks, and upcoming 24h reminders.
5. **Recent Conversation History:** Sliding window of recent turns in the current conversation.

After the assistant responds, an asynchronous `fast`-slot pass checks if the user shared durable personal facts not already stored; if found, it creates a Level 3 `save_memory` proposal rather than silently persisting.

---

## 5. Flutter Mobile Client Specification

### 5.1 Screens & Navigation
1. **Connection & Auth Gate:**
   - Server URL input (persisted locally, validated via `GET /health`).
   - Checks `GET /api/v1/auth/status`: shows **First-Run Owner Setup** when `needs_setup=true`, otherwise **Login** (plus **Register** link only if `allow_signup=true`).
2. **Tab 1 — Home (Command Center):**
   - Context-aware greeting + quick chat entry bar.
   - Pending Approvals banner/cards (direct Approve/Reject from Home).
   - Today's Tasks & Overdue indicator.
   - Upcoming Reminders list.
3. **Tab 2 — Chat:**
   - Conversation switcher drawer + "New Chat" button.
   - Streaming markdown message list with inline tool status indicators.
   - Interactive **Action Executed Card** (`Undo`) and **Approval Card** (`Approve`, `Edit`, `Reject`).
4. **Tab 3 — Tasks:**
   - Segmented switch between **Tasks** and **Reminders**.
   - Filter chips (`All`, `Todo`, `Overdue`, `Done`) + manual `+` creation modal.
   - Direct checkbox completion and swipe/button delete.
5. **Tab 4 — Profile:**
   - **Personal Memory Manager:** Browse by category (`Profile`, `Persistent`, `Contextual`), search, toggle active/inactive, add, edit, delete.
   - **AI Model Settings:** Configure `smart` and `fast` provider, model ID, optional custom `base_url`, API key, and "Test Connection".
   - **Autonomy Settings:** Toggle each action category between `Approve` (Level 3) and `Auto + Undo` (Level 4).
   - **Server & Account:** Account card (username, email, Edit Account, Change Password), current server URL, Audit Log viewer (50 entries per page, "Load more"), Logout.

### 5.2 Reminder Local Notification Sync
- Whenever Flutter fetches `/api/v1/reminders` (app launch, Home refresh, Tasks tab) or receives an `action_executed` / approved `create_reminder` event, it reconciles local Android scheduled notifications (`flutter_local_notifications`) by reminder ID, scheduling one notification for each time in `next_occurrences`.
- Dismissing or deleting a reminder cancels its corresponding local notification ID.

---

## 6. Phase 1 End-to-End Smoke Criteria

A Phase 1 release is considered baseline-healthy when all flows pass against an isolated test database:
1. `GET /health` returns HTTP 200 with active DB dialect.
2. First-run owner setup creates owner account, issues JWT, and rejects a second setup call (`409`).
3. Registration returns `403` when `ALLOW_SIGNUP=false`.
4. Encrypted BYOK LLM config can be saved (`PUT /api/v1/llm-configs/smart`), never exposes plaintext key in `GET`, and is decrypted internally on chat call.
5. Task & Reminder CRUD persists across sessions and filters overdue/upcoming accurately.
6. Risk-tiered Autonomy: explicit single `create_task` executes immediately and `POST /api/v1/actions/{id}/undo` cleanly reverts it; `delete_task` creates a `pending` proposal that only deletes after `POST /api/v1/actions/{id}/approve`.
7. Personal Memory CRUD works, toggling `is_active=false` excludes the memory from prompt context, and every mutation records an `audit_logs` entry.
8. Flutter app builds cleanly (`flutter test` and `flutter analyze` exit 0) and connects to backend health/auth endpoints.
