"""Is the coach's model reachable? One alert when it is not, and no background retries against a refusal.

Review P0-1 (23-Nov): every model call failed for nine days (OpenRouter http_402, credit out) and nothing said so; the
briefing retried every 6 hours forever. Now, across chat, briefing and proactive jobs (any backend):
  - 3 jobs in a row whose model call failed -> one alert per streak (alerts table -> flush-alerts cron -> notify);
  - a refusal (http_401/402: login, credit or quota) -> one alert per streak at once, and background work (briefings,
    proactive messages) stops calling the model for HARD_PAUSE_H (HARD_PAUSE_CLI_H on claude-cli). A restart (a key or backend change) lifts the pause, so
    the first job after it is the probe. Chat still tries: a runner's message is one call, and its success ends the streak.
Gate outcomes (caps, holds, coalesced, no session) say nothing about the model and are skipped.
"""
from __future__ import annotations

import logging
from collections import Counter
from datetime import datetime, timedelta

from .. import db
from ..rails import add_alert
from ..timeutil import now_utc, parse_iso

log = logging.getLogger("companion")

STREAK_ALERT = 3
# 403 is left out: OpenRouter answers one flagged message with a moderation 403, which says nothing about the backend.
HARD = ("http_401", "http_402")
HARD_PAUSE_H = 24        # OpenRouter credit does not come back by itself
HARD_PAUSE_CLI_H = 5     # a Max usage limit resets within hours
FAIL_PREFIXES = ("http_", "timeout", "transport", "bad_json", "bad_response", "llm_unavailable", "deadline", "empty")
PROCESS_START = now_utc()


def classify(outcome: str | None) -> str | None:
    """'ok' when the model answered (even if the validator then refused it), 'fail' when the call failed, else None."""
    o = outcome or ""
    if o in ("ok", "repaired", "tool_loop") or o.startswith("rejected:") or o.endswith((":ok", ":repaired")):
        return "ok"
    if o.startswith(FAIL_PREFIXES):
        return "fail"
    return None


def streak(c) -> list[dict]:
    """The current run of failed jobs, newest first (empty when the newest classified job succeeded)."""
    out: list[dict] = []
    # The alert key is the streak's first job, so the scan must reach it: 5000 rows is far past any real streak (it stops at
    # the last ok) and bounds the cost on /healthz and inside briefing.enqueue's write lock.
    for r in c.execute("SELECT id, kind, outcome, COALESCE(replied_at, claimed_at, created_at) AS ts FROM coach_jobs "
                       "WHERE kind IN ('chat','briefing','proactive') AND outcome IS NOT NULL ORDER BY id DESC LIMIT 5000"):
        k = classify(r["outcome"])
        if k == "ok":
            break
        if k == "fail":
            out.append(dict(r))
    return out


def _hard(o: str) -> bool:
    return o.startswith(HARD)


def record(c, s, now: datetime) -> None:
    """After a coach job settles: raise the alerts the current streak calls for (once per streak: the key carries the
    streak's first job id)."""
    st = streak(c)
    if not st:
        return
    first = st[-1]["id"]
    counts = ", ".join(f"{o} x{n}" for o, n in Counter(r["outcome"] for r in st).most_common(4))
    where = getattr(s, "llm_label", "openrouter")
    if _hard(st[0]["outcome"]):
        what = {"http_402": "out of credit or over its usage limit (OpenRouter credit, or Ricki's Max usage limit)",
                "http_401": "not logged in or the key was refused"}.get(st[0]["outcome"][:8], "refused the request")
        if add_alert(c, f"coach-llm-hard:{first}", "Run Supreme coach: the model backend refused",
                     f"Backend {where} is {what} ({st[0]['outcome']}). Briefings and proactive messages stop calling it for "
                     f"{pause_h(s)} h or until companion.service restarts; chat replies fall back to the template.", now):
            log.error("coach llm refused: %s (backend %s)", st[0]["outcome"], where)
    if len(st) >= STREAK_ALERT:
        if add_alert(c, f"coach-llm-down:{first}", "Run Supreme coach: model calls failing",
                     f"The last {len(st)} coach jobs (chat, briefing, proactive) got no model answer: {counts}. Backend: {where}. "
                     "Runners get templates or nothing until it recovers. Check: journalctl --user -u companion.service "
                     "-u companion-llm.service -n 50.", now):
            log.error("coach llm failing: %d jobs in a row (%s)", len(st), counts)


def pause_h(s) -> int:
    return HARD_PAUSE_CLI_H if getattr(s, "llm_backend", "openrouter") == "claude-cli" else HARD_PAUSE_H


def background_blocked(c, now: datetime, s=None) -> bool:
    """True while the newest model result is a refusal from this process's lifetime, younger than the pause."""
    st = streak(c)
    if not st or not _hard(st[0]["outcome"]):
        return False
    try:
        ts = parse_iso(st[0]["ts"])
    except (TypeError, ValueError):
        return False
    return ts >= PROCESS_START and now - ts < timedelta(hours=pause_h(s))


def failing(path: str) -> int:
    """Length of the current failure streak (for /healthz). Never raises."""
    try:
        with db.ro(path) as c:
            return len(streak(c))
    except Exception:
        return 0


def after_job(s, now: datetime | None = None) -> None:
    """Never raises: bookkeeping must not take a job down."""
    try:
        with db.tx(s.db_path) as c:
            record(c, s, now or now_utc())
    except Exception as e:
        log.error("coach llm health check failed: %s", type(e).__name__)

