# Gym sentence box: POST /v1/gym/edit

Status: code and stubbed tests only (`tests/test_gym_edit.py`). Not deployed, no live DB write, no real provider call made.
Contract owner: the Gym phone lane builds to this exactly. Approved by Ricki on card b_aab5a17744e9.

## Contract
Request (extra fields anywhere are 422; body limit 8 KB):
`{sentence: str 1..280, catalog: {blocks: [str], equipment: [str], gyms: [str]}}` (names 1..40 chars; max 60/80/20 entries).
Response 200: `{edits: [...], note: str|null}` with edits of exactly these shapes:
- `{op:"add_block", block, (day and minutes optional in the request, always returned, null if omitted) day:'mon'..'sun'|null, minutes:int 5..60|null}`
- `{op:"add_equipment", gym, item}`
- `{op:"add_gym", name, equipment:[str]}`

Server-side validation of every edit (the model's answer is never trusted): block must be in `catalog.blocks` or the fixed list
(core, flexibility, plyometrics, mobility, cardio); `gym` in `catalog.gyms`; `item` and every `equipment` entry in
`catalog.equipment`; an `add_gym` name must be new, match `[A-Za-z0-9 '&.-]` (<=40, has a letter) and appear in the user's own
sentence. Unknown ops, extra/missing keys, bad enums or ranges: that edit is dropped, never repaired. Max 8 edits, duplicates
collapsed. Unparseable answer, model error, timeout or HTTP error: `{edits: [], note: "Could not understand, try the editor"}`
(HTTP 200; the phone cannot tell a model outage from a misparse, by design). A note containing a URL is dropped; notes are cut at 100 chars.

Gates, in order, all 404 so the app keeps its token: token app must be `gym`; `COMPANION_GYM_EDIT=1` (kill switch, default OFF);
runner on `COMPANION_GYM_EDIT_ALLOWLIST` (u_..., `T<n>`, or `telegram:<chat>`; empty = nobody; its own list, overlay/coach lists not
reused); route backend usable (`COMPANION_GYM_EDIT_BACKEND`, below: bad value or no key = 404); and, when the route backend is claude-cli (`inherit` on a claude-cli global), the runner must also be an operator or on the coach allowlist (same rule as
`writer._cli_scope`: that backend is Ricki's Max plan, not ZDR). Then 20 calls per runner per hour (429), in memory, one worker; a body refused with 422 still spends a call. No token = 401 for any well-formed JSON body (tested); malformed JSON gets 422 before auth,
because FastAPI parses the body first.

Timing (inherit + claude-cli only): the call waits for a sidecar slot and a cold `claude -p`; on claude-cli a response may take up to ~35 s. The client timeout must be >= 40 s.

## The Gym token (app="gym")
- **Reaches:** `POST /v1/gym/edit` (when the flag and allowlist allow), `DELETE /v1/overlay/app` (deletes only Gym's own rows) and
  `POST /v1/devices/self/revoke`. Everything else (`/v1/me*`, `/v1/runs*`, every `/v1/overlay*` route including GET) is 404. Tested
  (`tests/test_token_scope.py`). Until this commit `GET /v1/overlay` was also open to it (still gated by overlay flag + allowlist + opt-in).
- **Issue:** per-install enrolment already exists. `POST /v1/enrol/start {"app":"gym"}` returns a nonce + poll_secret + Telegram deep link;
  the chat must be on `COMPANION_ALLOWED_IDS` (Ricki; enrolment is closed otherwise) and sends `/start <nonce>` to the companion bot; the bot replies with a
  6-digit code (15 min TTL, 5 attempts); the app calls `POST /v1/enrol/status` to poll and `POST /v1/enrol/confirm {nonce, poll_secret, code}`,
  which returns a 256-bit token (only its keyed hash is stored). So the phone lane can drop any compile-time token.
- **Revoke:** `POST /v1/devices/self/revoke` (token stops working, data untouched), or re-enrolling `gym` (rotates only Gym's token, never
  Run's). There is no operator CLI/route to revoke one device; ops would delete the `devices` row by hand. Unverified on the live host.
- **Enable for Ricki:** enrol as above, then add his id to `COMPANION_GYM_EDIT_ALLOWLIST` and set `COMPANION_GYM_EDIT=1`.

## What is sent
One chat completion through `llm.post` (the same choke point as the Run coach and safety screen) containing: a fixed system prompt,
the sentence, and the catalog names. Nothing else can arrive (forbid-extra on the request). Body carries
`provider: {zdr: true, data_collection: "deny", allow_fallbacks: false}`, model `COMPANION_GYM_EDIT_MODEL` (default
`anthropic/claude-haiku-5.5`), max_tokens 400, temperature 0, reasoning off, no retry. Timeout `gym_edit_timeout_s`: 12 s on the openrouter route (capped at 12 s even when the global is claude-cli), 30 s via `config.CLI_TIMEOUTS` only on `inherit` + claude-cli (the sidecar slot wait counts against it).
X-Title is `Run Supreme gym sentence box`.

## What is retained
- Companion server: nothing. The sentence, catalog and answer are not stored; logs hold one line per call
  (`gym_edit outcome=<ok|unparsed|timeout|http_NNN|...> edits=<n> dropped=<n>`). Tested (caplog + full DB dump).
  Not covered: process memory during the call, and anything the host/uvicorn/proxy might log. Uvicorn access log is off
  per DEPLOY.md, and request bodies are not in access logs anyway; unverified on the live host.
- Provider: OpenRouter, pinned per route. `COMPANION_GYM_EDIT_BACKEND` = `openrouter` (default) | `inherit`. On `openrouter` the call goes
  to OpenRouter with `provider {zdr: true, data_collection: "deny", allow_fallbacks: false}` and the companion's own key
  (`COMPANION_OPENROUTER_KEY`; `OPENROUTER_API_KEY` only under `COMPANION_ALLOW_SHARED_KEY`), whatever `COMPANION_LLM_BACKEND` is. It never
  touches the claude-cli sidecar socket, and the Run coach stays on claude-cli. No usable key, or any other value (typos included): the route
  is OFF (404), never a fallback to claude-cli. `inherit` follows the global backend (old behaviour: on claude-cli the sentence goes to
  `claude -p` on the Max login, not ZDR, and the operator/coach-allowlist rule applies; that rule is skipped on `openrouter`).
  Timeout on `openrouter` is 12 s (not the CLI 30 s). Unverified: the OpenRouter account-level ZDR toggle must be checked before
  enabling (the `zdr` flag alone is per request); no real OpenRouter call has been made. Also unverified: whether `anthropic/claude-haiku-5.5` has a zero-retention endpoint on OpenRouter at all; with `allow_fallbacks: false` and none available, every call returns "Could not understand", visible only as a WARNING `gym_edit outcome=http_4xx`.
- The key needs a credit limit set on the OpenRouter side (nothing here caps spend beyond 20/h/runner and max_tokens 400).
- Cost is NOT in the coach ledger/monthly cap (not metered, also on openrouter). Bounded only by the 20/h/runner limit and max_tokens 400.

## Operations
- Failures (timeout, transport, http_NNN, unparsed) are logged at WARNING as `gym_edit outcome=...`; the phone only sees the fallback note.
- The sidecar (`llm_broker`) now skips its health counters for calls titled `Run Supreme gym sentence box` (`complete(count=False)`), so
  gym timeouts cannot raise `consecutive_failures`, flip `/healthz` or trigger the coach alert. This needs the sidecar restarted with
  this commit, or old sidecars still count them. Gym failures are therefore not visible in sidecar stats either; use the log line.
- The sidecar has 2 parallel slots shared with the whole coach (cards, chat, screen, briefing). A gym call can wait for a slot or
  take one from a coach turn. Fine for Ricki only; re-check load before widening the allowlist.
- Known limit: `add_gym` names are ASCII only (`NAME_RE`), so a gym called "Fité" is dropped.

## Deploy steps (LATER; needs a separate yes from Ricki)
1. Merge the PR; run the full suite on CI (>25 min locally); run `~/tools/validation/scripts/` checks.
2. Restart the sidecar too (broker change above). Check the OpenRouter ZDR toggle, set a credit limit on the key, and make sure `COMPANION_OPENROUTER_KEY` is in the env file.
3. In `~/.secrets/companion.env`: `COMPANION_GYM_EDIT_ALLOWLIST=<Ricki's id>`; leave `COMPANION_GYM_EDIT` unset (OFF).
4. Deploy per DEPLOY.md (restart `companion.service`), check `/healthz`.
5. Set `COMPANION_GYM_EDIT=1`, restart, test once with a synthetic sentence from a gym-app token. Rollback: unset the flag, restart.
6. Phone lane ships only after step 5 passes.
