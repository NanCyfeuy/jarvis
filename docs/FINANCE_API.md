# Finance API Contract

REST contract for the Finance module. All paths are relative to `/api/v1/finance` and require a bearer access token. Every row is scoped to the authenticated user; an ID owned by another user behaves as not found (`404`).

## 1. Conventions

- **Money:** JSON numbers with at most 2 decimals. Stored as `Numeric(14, 2)` and summed with `Decimal`, never with `float`.
- **Timestamps:** ISO 8601 with offset; responses are UTC. A field ending in `_date` is a calendar date `YYYY-MM-DD` in the user's preferred time zone.
- **Months:** `YYYY-MM`, resolved in the user's preferred time zone. An invalid month, or one outside the years 1900–2199, returns `400 INVALID_MONTH`.
- **Currency:** amounts in different currencies are never added together. Endpoints that return totals cover exactly one currency, named in `currency`.
- **Errors:** business errors use the standard API error envelope with the codes listed below. Request validation errors return `422`.
- **PATCH:** only fields present in the body change.
- **Icons and colors:** `icon` is a lowercase identifier (`^[a-z0-9_]{1,32}$`) that the client maps to its icon set, with a fallback for unknown values. `color` is `#RRGGBB`.

## 2. Wallets

### Wallet object

```json
{
  "id": "5f0c…",
  "name": "BCA",
  "wallet_type": "bank",
  "icon": "bank",
  "color": "#2563EB",
  "currency": "IDR",
  "initial_balance": 500000.0,
  "balance": 1250000.0,
  "target_amount": null,
  "target_date": null,
  "sort_order": 1,
  "is_default": false,
  "is_archived": false,
  "created_at": "2026-12-24T03:00:00Z",
  "updated_at": "2026-12-24T03:00:00Z"
}
```

- `wallet_type`: `cash`, `bank`, `ewallet`, `savings`, `investment`, `other`.
- `balance` = `initial_balance` + income − expense + incoming transfers − outgoing transfers, over all recorded rows. It may be negative.
- `name`: 1–60 characters after trimming, unique per user without regard to case (`409 WALLET_NAME_EXISTS`).
- Each user has exactly one default wallet. It is created on first use (`Main Wallet`, `cash`, icon `wallet`, `IDR`, balance 0).

### Endpoints

| Method and path | Request | Response |
|---|---|---|
| `GET /wallets?include_archived=false` | – | `200` wallet list |
| `POST /wallets` | `name` (required), `wallet_type`=`cash`, `icon`=`wallet`, `color`=`#2563EB`, `currency`=`IDR`, `initial_balance`=0 (may be negative), `target_amount`, `target_date` | `201` wallet |
| `PATCH /wallets/{id}` | any of `name`, `wallet_type`, `icon`, `color`, `currency`, `initial_balance`, `target_amount`, `target_date`, `is_archived`, `is_default` | `200` wallet |
| `PUT /wallets/order` | `{"wallet_ids": ["…"]}` | `200` wallet list |
| `DELETE /wallets/{id}` | – | `204` |

Wallet list:

```json
{
  "items": [],
  "total": 0,
  "totals": [{"currency": "IDR", "balance": 1250000.0}]
}
```

- `items` is ordered by `sort_order`, then `created_at`. A new wallet goes last.
- `totals` has one entry per currency, over non-archived wallets only, with the default wallet's currency first and the rest alphabetical.
- `PUT /wallets/order` must contain every non-archived wallet exactly once (`400 INVALID_WALLET_ORDER`).
- `is_default: true` moves the default flag from the previous default wallet. `is_default: false` on the default wallet, and archiving or deleting it, return `409 WALLET_IS_DEFAULT`. An archived wallet cannot become the default (`409 WALLET_ARCHIVED`).
- `currency` can change only while the wallet has no transactions or transfers (`409 WALLET_IN_USE`).
- `DELETE` works only for a wallet without transactions or transfers (`409 WALLET_IN_USE`); archive it instead.
- `target_amount` (above 0) is the balance that the wallet should reach, and `target_date` (`YYYY-MM-DD`) the day for it. Both may be `null`, which also removes them in a `PATCH`. Progress is `balance` divided by `target_amount`.
- Unknown wallet: `404 WALLET_NOT_FOUND`.

## 3. Transfers

A transfer moves money between two wallets of the same currency. It is stored separately from transactions, so it never counts as income or expense.

```json
{
  "id": "a1b2…",
  "from_wallet_id": "…",
  "to_wallet_id": "…",
  "amount": 200000.0,
  "currency": "IDR",
  "occurred_at": "2026-12-24T03:00:00Z",
  "notes": null,
  "created_at": "2026-12-24T03:00:00Z",
  "updated_at": "2026-12-24T03:00:00Z"
}
```

| Method and path | Request | Response |
|---|---|---|
| `GET /transfers?wallet_id=&month=&limit=100&offset=0` | `wallet_id` matches either side | `200` `{"items": [], "total": 0}`, newest first |
| `POST /transfers` | `from_wallet_id`, `to_wallet_id`, `amount` > 0, optional `occurred_at`, `notes` | `201` transfer |
| `PATCH /transfers/{id}` | any field of `POST` | `200` transfer |
| `DELETE /transfers/{id}` | – | `204` |

Errors: `400 TRANSFER_SAME_WALLET`, `400 WALLET_CURRENCY_MISMATCH`, `409 WALLET_ARCHIVED`, `404 WALLET_NOT_FOUND`, `404 TRANSFER_NOT_FOUND`.

## 4. Transactions

The transaction object has `wallet_id` in addition to `id`, `user_id`, `tx_type` (`expense` or `income`), `amount`, `currency`, `category`, `description`, `occurred_at`, `notes`, `is_loan`, `created_at`, `updated_at`.

`is_loan` marks money that is lent, borrowed or given back. `/api/v1/debts` writes such transactions; they cannot be created here. They change the balance of the wallet, but they are neither income nor spending: the summary, budgets, statistics and the calendar leave them out, and so does a list or an export that is filtered by type or category. While the debt exists, `amount`, `tx_type`, `currency` and `wallet_id` cannot be changed here (`409 TRANSACTION_OF_DEBT`).

| Method and path | Request | Response |
|---|---|---|
| `GET /transactions` | `tx_type`, `category`, `wallet_id`, `month`, `start_date`, `end_date` (timestamps), `q`, `limit` 1–500 (100), `offset` ≥ 0 (0) | `200` `{"items": [], "total": 0}`, newest first; `total` ignores `limit` and `offset` |
| `POST /transactions` | `tx_type`, `amount`, `description` (required); `wallet_id`, `category`, `currency`, `occurred_at`, `notes` | `201` transaction |
| `PATCH /transactions/{id}` | any field of `POST` | `200` transaction |
| `DELETE /transactions/{id}` | – | `204` |

- `q` matches `description` or `notes` as a case-insensitive literal substring; `%` and `_` are not wildcards. A blank `q` is ignored.
- **Wallet resolution on create:**
  1. With `wallet_id`: the transaction takes that wallet's currency. An explicitly sent, different `currency` returns `400 WALLET_CURRENCY_MISMATCH`.
  2. Without `wallet_id`: the default wallet when its currency matches the requested currency (or none was sent); otherwise the first non-archived wallet in that currency; otherwise a new wallet named `Main Wallet (<CUR>)`.
- **On update:** the transaction's wallet and currency always match at the end. Changing `wallet_id` alone takes the new wallet's currency. Changing `currency` alone to one that differs from the current wallet's returns `400 WALLET_CURRENCY_MISMATCH`.
- Creating in, or moving to, an archived wallet returns `409 WALLET_ARCHIVED`. Editing other fields of a transaction already in an archived wallet is allowed.

## 5. Categories

Transactions, budgets, and recurring rules refer to a category by `key` (lowercase, at most 64 characters).

```json
{
  "id": "c3d4…",
  "key": "pets",
  "name": "Pets",
  "kind": "expense",
  "icon": "pets",
  "color": "#0D9488",
  "is_builtin": false
}
```

| Method and path | Request | Response |
|---|---|---|
| `GET /categories?kind=` | `expense` or `income`; `both` categories match either | `200` `{"items": [], "total": 0}`, built-in first, then custom by name |
| `POST /categories` | `name` (required, 1–64), `kind`=`expense`, `icon`=`category`, `color`=`#64748B` | `201` category |
| `PATCH /categories/{id}` | any of `name`, `kind`, `icon`, `color` | `200` category |
| `DELETE /categories/{id}?move_to=<key>` | – | `204` |

- Built-in keys, with `id` equal to `null`: `food`, `transport`, `bills`, `shopping`, `health`, `entertainment` (`expense`), `salary` (`income`), `other` (`both`). They are read-only.
- `key` is the trimmed, lowercased `name` at creation and never changes. A key that already exists, or the reserved key `overall`, returns `409 CATEGORY_EXISTS`.
- Deleting a category that is used by a transaction, budget, or recurring rule returns `409 CATEGORY_IN_USE`, unless `move_to` names another existing category. Its transactions and recurring rules then move to that category; its budget moves too, or is removed when the target already has one.
- Errors: `404 CATEGORY_NOT_FOUND`, `400 INVALID_MOVE_TARGET`.
- A category value outside this list remains valid on a transaction. Statistics show it with its key in title case, icon `category`, and color `#64748B`.

## 6. Budgets and goals

`PUT /budgets`, `GET /budgets`, `DELETE /budgets/{id}`, and `GET /summary?month=&days=` keep their existing shape. `overall` is the budget key for all spending. `GET /summary` returns budget progress and covers only transactions in the default wallet's currency.

A budget with a `wallet_id` counts only the spending from that wallet; without one it counts all wallets. Each category, and `overall`, can have one budget for all wallets and one for each wallet. `PUT /budgets` finds the budget to change by `category` and `wallet_id`.

- A budget of a wallet takes the currency of the wallet. An explicitly sent, different `currency` returns `400 WALLET_CURRENCY_MISMATCH`.
- Transfers between wallets are not spending.
- An archived wallet cannot get a budget (`409 WALLET_ARCHIVED`), and its budgets are left out of the summary. Deleting a wallet deletes its budgets.
- In the summary a budget has `wallet_id` and `wallet_name`, both `null` for all wallets.

### Savings goals

A goal is a separate record: adding or withdrawing money does not change any wallet balance. A wallet that should reach a balance has a `target_amount` instead.

| Method and path | Purpose |
|---|---|
| `GET /goals?status=` | `{items, total}`, newest first |
| `POST /goals` | Create; returns `201` |
| `PATCH /goals/{id}` | Change the fields present in the body |
| `DELETE /goals/{id}` | Delete; returns `204` |

Goal fields: `id`, `user_id`, `name`, `target_amount`, `current_amount`, `currency`, `target_date` (nullable), `status` (`active`, `completed`, `paused`), `progress_percent` (0 to 100), `created_at`, `updated_at`.

`POST` takes `name` (up to 120 characters), `target_amount` (above 0), and optionally `current_amount` (default 0), `currency` (default `IDR`), and `target_date`.

`PATCH` takes any of `name`, `target_amount`, `current_amount`, `add_amount`, `target_date`, and `status`. The currency cannot be changed. `add_amount` is added to the saved amount and may be negative. `target_date: null` removes the date.

Amounts must be below `1e12`.

Status rules:

- A new goal whose saved amount reaches the target is `completed`, otherwise `active`.
- An update that changes the saved amount or target so that the target is reached sets `completed`, unless the request sets `paused`.
- A `completed` goal whose saved amount or target changes so that it falls below the target becomes `active`, unless the request sets a status.
- A request that sets `active` for a goal that has reached its target results in `completed`.
- Other updates keep the current status.

Errors: `404 GOAL_NOT_FOUND`; `400 INVALID_AMOUNT` when `add_amount` would make the saved amount negative or `1e12` or more; `422 VALIDATION_ERROR` for invalid fields.

## 7. Statistics

`GET /stats?start_date=2026-12-01&end_date=2026-12-31&wallet_id=&currency=&bucket=auto`

- `month=YYYY-MM` may replace `start_date` and `end_date`. Both dates are inclusive local dates. With no period, the current local month is used. Sending `month` together with a date, only one of the dates, an end before the start, or a date outside the years 1900–2199 returns `400 INVALID_PERIOD`.
- `bucket`: `day`, `month`, or `auto` (`day` up to 62 days, otherwise `month`). `day` over more than 366 days, or any range over 3660 days, returns `400 INVALID_PERIOD`.
- `currency` defaults to the selected wallet's currency, or the default wallet's currency. A currency that differs from the selected wallet's returns `400 WALLET_CURRENCY_MISMATCH`.

```json
{
  "start_date": "2026-12-01",
  "end_date": "2026-12-31",
  "currency": "IDR",
  "wallet_id": null,
  "bucket": "day",
  "total_income": 5000000.0,
  "total_expense": 1200000.0,
  "net": 3800000.0,
  "transaction_count": 14,
  "average_daily_expense": 38709.68,
  "previous": {
    "start_date": "2026-11-01",
    "end_date": "2026-11-30",
    "total_income": 5000000.0,
    "total_expense": 1500000.0,
    "net": 3500000.0
  },
  "expense_by_category": [
    {"category": "food", "name": "Food", "icon": "restaurant", "color": "#F97316", "total": 700000.0, "count": 9, "share_percent": 58.3}
  ],
  "income_by_category": [],
  "trend": [
    {"bucket": "2026-12-01", "income": 0.0, "expense": 45000.0, "net": -45000.0}
  ],
  "by_wallet": [
    {"wallet_id": "…", "name": "BCA", "icon": "bank", "color": "#2563EB", "income": 5000000.0, "expense": 400000.0}
  ]
}
```

- `trend` contains every bucket in the period, including empty ones. A month bucket is `YYYY-MM`.
- `previous` is the preceding calendar month when the period is one full calendar month; otherwise the period of equal length immediately before it.
- `average_daily_expense` divides by the number of days in the period.
- Category lists are ordered by `total` descending, then `category`. `by_wallet` lists wallets with activity in the period, archived ones included, by expense descending, then name.

## 8. Calendar

`GET /calendar?month=2026-12&wallet_id=&currency=`

```json
{
  "month": "2026-12",
  "currency": "IDR",
  "wallet_id": null,
  "total_income": 5000000.0,
  "total_expense": 1200000.0,
  "net": 3800000.0,
  "days": [
    {"date": "2026-12-24", "income": 0.0, "expense": 45000.0, "net": -45000.0, "count": 2}
  ]
}
```

`days` lists only days with transactions, ascending. `month` defaults to the current local month; `currency` follows the same rules as in Statistics.

## 9. Recurring transactions

```json
{
  "id": "e5f6…",
  "tx_type": "expense",
  "amount": 350000.0,
  "currency": "IDR",
  "wallet_id": "…",
  "category": "bills",
  "description": "Internet",
  "notes": null,
  "frequency": "monthly",
  "interval": 1,
  "start_date": "2026-12-31",
  "end_date": null,
  "next_due_date": "2027-01-31",
  "last_run_date": "2026-12-31",
  "is_active": true,
  "created_at": "2026-12-24T03:00:00Z",
  "updated_at": "2026-12-24T03:00:00Z"
}
```

| Method and path | Request | Response |
|---|---|---|
| `GET /recurring` | – | `200` `{"items": [], "total": 0}`, active first, then by `next_due_date` |
| `POST /recurring` | `tx_type`, `amount`, `description`, `frequency`, `start_date` (required); `interval`=1 (1–365), `end_date`, `wallet_id`, `category`, `notes` | `201` rule |
| `PATCH /recurring/{id}` | any field of `POST`, `is_active` | `200` rule |
| `DELETE /recurring/{id}` | – | `204`; transactions already created remain |
| `POST /recurring/run-due` | – | `200` `{"created": 1, "transactions": []}` for the current user |

- `frequency`: `daily`, `weekly`, `monthly`, `yearly`. Dates are always computed from `start_date`, so a rule for the 31st falls on the last day of a shorter month and returns to the 31st afterwards. The same applies to 29 February.
- The server scheduler creates due transactions without a separate request, regardless of quiet hours. Missed dates are created one by one, dated at the start of their local day. Each rule and date creates at most one transaction, including under concurrent runs. Deleting a created transaction does not create it again.
- `next_due_date` is `null` once `end_date` has passed, and the rule becomes inactive. Reactivating a paused rule skips the dates missed while it was paused.
- Subscriptions (`/api/v1/subscriptions`) are such rules as well. `GET /recurring` leaves them out and `run-due` does not record them, because the user marks each date as paid.
- A transaction created by a rule carries `recurring_id`; it is `null` on other transactions.
- Archiving a wallet used by an active rule returns `409 WALLET_HAS_ACTIVE_RECURRING`.
- Creating or editing an active rule so that more than 1000 past transactions would be due returns `400 TOO_MANY_PAST_DATES`.
- Unknown rule: `404 RECURRING_NOT_FOUND`.

## 10. CSV export

`GET /export.csv?start_date=&end_date=&wallet_id=&tx_type=&category=&include_transfers=true`

- Returns `text/csv; charset=utf-8` with a UTF-8 byte order mark and a `Content-Disposition` attachment filename `finance-<start>-<end>.csv`. Dates are inclusive local dates; omitting them exports everything.
- Columns: `date,time,type,amount,currency,category,wallet,to_wallet,description,notes`. Date and time are local. `type` is `expense`, `income`, `transfer`, or for the money of a debt `debt_out` and `debt_in`. Amounts are positive with 2 decimals.
- Transfers are left out when `tx_type` or `category` is set.
- Text cells that start with `=`, `+`, `-`, `@`, tab, or carriage return are prefixed with `'`, so spreadsheets do not evaluate them as formulas.
