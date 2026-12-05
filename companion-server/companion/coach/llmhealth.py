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

from .. import db, llm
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


def split(s) -> bool:
    """Two live routes at once (open-mode PR2): operators on the claude-cli sidecar, everyone else on OpenRouter. Only then
    are streaks and pauses kept per route (W2); otherwise there is one route and one streak, exactly as before."""
    return (s is not None and getattr(s, "llm_backend", "openrouter") == "claude-cli"
            and getattr(s, "llm_others", "none") == "openrouter")


def routes(s) -> tuple[str | None, ...]:
    return ("claude-cli", "openrouter") if split(s) else (None,)


def _where(s, route: str | None) -> tuple[str, tuple]:
    """SQL limiting coach_jobs to one route's runners (by the explicit operator list, as llm.route does). No schema change:
    a job's route is its runner's route now, which is what a pause should follow."""
    if route is None or not split(s):
        return "", ()
    ops = tuple(sorted(getattr(s, "coach_operators", None) or ()))
    marks = ",".join("?" * len(ops))
    if route == "claude-cli":
        return (f" AND user_id IN ({marks})", ops) if ops else (" AND 0", ())
    return (f" AND (user_id IS NULL OR user_id NOT IN ({marks}))", ops) if ops else ("", ())


def streak(c, s=None, route: str | None = None) -> list[dict]:
    """The current run of failed jobs, newest first (empty when the newest classified job succeeded); for one route when
    `route` is given and two routes are live."""
    out: list[dict] = []
    where, args = _where(s, route)
    # The alert key is the streak's first job, so the scan must reach it: 5000 rows is far past any real streak (it stops at
    # the last ok) and bounds the cost on /healthz and inside briefing.enqueue's write lock.
    for r in c.execute("SELECT id, kind, outcome, COALESCE(replied_at, claimed_at, created_at) AS ts FROM coach_jobs "
                       "WHERE kind IN ('chat','briefing','proactive') AND outcome IS NOT NULL" + where +
                       " ORDER BY id DESC LIMIT 5000", args):
        k = classify(r["outcome"])
        if k == "ok":
            break
        if k == "fail":
            out.append(dict(r))
    return out


def _hard(o: str) -> bool:
    return o.startswith(HARD)


def record(c, s, now: datetime) -> None:
    """After a coach job settles: raise the alerts each route's current streak calls for (once per streak: the key carries
    the streak's first job id)."""
    for route in routes(s):
        _record(c, s, now, route)


def _record(c, s, now: datetime, route: str | None) -> None:
    st = streak(c, s, route)
    if not st:
        return
    first = st[-1]["id"]
    counts = ", ".join(f"{o} x{n}" for o, n in Counter(r["outcome"] for r in st).most_common(4))
    where = route or getattr(s, "llm_label", "openrouter")
    if _hard(st[0]["outcome"]):
        what = {"http_402": "out of credit or over its usage limit (OpenRouter credit, or Ricki's Max usage limit)",
                "http_401": "not logged in or the key was refused"}.get(st[0]["outcome"][:8], "refused the request")
        if add_alert(c, f"coach-llm-hard:{first}", "Run Supreme coach: the model backend refused",
                     f"Backend {where} is {what} ({st[0]['outcome']}). Briefings and proactive messages stop calling it for "
                     f"{pause_h(s, route)} h or until companion.service restarts; chat replies fall back to the template.", now):
            log.error("coach llm refused: %s (backend %s)", st[0]["outcome"], where)
    if len(st) >= STREAK_ALERT:
        if add_alert(c, f"coach-llm-down:{first}", "Run Supreme coach: model calls failing",
                     f"The last {len(st)} coach jobs (chat, briefing, proactive) got no model answer: {counts}. Backend: {where}. "
                     "Runners get templates or nothing until it recovers. Check: journalctl --user -u companion.service "
                     "-u companion-llm.service -n 50.", now):
            log.error("coach llm failing: %d jobs in a row (%s)", len(st), counts)


def pause_h(s, route: str | None = None) -> int:
    r = route or ("claude-cli" if getattr(s, "llm_backend", "openrouter") == "claude-cli" else "openrouter")
    return HARD_PAUSE_CLI_H if r == "claude-cli" else HARD_PAUSE_H


def background_blocked(c, now: datetime, s=None, uid: str | None = None) -> bool:
    """True while the newest model result (on this runner's route, when two are live) is a refusal from this process's
    lifetime, younger than the pause. A Max limit no longer pauses OpenRouter runners, nor the reverse (W2)."""
    route = llm.route(s, uid) if (uid is not None and split(s)) else None
    st = streak(c, s, route)
    if not st or not _hard(st[0]["outcome"]):
        return False
    try:
        ts = parse_iso(st[0]["ts"])
    except (TypeError, ValueError):
        return False
    return ts >= PROCESS_START and now - ts < timedelta(hours=pause_h(s, route))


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

