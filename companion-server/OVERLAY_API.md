# Fitness overlay API, contract v1 (PR-A)

Spec: eng-review `fitness-overlay-p1.md` (B1, B3, B4, B5a, B5b, B6, B7). This file is the contract PR-B codes against.
Additive only: a field may be added to a reply, never removed or renamed, and `v` stays 1.
Health Supreme (the hub, token app `health`) added measured values, activities, fixed slots and Health Age `formula_v` 2: see
"Health Supreme additions" at the end. Fixture of a v2 reply: `tests/fixtures/overlay_v2_reply.json`.

## Gate

| Level | Condition | Where it matters |
|---|---|---|
| available | `COMPANION_OVERLAY=1` AND the runner is on `COMPANION_OVERLAY_ALLOWLIST` (user id `u_...`, `T<n>`, or `telegram:<chat>`) | `next_session.overlay`, `PUT /v1/overlay` |
| on | available AND `users.overlay_optin = 1` | every other overlay route, the Telegram `habits` slot, the coach `habits` block |

- **Every gate miss answers `404 {"detail":"not found"}`, never 403** (B6: the app wipes its token on 401/403).
- 401 only for a missing or unknown device token. The package client hands 401 to the host's `onUnauthorized` and never wipes
  the token itself.
- **Token scope** (fitness-score-link plan): a known token of an app not allowed on a route also answers `404 {"detail":"not
  found"}` with `no-store`, before the body is read (so never a 422) and before the rate limit (so it spends no calls).

| Route | run | health | gym |
|---|---|---|---|
| `/v1/runs*`, `/v1/me*`, `DELETE /v1/overlay`, `POST /v1/overlay/off`, `DELETE /v1/overlay/data` | yes | 404 | 404 |
| `GET /v1/overlay` | yes | yes | 404 (Gym left it: a leaked Gym token must not read the overlay) |
| `PUT /v1/overlay`, `POST /v1/overlay/habits`, `PUT /v1/overlay/profile` | yes | yes | 404 |
| `PUT /v1/overlay/week-plan` | yes | 404 | 404 |
| `POST /v1/overlay/measured`, activities (`POST`, `GET`, `DELETE`), `PUT /v1/overlay/fixed-slots`, `PUT /v1/overlay/progress`, `POST /v1/overlay/vitals`, `DELETE /v1/overlay/vitals` | 404 | yes | 404 |
| `DELETE /v1/overlay/app`, `POST /v1/devices/self/revoke` | yes | yes | yes |
| `POST /v1/gym/edit` (docs/gym-edit.md), `PUT /v1/gym/session/{op_id}`, `DELETE /v1/gym/session/{op_id}`, `POST /v1/gym/bests`, `DELETE /v1/gym/bests` | 404 | 404 | yes (with each route's own switch/gate) |

  The table is `SCOPE` in `companion/app.py`; `tests/test_token_scope.py` checks every `/v1` route against it and replays the
  Run and Health clients' real calls.
- Rate limit: 120 overlay calls per hour per runner, all overlay routes together except `DELETE /v1/overlay`, `POST /v1/overlay/off` and `DELETE /v1/overlay/data` (never limited). Over it: `429 {"detail":"slow down"}`.
  The client treats 429 like 5xx: keep the queue and retry with backoff.
- Body cap 8 KB (all of `/v1`, except `POST /v1/overlay/vitals` and `POST /v1/gym/bests` at 64 KB to fit up to 200 items; `/internal/*` keeps 8 KB): `413`. Schema errors (unknown key, wrong type): `422`. Every model is `extra=forbid`.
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

### `POST /v1/overlay/off` (turn off; `DELETE /v1/overlay` from installed apps does the same)
No body. Gate: none beyond the token (switching off always works, even with the flag off). Sets `overlay_optin=0` and
**keeps every row**: every read route, the desk deck and the coach stop showing them, every write answers 404, and
`PUT /v1/overlay` brings them back. One exception: `overlay_coach_weeks` is worked out from the other rows, so while off it loses
the moves made for other sports, and is worked out again once on. `GET /v1/me` still exports them. Reply: 200 `{"status":"off","data":"kept"}`. Idempotent.
Run's token only. Until 30-Dec-2026 `DELETE /v1/overlay` also wiped the rows; new clients use `POST .../off`, which such a
server answers with 404 instead of wiping. Any new reader of an overlay table must check `overlay_optin`.

### `DELETE /v1/overlay/data` (delete the data)
No body. Gate: none beyond the token (works switched off and with the flag off). Deletes the runner's rows in every one of
`OVERLAY_TABLES` (all apps' rows and the imported WHOOP history) and sets `overlay_optin=0`. Reply: 200 `{"status":"deleted"}`.
Idempotent. Run's token only (it wipes every app's rows); the hub and Gym use `DELETE /v1/overlay/app`, which deletes their own.
A client calls it only from a button that says it deletes, after a confirmation.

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
  "next_week": {"monday": "2026-11-30", "source": "none", "slots": []},
  "caps": {"plan_ownership": true},
  "health_age": null,
  "why": ["need_vo2"],
  "formula_v": 1
}
```
- `habits`: every stored row with `day` in `[M-27, M]`, oldest first (28 days). Cleared rows included with `value: null`.
- Without a plan of the calling app's own this week, its default week is always built, beside any other rows it may see.
- `week.source`: `app_plan` when the **calling** app sent a week plan covering this Monday, else `default` (the coach's default week, computed,
  not stored; `slots` may be `[]`). The default week also carries the runs already done this week: one `done` run slot per local day
  from Monday to today with a run (`slot_id` `r<yyyymmdd>`, `source` `default`, the run's own zone decides the day, test uploads left
  out); no planned default slot shares that day. Default slots (planned and done) are computed, never stored, and carry no `owner_app`. `slot.kind`: `run | gym | race_sim | fixed | rest`. `slot.state`: `planned | done | moved | skipped`.
- **Own rows by default (S5).** `week` and `next_week` carry the calling app's rows only, with the prefix stripped (Run sees the ids it
  sent), plus any owner-less rows. `?with=others` (the only accepted value) adds the other apps' rows with their stored
  `<app>:<id>` ids, and every row then carries `owner_app`. A client never PUTs a foreign row.
- `slot.effort` is present only when set. `next_week` = `{monday, source: app_plan | none, slots}` for the following Monday (no default plan is computed for it).
- `caps.plan_ownership: true` (S5): this server scopes week-plan PUTs per app. A client must make a week-plan PUT only after a GET that showed it (a missing or false flag = an older server that would replace every app's rows).
- `health_age` (null until the first number is allowed):
  ```json
  {"value": 41.2, "chrono_age": 44, "offset_y": -2.8, "band_y": 3, "change_28d": -0.6, "trend": false,
   "computed_on": "2026-11-24", "label": "lifestyle score, population-median referent",
   "factors": [{"key": "vo2", "years": -2.1, "status": "ok"}, {"key": "z13", "years": 0.4, "status": "estimated"}]}
  ```
  `value` and `chrono_age` are `null` when age or sex is not on the server (B2 fallback): then `offset_y` only, and that offset
  has NO VO2 term (the VO2 referent is the FRIEND median for age and sex), so an app adding age locally must add VO2 too. `change_28d` is null
  until a snapshot 28 days back exists; `trend` is true after 14 snapshots. Factor keys: `vo2 z13 z45 alcohol sleep food`;
  status `ok | estimated | missing`. The last VO2 sent always counts: past 90 days it is `estimated`, never dropped, and does not
  raise `need_vo2`. The `vo2` factor may carry `vo2_as_of` (the date of the figure used when the number was computed); it is
  absent on older snapshots and on a `missing` factor.
- Today's snapshot is stored once yesterday's three rows are in, or from 12:00 local, whichever is first; until then the
  newest stored snapshot is shown.
- `why`: what still blocks the first number, any of `need_profile` (no birth year or sex on the server; added in round 4,
  additive), `need_vo2`, `need_answers` (fewer than 4 of the last 7 days fully answered),
  `need_run` (no run in 28 d). `[]` once a number exists.
- `progress` (fitness-score-link plan; additive, `null` from older servers is the same as "nothing today"): Health Supreme's
  daily Progress score for the reply's `today` only, else `null`. Never an older day's score.
  ```json
  {"day": "2026-11-24", "score": 73, "parts": 3, "of": 3, "computed_at": "2026-11-24T09:55:00Z", "delta": 12}
  ```
  `score` may be `null` (the hub had too little data today). `delta` is today minus the row for exactly `day - 7`, only when
  both have a number and the same `formula_v`, `parts` and `of`; else `null`. An app shows the number only when
  `progress.day` is the phone's own local date (a cached reply from yesterday shows a dash). Fixture:
  `tests/fixtures/overlay_progress_reply.json`.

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

### `PUT /v1/overlay/week-plan` (B3, S5)
Gate: on. Body: this week's and next week's planned sessions; the latest call replaces **the calling app's** stored `app_plan` slots.
```json
{"monday": "2026-11-23",
 "slots": [{"slot_id": "w3s1", "date": "2026-11-24", "kind": "run", "title": "Easy run", "size": "40 min", "state": "planned", "effort": "easy"}]}
```
- `monday` must be a Monday. Each `date` must fall in `[monday, monday+13]`. At most 28 slots. `slot_id` `^[a-z0-9_]{1,16}$`,
  unique in the call. `title` 1..60 chars, `size` 0..24 chars (printable, no control characters, links, bidi controls, invisible spaces or line separators; emoji with a zero-width joiner are fine; 422 otherwise). `slots: []` clears the calling app's plan.
- `effort` (optional, S5): `easy | long | hard`. Run sends it so Gym's run guard can read it; omitted = unknown.
- **Ownership (S5).** The owner is the **token's app** (`devices.app`), never a request field (an `owner_app` key is a 422, `extra=forbid`
  stays). A PUT deletes and replaces only `app_plan` rows owned by that app: a Gym PUT never touches Run's rows and vice versa.
  The server stores `slot_id` as `<app>:<id>` (the client's ids have no colon, so the prefix is unambiguous) with `owner_app` and
  `filled_by` = the token's app. The same client id from both apps is two rows. Rows with no owner (`coach` / `manual`, none today) are never deleted by a PUT.
  Under the token scope only Run's token may call this route today (Gym's gets 404); the ownership rules stand for when Gym does.
- Reply 200 `{"status": "ok", "slots": N}`.

### `DELETE /v1/overlay/app` (S5)
Any valid device token; not gated, never rate limited (switching off must always work). Deletes only the calling token's app's
overlay rows: its `week_slots` (`owner_app` = token app) and, for the Gym token, that user's `workout_summaries` rows (when that
table exists). Never the other app's slots, habits, the profile, Health Age or the opt-in. Gym's switch-off calls this, not
`DELETE /v1/overlay/data` (which stays per user and wipes every app's rows). Reply 200
`{"status": "ok", "app": "gym", "slots": 2, "workout_summaries": 5}`.

A `health` token is revoked by this call (the hub unlinks on `ok`). Repeating it with the same token answers `ok` with zero counts
and without the hub's extra keys, so a lost reply is safe to retry. Run and Gym tokens keep working.

### `POST /v1/devices/self/revoke`
Any device token; no body; not gated; limited per IP (429, try again). The token stops working; no data is touched. Reply 200
`{"status": "ok", "app": "health"}`, also when repeated; 401 for an unknown token (including one replaced by a later enrol).

A revoked token (either route) leaves a marker row that no token can match. It still counts the runner as present for the open
places, ops, the scorecard and replay: the account and chat remain. Intended.

### `PUT /v1/overlay/profile` (B2)
Gate: on. Every key optional; an omitted key leaves the stored value; `null` deletes it. A `vo2` whose `as_of` is older than the
stored one is ignored (the reply is still `ok` and the other keys apply); the same date replaces it; `"vo2": null` always deletes.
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

`POST /v1/enrol/start` takes an optional body `{"app": "run" | "gym" | "health"}` (default `run`, `extra=forbid`; no body still works).
Confirming deletes only that app's device tokens, and only a `run` confirm resets check-in consent, the weather switch and the
stored area. A `gym` enrol never revokes Run's token.

## Export (`GET /v1/me`)

New keys: `habits` (daily_habits), `week_slots`, `overlay_profile`, `health_age` (health_age_daily). The overlay tables are in the
nightly encrypted backup (14-day retention; B5c, Ricki 24-Nov), so a deleted row can remain in a backup for up to 14 days.

## Retention

Overlay rows are kept with the overlay on or off (no 14-day purge, B5a). `DELETE /v1/overlay/data` and `DELETE /v1/me` remove them for every app; `DELETE /v1/overlay/app` removes one app's rows. `week_slots` in the export carries `owner_app`, `effort` and `filled_by`, with the stored (prefixed) `slot_id`.
The idle purge (183 days) counts overlay use as activity (B5b, `users.last_overlay_at`).

## Health Supreme additions

Everything here keeps `v: 1`. Same gate (404), rate limit (120/h, shared), body cap and `extra=forbid` as above.

### Enrolment and the hub token
`app: "health"` joins `run` and `gym`; the same chat is the same runner, and a `health` confirm rotates only the hub's token.
Habit edits from it have `source: "health"`. It cannot `PUT /v1/overlay/week-plan` (`404`, token scope; was `422`): it uses fixed slots.

### Health Age, `formula_v: 2`
A new series: v1 snapshots stay stored and are not shown. Factor statuses stay `ok | estimated | missing`; each factor with a
value now carries `source`: `measured | self | estimate`. New keys, only for a runner who has measured rows: `rhr hrv
sleep_dur sleep_reg steps strength` (`strength` is `missing` until Gym sessions reach the server). `sleep` is left out when
`sleep_dur` counts. Blocks, clamps and minimum data: the table in `companion/health_age.py`. For a runner with a hub token the
day's snapshot waits for a measured row for today (with sleep, rhr or hrv), or 12:00 local.

### `POST /v1/overlay/measured`
One day from one source per call:
```json
{"day": "2026-11-24", "source": "strap", "computed_at": "2026-11-24T07:02:00Z", "rhr": 57, "hrv_ms": 44.5,
 "sleep_min": 431, "sleep_mid_min": 195, "steps": 9123, "coverage_pct": 91.0}
```
- `day`: for `sleep_*`, `rhr`, `hrv_ms` the night **ending** that morning; for `steps` the calendar day. `[today-35, today]`.
- `source`: `strap | health_connect` (strap wins, field by field, subject to coverage below). `computed_at` (device time, with a zone) is last-write-wins
  per `(day, source)`, separately for the night values and for `steps`; clamped to `now+2min`. Only the keys sent are written
  (an explicit `null` clears), so the steps of a day and that morning's night can be sent in separate calls.
- Every value is optional and nullable. Bounds: `rhr` 30..120, `hrv_ms` 5..250, `sleep_min` 0..960, `sleep_mid_min` 0..1439
  (minutes after local midnight of the sleep midpoint), `steps` 0..150000, `coverage_pct` 0..100. `rhr` and `hrv` count only
  with `coverage_pct >= 60`, and so do `sleep_min` and `sleep_mid_min`; `sleep_min: 0` counts as no night. A strap night value
  below 60 gives way to Health Connect.
- Reply: `{"status": "applied" | "stale"}` or `{"status": "rejected", "reason": "day"}`.

### Activities
`POST /v1/overlay/activities`
```json
{"op_id": "uuid4", "start": "2026-11-24T07:00:00Z", "end": "2026-11-24T08:30:00Z", "kind": "hockey",
 "source": "slot_confirm", "slot_id": "fx-prac-20261124", "avg_hr": 128, "strain": 12.4, "estimated": false}
```
- `kind`: `hockey | walk | cycle | padel | other`, and with `caps.coach_sports` also `gym | swim | football` (see "Other sports"). `source`: `strap_auto | manual | slot_confirm`. `slot_id` goes with
  `slot_confirm` and only with it. A confirm must start (local day) on the slot's date, and a slot takes one confirm that is not
  deleted; otherwise `rejected`, `slot`. `avg_hr`, `strain` (0..21), `slot_id` optional; `estimated` required.
- No `strain`: duration x the kind's default, stored `estimated: true`.
- Reply `{"status": "applied"}` (also for a retried `op_id`; an `op_id` is written once, so correct by delete and a new one),
  `{"status": "deleted"}` (that `op_id` was deleted: drop it), or `{"status": "rejected", "reason": "time" | "slot"}`
  (`time`: ends in the future or starts more than 35 days back).

`DELETE /v1/overlay/activities/{op_id}` -> `{"status": "deleted"}`. Leaves a tombstone, also for an `op_id` not yet received. A row it holds is always deleted, whatever is switched off: `404` means it does not hold one.

`GET /v1/overlay/activities?from=YYYY-MM-DD&to=YYYY-MM-DD` (local days, at most 62 apart; the hub's token only, else `404`):
```json
{"v": 1, "from": "2026-11-23", "to": "2026-11-29",
 "sessions": [{"day": "2026-11-24", "op_id": null, "run_id": "abc", "start": "2026-11-24T07:00:00Z",
               "end": "2026-11-24T08:00:00Z", "kind": "run", "source": "run", "avg_hr": null, "strain": 8.0,
               "estimated": true, "slot_id": null}],
 "weeks": [{"monday": "2026-11-23", "strain": 8.0, "estimated_strain": 8.0, "sessions": 1, "estimated_sessions": 1}]}
```
- Fixture of this reply: `tests/fixtures/overlay_activities_reply.json`.
- Run's uploaded runs plus the activities. A session the Gym app sent has `source: "gym"`, `kind: "gym"` and `op_id: null`: the hub cannot delete it. When it covers a confirmed fixed day it carries
  `"confirms": [{"op_id": "...", "slot_id": "..."}]`, so they can be deleted.
- One session per overlapping window, except that a run and a Gym session both count: `run`, `gym` > `slot_confirm` > `manual` > `strap_auto`.
- `weeks` always totals whole Monday-Sunday weeks, even when `from..to` cuts one.

### `PUT /v1/overlay/fixed-slots` (hub token only, else `404`; was `422`)
```json
{"slots": [{"slot_id": "match", "weekday": 6, "time": "11:00", "title": "Hockey match", "match": true}]}
```
Replaces all (at most 7). `weekday` 0 = Monday. `match` only picks the default strain. Reply `{"status": "ok", "slots": N}`.
`GET /v1/overlay` merges them into `week.slots` and `next_week.slots` for every app, after any week-plan PUT, without changing `week.source`:
`{"slot_id": "fx-match-20261129", "date": "2026-11-29", "kind": "fixed", "title": "Hockey match", "size": null,
"time": "11:00", "state": "planned" | "done", "source": "manual"}`. `done` = an activity that is not deleted names the
`slot_id`. `fx-` ids cannot be sent to week-plan.

### Other sports (switched off: `COMPANION_COACH_SPORTS`)
What the coach's fixed rules plan runs around. `GET /v1/overlay` says `caps.coach_sports: true` when the server takes this (the key is
absent otherwise); a client sends none of it without that. Gym cannot read that reply: a `404` on its PUT means "not taken". While it is off: `gym | swim | football` are `rejected`, `kind`; `hard`, `legs` and a slot's `kind` are
accepted but not stored; `slot-missed` is `rejected`, `off` (never `404`: the hub would drop its queue) and Gym's `PUT` is `404`. Gym's `DELETE` works then too. With the overlay itself off it is `404`:
Gym keeps a delete queued until it gets a `200`.
- Activity: optional `hard` (true/false: the runner's own word; left out = not asked) and `legs` (`kind: gym` only, else `422`).
- Fixed slot: optional `kind` (as an activity's), `hard`, `legs` (`kind: gym` only). No `kind` = the coach does not plan around it.
- `GET /v1/overlay` with the hub's token also has `fixed_slots`: `[{"slot_id": "match", "weekday": 6, "time": "11:00", "title": "Hockey match",
  "match": true, "kind": "hockey", "hard": null, "legs": null, "missed": ["2026-11-29"]}]`, what was sent (without `fx-`) plus the dates answered
  "did not happen". A hub shows and changes these, never its own copy: the PUT replaces all. Leave `missed` and nulls out of the PUT.
- `PUT /v1/overlay/slot-missed` (hub) `{"slot_id": "fx-match-20261129", "missed": true}`: that date did not or will not happen.
  `false` takes it back. 35 days back to 14 days ahead (`rejected`, `time`); an unknown slot, a wrong weekday or a date that is already
  confirmed is `rejected`, `slot`. A later confirm of that date removes the answer. Replacing the slots drops the answers of a slot that
  is gone or has another weekday.
- `PUT /v1/gym/session/{op_id}` (Gym's token only) `{"start": "...", "end": "...", "legs": true, "hard": false}`: a finished Gym session.
  This route takes no set, weight, note or heart rate (daily bench 1RM and chin-up bests go separately through `POST /v1/gym/bests` behind `COMPANION_DECK_FITNESS`). Sent again it replaces the row. Reply `applied`, `deleted` (deleted earlier: drop it) or
  `rejected`, `time | op_id`. It has its own 120 calls an hour. Before Gym calls `DELETE /v1/overlay/app` it drops what it has queued: a late
  `PUT` would store the session again. `DELETE /v1/gym/session/{op_id}` -> `{"status": "deleted"}`. While switched off it still deletes a kept one.
- **The coach's week** (`coach_week` in `GET /v1/overlay`, Run's token only; absent when there is nothing to plan around or the runner has a
  4-week plan in the app): `{"weeks": [{"monday": "2026-11-23", "days": [{"date": "2026-11-23", "type": "quality", "title": "Tempo",
  "size": "8 km", "state": "planned" | "done" | "past", "from": "2026-11-24", "why": "Tuesday is the day after legs.", "undo": ["quality"]}]}]}`,
  this week and the next. `from`: its own day, when it moved. `why`: ready to show, English. `undo`: what can be put back on its own day.
- **The whole week**: `GET /v1/overlay/training-week` (Run's token only; `404` = off, or an older server: show the page without it):
  `{"v": 1, "monday": "2026-11-23", "today": "2026-11-24", "sessions": [{"date": "2026-11-24", "kind": "gym", "state": "done" | "planned",
  "strain": 4.2, "estimated": true, "minutes": 50}], "usual": 31.5, "usual_weeks": 4, "usual_needs": 3}`. It has its own address because
  installed apps keep the whole `GET /v1/overlay` reply on the phone, and this names the other sports of each day: a client keeps it in memory only.
  Every sport is on the 0..21 strain scale of the activities, which is NOT the Run app's own load: never add the two, never call it load.
  `strain` and `minutes` are `null` when not known (a fixed day, a run of the app's plan whose `size` is not "30 min", a planned run before there are three runs).
  While the app has a plan for this week, its days are the planned runs, never the coach's own.
  `type` only on the server's own planned runs. `usual` is `null` under `usual_needs` whole weeks since the last of the other apps began to send.
- `POST /v1/overlay/coach-week/undo` (Run) `{"monday": "2026-11-23", "type": "quality" | "long"}` -> `applied`, or `rejected`, `nothing | over`
  (its day has gone by or has a run). A run that was put back is not moved again.
- The week is stored as it was last shown (this and coming weeks; older ones go), exported as `coach_weeks`, and wiped with the
  overlay. When Health or Gym is unlinked, the server's switch goes off or an app plan takes over, only what the runner chose stays. A change
  confirmed in the chat goes into it, for the run it was about, also before any sport is known. It must stay in that week and
  off the day of the other key run, else the coach is told to pick another day. A suggestion is about the kind
  of run the runner was shown (an answer may have made a hard run easy): if that day now has another kind, it expires.
  The reasons are for the runner's own app: never in `next-session` or a log, and in a model prompt only with the switch below.
- **"The coach may see my other sports"** (`PUT /v1/me/settings {"other_sports": true}`, off by default; `profile.other_sports_to_coach` in
  `GET /v1/me`). Only with it on, the overlay on and the coach allowed does the coach model get, in `get_plan`: this and last week's
  sessions and the coming seven days' fixed days (sport, day, minutes, hard, legs) and why a run moved. Never heart rate, strain, a title or
  an id. `true` is ignored (the reply
  is still `ok`: read `profile.other_sports_to_coach` back) while the server's switch or list is off, the overlay is off, the operator has paused
  the coach, or the runner has not agreed to the coach. At most the 20 newest sessions.
  - It goes off, and stays off until a new yes, when the overlay or the coach is turned off or Run is signed in again.
  - It is only out of use, and works again afterwards, while the coach is paused (STOP), or the server's switch or list is off.
  - Unlinking Health or Gym removes what that app sent; the yes stays, and what the other app sent is still told.
  - Turning it off stops the server from handing out the sports. It does not take back what was said: the chat keeps its messages up to 30 days
    and later answers can build on them, the coach's memory (its own switch) may hold a note for longer, and an answer being written may still use them.
- An app deletes only its own rows: `DELETE /v1/overlay/app` with Gym's token removes the Gym sessions (`gym_sessions` count), with the
  hub's token everything of the hub's (`slots_missed` count added) but no Gym session. `DELETE /v1/overlay/data` removes all.

### `PUT /v1/overlay/progress` (hub token only, else `404`)
```json
{"day": "2026-11-24", "score": 73, "parts": 3, "of": 3, "formula_v": 1, "computed_at": "2026-11-24T09:55:00+13:00"}
```
- `score` 0..100 or `null` (must be sent), `parts` 0..`of`, `of` 1..10, `formula_v` 1..1000 (the hub's own Progress formula
  version, not Health Age's), `computed_at` with a timezone. `extra=forbid`: no part values, ever.
- One row per runner and day. Last write wins on `computed_at` (clamped to now + 2 min); an equal one goes to the later
  arrival, so a later `score: null` for today replaces a number. Reply `{"status": "applied"}`, `{"status": "stale"}`
  (an older `computed_at`: drop it) or `{"status": "rejected", "reason": "day"}` (`day` outside today-35..today in the
  runner's zone). Gate miss 404.
- Does not count as overlay use for the idle purge. Logged as a status only, never the score.

### Deletion and export
`overlay_measured`, `overlay_activities` and `overlay_fixed_slots` go with `DELETE /v1/overlay/data`, `DELETE /v1/me` and the idle
purge, are in the nightly backup, and are exported as `measured`, `activities`, `fixed_slots` (`overlay_slot_missed` likewise, as
`slots_missed`). Measured and activity writes do
**not** count as overlay use for the idle purge. A client that gets the gate's 404 drops its queue and does not backfill by
itself when the overlay is switched on again. These values are never logged or put in a model prompt
(one exception, off by default: "The coach may see my other sports" above).

`overlay_progress` (the daily Progress score, see below) goes the same ways and is exported as `progress`
(`[{day, score, parts, of, formula_v, computed_at}]`).

`DELETE /v1/overlay/app` with the hub's token removes all five plus the hub's `overlay_vitals` rows (reply adds `measured`,
`activities`, `fixed_slots`, `progress`, plus `slots_missed` when `coach_sports` is on or `> 0` and `vitals` when `> 0`), and
no other app's rows. After its own app-delete the hub **drops its outbox** (queued measured values, activities, deletes and fixed
slots) and does not backfill by itself. The hub sees other apps' week rows only with `GET /v1/overlay?with=others`.

### Deck fitness (`COMPANION_DECK_FITNESS`, default OFF)
Behind `COMPANION_DECK_FITNESS=1`. When off, every new write/internal route answers `404`, no `vo2` rows are written or
seeded, and `GET /v1/overlay` is unchanged byte for byte.

- `POST /v1/overlay/vitals` (hub token only) and `POST /v1/gym/bests` (Gym token only):
  `{"items": [{"day": "2030-01-05", "metric": "strain", "value": 9.5, "low": 8.0, "high": 11.0, "computed_at": "2030-01-05T20:00:00Z"}]}`.
  1..200 items, `extra=forbid`, own rate limiter (120/h per route), never touches `last_overlay_at`, never logs health values.
  Health owns `recovery` (0..100), `strain` (0..21; optional target `low`/`high`, both or neither, `0 <= low <= high <= 21`),
  `weight_kg` (20..400) and `body_fat_pct` (2..70). Gym owns `bench_1rm_kg` (1..500) and `chin_ups` (1..100, whole). Sending
  a metric the app does not own is `422`. `value: null` stores a tombstone keeping `computed_at` so an older queued value
  cannot bring the day back. Day window `[today-183, today]` in the runner's zone (outside = counted in `rejected`). Last
  write wins per `(day, metric)` on `computed_at` clamped to `now + 2 min`; equal = later arrival wins. Reply 200
  `{"status": "ok", "applied": n, "stale": n, "rejected": n}`.
- `DELETE /v1/overlay/vitals` (hub) and `DELETE /v1/gym/bests` (Gym): delete all metrics owned by that app. Works even when
  the feature switch or overlay is off. Reply 200 `{"status": "ok", "removed": n}`.
- `vo2` rows (owner `server`) are written to `overlay_vitals` when `PUT /v1/overlay/profile` updates a complete profile while
  `COMPANION_DECK_FITNESS` is on, seeded once from complete stored profiles, and deleted when the Health Age switch
  is removed; `vo2: null` deletes only the reading of the `as_of` it clears.
- `overlay_vitals` is in `OVERLAY_TABLES` (wiped by `DELETE /v1/overlay/data`, `DELETE /v1/me` and the idle purge), backed up
  with the other overlay tables, exported under `vitals`, and removed per owning app in `DELETE /v1/overlay/app` (reply adds
  `vitals` only when `> 0`).
- Local server-to-server routes (not in OpenAPI; `Authorization: Bearer <COMPANION_DECK_TOKEN>`, runner fixed by
  `COMPANION_DECK_USER`; every refusal is `404` including switch off, empty token, wrong token, or any of
  `cf-connecting-ip`, `x-forwarded-for`, `forwarded`, `x-real-ip` present):
  - `GET /internal/deck/fitness` -> `{"v": 1, "day": "YYYY-MM-DD", "metrics": { ...all nine metrics... }}`.
  - `GET /internal/deck/trend?metric=<metric>` -> `{"v": 1, "day": "YYYY-MM-DD", "metric": "...", "points": [["YYYY-MM-DD", value], ...], "older": {"label": "WHOOP" | "estimated", "points": [...]}}`
    (`metric` must be one of the nine `deck_fitness.METRICS` keys, else 404; real readings only, oldest first, one per local
    day in `[day-183, day]`, at most 184, rounded like `value` with `chin_ups` whole; two runs on one day use the fastest;
    `strain` carries no target; `"older"` is optional and omitted when empty: `"estimated"` for backfilled `fitness_age`
    rows, `"WHOOP"` from `whoop_daily` strictly before the first own reading for `recovery` and `strain`, never for other
    metrics, with no day in both lists). `habit_score` also has today's score while it can still change, uses the habit day
    (to 04:00) as `day`, leaves out a day without a score, and adds `"live_day"` (today when it has a point, else null) and
    `"avg_7d"` / `"avg_30d"` (whole numbers over final days before today, or null).
  - `POST /internal/coach/message` `{"msg_id": "...", "text": "..."}` -> 200 `{"status": "accepted"}` (idempotent per
    `msg_id`) or 409 `{"status": "off"}` when the coach gate says no. Routes through `CoachChat.accept` and sends the reply
    to Telegram as normal.
  - `GET /internal/coach/reply?msg_id=...` -> `{"state": "pending"}` | `{"state": "replied", "text": "..."}` |
    `{"state": "failed"}` | 404 unknown. Only looks up the configured runner's own jobs created through
    `POST /internal/coach/message`, and never returns text until the coach has sent it.

## Changelog

- Deck trend (contract v1): local `GET /internal/deck/trend?metric=<metric>` behind `COMPANION_DECK_FITNESS`, sharing source
  reading with `/internal/deck/fitness`.

- Deck fitness (contract v1): `overlay_vitals` (`vitals` in export), `POST/DELETE /v1/overlay/vitals`, `POST/DELETE /v1/gym/bests`,
  and local `/internal/deck/fitness`, `/internal/coach/message`, `/internal/coach/reply` behind `COMPANION_DECK_FITNESS`.

- Progress score (fitness-score-link plan, phase 1): `overlay_progress`, `PUT /v1/overlay/progress`, `progress` in
  `GET /v1/overlay` (additive) and in the export; the hub's app delete counts it as `progress`. The table and its deletes
  and export shipped one release before the route, so a rollback to that release leaves no rows behind.
- Token scoping (fitness-score-link plan, phase 1): each app's token reaches only its routes (table under "Gate"); a refused app
  gets 404. Changes for existing callers: a `health` or `gym` token loses `/v1/me*`, `/v1/runs*` and `DELETE /v1/overlay`;
  `run` loses the hub's routes (measured, activities, fixed-slots); `gym` loses every overlay write (it reads only until Gym
  gets its link). Neither app calls a route it lost (checked against both clients). Hub week-plan and non-hub fixed-slots
  answer 404 instead of 422.

- Health Supreme (S1-S4): Health Age `formula_v` 2 **resets every series**: v1 snapshots stay stored, are not shown, and
  nothing is recomputed. Accepted by the lead: `health_age_daily` had 0 rows on 2-Dec-2026 and the overlay allowlist is the
  owner only, so there is no trend to lose. No split deploy. Also added: app `health`, measured values, activities, fixed slots.
- Gym token narrowed (Gym sentence box): `GET /v1/overlay` is no longer in the `gym` scope, so a Gym token reaches only `POST /v1/gym/edit`
  plus the two unscoped self-service routes. No shipped Gym client called it (checked 13-Dec in the Gym repo). When Gym gets its plan link,
  re-add `gym` to `overlay_read` (and the ownership tests read as Gym through the service until then).
