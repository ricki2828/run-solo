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
reused). Then 20 calls per runner per hour (429), in memory, one worker; a body refused with 422 still spends a call. No token = 401 before the body is read.

## What is sent
One chat completion through `llm.post` (the same choke point as the Run coach and safety screen) containing: a fixed system prompt,
the sentence, and the catalog names. Nothing else can arrive (forbid-extra on the request). Body carries
`provider: {zdr: true, data_collection: "deny", allow_fallbacks: false}`, model `COMPANION_GYM_EDIT_MODEL` (default
`anthropic/claude-haiku-5.5`), max_tokens 400, temperature 0, reasoning off, 12 s timeout, no retry.

## What is retained
- Companion server: nothing. The sentence, catalog and answer are not stored; logs hold one line per call
  (`gym_edit outcome=<ok|unparsed|timeout|http_NNN|...> edits=<n> dropped=<n>`). Tested (caplog + full DB dump).
  Not covered: process memory during the call, and anything the host/uvicorn/proxy might log. Uvicorn access log is off
  per DEPLOY.md, and request bodies are not in access logs anyway; unverified on the live host.
- Provider: depends on the backend, and this is NOT verified here.
  - `COMPANION_LLM_BACKEND=openrouter`: OpenRouter honours `zdr`/`data_collection: deny` per its docs, but the Run coach's own deploy
    notes require the account-level ZDR toggle as well. Unverified for this route; check the toggle before enabling.
  - `claude-cli` (the code default per `config.DEFAULT_LLM_BACKEND`): the `provider` object is ignored by the sidecar; the text
    goes to `claude -p` on the Max login, under Anthropic's consumer terms, not an OpenRouter ZDR route. If Ricki wants the sentence box
    on ZDR only, set `COMPANION_LLM_BACKEND=openrouter` (affects every coach call) or add a per-route backend; not built.
- Cost is NOT in the coach ledger/monthly cap (not metered). Bounded only by the 20/h/runner limit and max_tokens 400.

## Deploy steps (LATER; needs a separate yes from Ricki)
1. Merge the PR; run the full suite on CI (>25 min locally); run `~/tools/validation/scripts/` checks.
2. Confirm the backend/provider choice above, and the OpenRouter ZDR toggle if on openrouter.
3. In `~/.secrets/companion.env`: `COMPANION_GYM_EDIT_ALLOWLIST=<Ricki's id>`; leave `COMPANION_GYM_EDIT` unset (OFF).
4. Deploy per DEPLOY.md (restart `companion.service`), check `/healthz`.
5. Set `COMPANION_GYM_EDIT=1`, restart, test once with a synthetic sentence from a gym-app token. Rollback: unset the flag, restart.
6. Phone lane ships only after step 5 passes.
