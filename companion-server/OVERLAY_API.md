# Fitness overlay API, contract v1 (PR-A)

Spec: eng-review `fitness-overlay-p1.md` (B1, B3, B4, B5a, B5b, B6, B7). This file is the contract PR-B codes against.
Additive only: a field may be added to a reply, never removed or renamed, and `v` stays 1.

## Gate

| Level | Condition | Where it matters |
|---|---|---|
| available | `COMPANION_OVERLAY=1` AND the runner is on `COMPANION_OVERLAY_ALLOWLIST` (user id `u_...`, `T<n>`, or `telegram:<chat>`) | `next_session.overlay`, `PUT /v1/overlay` |
| on | available AND `users.overlay_optin = 1` | every other overlay route, the Telegram `habits` slot, the coach `habits` block |

- **Every gate miss answers `404 {"detail":"not found"}`, never 403** (B6: the app wipes its token on 401/403).
- 401 only for a missing or unknown device token (same `current_user` as `/v1/runs`). The package client hands 401 to the host's
  `onUnauthorized` and never wipes the token itself.
- Rate limit: 120 overlay calls per hour per runner, all overlay routes together except `DELETE /v1/overlay` (never limited). Over it: `429 {"detail":"slow down"}`.
  The client treats 429 like 5xx: keep the queue and retry with backoff.
- Body cap 8 KB (all of `/v1`): `413`. Schema errors (unknown key, wrong type): `422`. Every model is `extra=forbid`.
- Every reply carries `Cache-Control: no-store`.

## Discovery: `GET /v1/me/next-session`

Additive key `"overlay": true` when the runner is **available** (not "on": the app needs it to offer the switch). The key is absent
otherwise. The app shows no overlay UI and no switch without it, so the server always ships first.

## Days and clocks (B7)

- `day` (`YYYY-MM-DD`) is the local day the food and drink belong to. `sleep` is the night after `day`.
- "Today" (`M`) is the runner's local date in `users.zone_id`. Editable days are `M-3 .. M-1`. Morning M asks about M-1.
- `edited_at` is an ISO-8601 UTC time from the phone, clamped by the server to `[now-4d, now+2min]`. Telegram taps use server time.
- Last-write-wins per `(day, row)` on `edited_at`. On an equal `edited_at` the later arrival wins (the server `seq` breaks the tie).
- Each row persists on its own tap. "Third tap" is only the UI collapse rule. No row means unknown.

## Rows and values

| row | values | meaning |
|---|---|---|
| `food` | `yes` / `no` | ate healthily on `day` |
| `sleep` | `yes` / `no` | slept well the night after `day` |
| `alcohol` | `none` / `few` / `lot` | drink on `day` (0 / ~20 g / ~60 g) |

`value: null` in an edit clears the row: the server stores the tombstone `cleared` (keeps its `edited_at`, so an older queued edit
cannot bring the row back). Replies show a cleared row as `"value": null`. Readers treat it as unknown.

## Routes

### `PUT /v1/overlay` (turn on)
Body: `{}` or no body. Gate: available. Sets `overlay_optin=1`. Reply: 200, the same body as `GET /v1/overlay`.

### `DELETE /v1/overlay` (turn off)
No body. Gate: none beyond the token (switching off always works, even with the flag off). Deletes the runner's rows in
`daily_habits`, `week_slots`, `overlay_profile`, `health_age_daily` and sets `overlay_optin=0`. Reply: 200 `{"status":"off"}`.
Idempotent.

### `GET /v1/overlay`
Gate: on. Reply 200:
```json
{
  "v": 1,
  "generated_at": "2026-11-24T07:31:00Z",
  "today": "2026-11-24",
  "editable_days": ["2026-11-21", "2026-11-22", "2026-11-23"],
  "habits": [ {"day": "2026-11-23", "row": "food", "value": "yes", "edited_at": "2026-11-24T07:30:12Z", "source": "telegram"} ],
  "week": {
    "monday": "2026-11-23",
    "source": "app_plan",
    "slots": [ {"slot_id": "w3s1", "date": "2026-11-24", "kind": "run", "title": "Easy run", "size": "40 min",
                "state": "planned", "source": "app_plan"} ]
  },
  "health_age": null,
  "why": ["need_vo2"],
  "formula_v": 1
}
```
- `habits`: every stored row with `day` in `[M-27, M]`, oldest first (28 days). Cleared rows included with `value: null`.
- `week.source`: `app_plan` when the app sent a week plan covering this Monday, else `default` (the coach's default week, computed,
  not stored; `slots` may be `[]`). `slot.kind`: `run | gym | race_sim | fixed | rest`. `slot.state`: `planned | done | moved | skipped`.
- `health_age` (null until the first number is allowed):
  ```json
  {"value": 41.2, "chrono_age": 44, "offset_y": -2.8, "band_y": 3, "change_28d": -0.6, "trend": false,
   "computed_on": "2026-11-24", "label": "lifestyle score, population-median referent",
   "factors": [{"key": "vo2", "years": -2.1, "status": "ok"}, {"key": "z13", "years": 0.4, "status": "estimated"}]}
  ```
  `value` and `chrono_age` are `null` when age or sex is not on the server (B2 fallback): then `offset_y` only, and that offset
  has NO VO2 term (the VO2 referent is the FRIEND median for age and sex), so an app adding age locally must add VO2 too. `change_28d` is null
  until a snapshot 28 days back exists; `trend` is true after 14 snapshots. Factor keys: `vo2 z13 z45 alcohol sleep food`;
  status `ok | estimated | missing`.
- Today's snapshot is stored once yesterday's three rows are in, or from 12:00 local, whichever is first; until then the
  newest stored snapshot is shown.
- `why`: what still blocks the first number, any of `need_profile` (no birth year or sex on the server; added in round 4,
  additive), `need_vo2`, `need_answers` (fewer than 4 of the last 7 days fully answered),
  `need_run` (no run in 28 d). `[]` once a number exists.

### `POST /v1/overlay/habits`
Gate: on. Body:
```json
{"edits": [{"op_id": "6f1c...uuid4", "day": "2026-11-23", "row": "alcohol", "value": "few", "edited_at": "2026-11-24T07:29:58Z"}]}
```
- 1..20 edits. `op_id`: 8..64 chars `[A-Za-z0-9-]` (a uuid4). `value`: one of the row's values, or `null` to clear.
- Per-op result codes:
  - `applied`: stored (or the same `op_id` was already stored: a retry is idempotent).
  - `stale`: a newer `edited_at` is already stored for that `(day, row)`; nothing changed. Not an error; drop the edit.
  - `rejected`: `day` outside the editable window, or a value that does not belong to the row. Drop it and show "not saved".
- Reply 200:
  ```json
  {"results": [{"op_id": "6f1c...", "status": "applied"}], "habits": [ ...same shape as GET... ]}
  ```
  `rejected` results also carry `"reason": "day" | "value"`.

### `PUT /v1/overlay/week-plan` (B3)
Gate: on. Body: this week's and next week's planned sessions; the latest call replaces every stored `app_plan` slot.
```json
{"monday": "2026-11-23",
 "slots": [{"slot_id": "w3s1", "date": "2026-11-24", "kind": "run", "title": "Easy run", "size": "40 min", "state": "planned"}]}
```
- `monday` must be a Monday. Each `date` must fall in `[monday, monday+13]`. At most 28 slots. `slot_id` `^[a-z0-9_]{1,16}$`,
  unique in the call. `title` 1..60 chars, `size` 0..24 chars (printable, no control characters, links, bidi controls, invisible spaces or line separators; emoji with a zero-width joiner are fine; 422 otherwise). `slots: []` clears the plan.
- Reply 200 `{"status": "ok", "slots": N}`.

### `PUT /v1/overlay/profile` (B2)
Gate: on. Every key optional; an omitted key leaves the stored value; `null` deletes it.
```json
{"birth_year": 1982, "sex": "m", "vo2": {"value": 48.5, "method": "vdot", "as_of": "2026-11-20"}}
```
- `birth_year` 1920..(this year - 10). `sex` `m | f`. `vo2.value` 10..90 ml/kg/min, `vo2.method` `cooper | vdot`, `vo2.as_of` a date
  not in the future. VO2 comes from the app's `FitnessHero.vo2`, not from the run upload.
- Turning the app's Health Age switch off sends `{"birth_year": null, "sex": null}`. Whenever birth year or sex is missing after a call, every stored Health Age
  snapshot for the runner is deleted, so the tile shows nothing (`why: ["need_profile", ...]`) until both come back.
- Reply 200 `{"status": "ok"}`.

## Telegram `habits` slot (B4)

- Planned at `max(07:30 local, quiet-hours end)` for day `M-1`, sent only if a row for that day is missing, only while the gate is on.
- Buttons: `h.fy h.fn` (food), `h.sy h.sn` (sleep), `h.a0 h.a1 h.a2` (alcohol), `h.ed` (edit). Callback data `ci1:<32hex>:<code>`.
- Each tap upserts its row (source `telegram`, `edited_at` = server time) and edits the message in place.
- When the third row lands: if today's readiness question is wanted and no `today` slot exists, the same message becomes the
  `today` card (one question per day, claimed in the same transaction). Otherwise it reads "Yesterday logged. Today: ..." with [Edit].
- Older days are back-filled in the app only.

## Enrolment (B1)

`POST /v1/enrol/start` takes an optional body `{"app": "run" | "gym"}` (default `run`, `extra=forbid`; no body still works).
Confirming deletes only that app's device tokens, and only a `run` confirm resets check-in consent, the weather switch and the
stored area. A `gym` enrol never revokes Run's token.

## Export (`GET /v1/me`)

New keys: `habits` (daily_habits), `week_slots`, `overlay_profile`, `health_age` (health_age_daily). The overlay tables are in the
nightly encrypted backup (14-day retention; B5c, Ricki 24-Nov), so a deleted row can remain in a backup for up to 14 days.

## Retention

Overlay rows are kept while the overlay is on (no 14-day purge, B5a). `DELETE /v1/overlay` and `DELETE /v1/me` remove them.
The idle purge (183 days) counts overlay use as activity (B5b, `users.last_overlay_at`).
