"""One way out to the model for every coach call site (card writer, coach chat, safety screen, briefing, memory, research).

Two backends, chosen by COMPANION_LLM_BACKEND (Settings.llm_backend):
  openrouter (default)  POST {openrouter_url}/chat/completions with the key, exactly as before.
  claude-cli            POST the same OpenAI-shaped body to the companion-llm sidecar (companion/llm_broker.py) over its unix
                        socket. The sidecar runs `claude -p` on Ricki's Max login and answers in the same OpenAI shape, so
                        every caller's parsing, validators and fallbacks stay as they are. companion.service cannot run claude
                        itself (ProtectHome=tmpfs, MemoryMax=200M, no user bus), the same reason the render worker is separate.

Failures keep their HTTP meaning, so the callers' existing handling applies: 402 (quota), 401 (login) and 4xx are never
retried; 429 and 5xx get the callers' one retry. A socket that is down raises `Unavailable` and opens a short breaker, so a
dead sidecar costs one failed connect per BREAKER_S, not a retry storm; callers record it as outcome `llm_unavailable`.
"""
from __future__ import annotations

import threading
import time

import httpx

BREAKER_S = 30.0
SIDE_URL = "http://companion-llm/v1/chat/completions"
UNAVAILABLE = "llm_unavailable"


class Unavailable(httpx.TransportError):
    """The sidecar socket is missing or refused (or the breaker is open). A TransportError, so any caller that only
    catches httpx.HTTPError still fails closed."""


class Refused(Unavailable):
    """A claude-cli call for anyone who is not an operator (or for no runner at all). Raised before any connect: the sidecar
    runs on Ricki's own Max plan, which is for his use only (open-mode eng-review 5-Dec, B1). A subclass of Unavailable so a
    caller that forgets it still fails closed; callers record it as BACKEND_SCOPE, which is never counted as an outage."""


BACKEND_SCOPE = "backend_scope"

# The consent-sheet wording each route needs (open-mode PR3a). The gate, /v1/me coach_offer and the consent PUT all read
# this, so a new sheet (say "or2") is one edit here (Opus P3-2 on #492). The app echoes coach_offer.wording.
WORDING = {"openrouter": "or1", "claude-cli": "max1"}

# The only OpenRouter hosts any call may use: the two the consent copy names ("hosted by Google Cloud or Amazon Web
# Services"). Live check 5-Dec (openrouter.ai/api/v1/endpoints/zdr): the ZDR endpoints for claude-sonnet-5.5 and
# claude-haiku-5.5 are exactly these, safety_retention false. post() sets them on every OpenRouter body, with zdr, no data
# collection and no fallbacks, so the copy is true by construction (t88 5-Dec, copy-trace.md F3).
ZDR_HOSTS = ("google-vertex", "amazon-bedrock")


def route(s, uid: str | None) -> str | None:
    """Where a model call for this runner goes: "claude-cli", "openrouter", or None (no model at all).

    Primary openrouter: everyone to OpenRouter, exactly as before (replay and the simulator force this with no key to mean "no
    model"; llm_ready stays false for them). Primary claude-cli: a runner in the EXPLICIT operator list
    (COMPANION_COACH_OPERATORS; not Settings.is_operator, whose MEMORY_OVERRIDE fallback is for caps only, #489 P1) goes to
    the sidecar; everyone else follows COMPANION_LLM_OTHERS, and "openrouter" with no key is None (fail closed, W5).
    No runner (uid None) is None on claude-cli. A runner is never moved to the other backend when theirs fails."""
    if getattr(s, "llm_backend", "openrouter") != "claude-cli":
        return "openrouter"
    if not uid:
        return None
    if uid in (getattr(s, "coach_operators", None) or frozenset()):
        return "claude-cli"
    if getattr(s, "llm_others", "none") == "openrouter" and getattr(s, "openrouter_key", None):
        return "openrouter"
    return None


def cli_allowed(s, uid: str | None) -> bool:
    """May any model call for this runner go out at all (PR1's name, kept): route() is not None."""
    return route(s, uid) is not None


def others_without_key(s) -> bool:
    """Misconfiguration W5: non-operators are meant to use OpenRouter on the claude-cli primary, but there is no key."""
    return (getattr(s, "llm_backend", "openrouter") == "claude-cli" and getattr(s, "llm_others", "none") == "openrouter"
            and not getattr(s, "openrouter_key", None))


def timeout(s, name: str, uid: str | None) -> float:
    """A per-call timeout for this runner's route (W1). The Settings fields hold the primary backend's values (from_env puts
    the slow claude-cli ones there); a runner routed to OpenRouter on the claude-cli primary gets the OpenRouter defaults."""
    if getattr(s, "llm_backend", "openrouter") == "claude-cli" and route(s, uid) == "openrouter":
        import dataclasses
        f = {x.name: x for x in dataclasses.fields(type(s))}.get(name)
        if f is not None and f.default is not dataclasses.MISSING:
            return f.default
    return getattr(s, name)


_lock = threading.Lock()
_clients: dict[str, httpx.Client] = {}
_open_until: dict[str, float] = {}


def _client(sock: str) -> httpx.Client:
    with _lock:
        c = _clients.get(sock)
        if c is None:
            c = _clients[sock] = httpx.Client(transport=httpx.HTTPTransport(uds=sock))
        return c


def reset() -> None:
    """Tests: forget clients and breakers."""
    with _lock:
        for c in _clients.values():
            c.close()
        _clients.clear()
        _open_until.clear()


def post(s, http: httpx.Client, body: dict, timeout: float, title: str, *, uid: str | None) -> httpx.Response:
    """One call for runner `uid` (None: no runner). Raises httpx exceptions like a plain post (TimeoutException, Unavailable,
    HTTPError), and Refused, before connecting, for a claude-cli call that is not for an operator. `uid` has no default on
    purpose: every call site must say who the call is for."""
    where = route(s, uid)
    if where is None:
        raise Refused("no model for this runner on this backend")
    if where == "openrouter":
        body = {**body, "provider": {**(body.get("provider") or {}), "only": list(ZDR_HOSTS), "zdr": True,
                                     "data_collection": "deny", "allow_fallbacks": False}}
        return http.post(f"{s.openrouter_url}/chat/completions", json=body, timeout=timeout,
                         headers={"Authorization": f"Bearer {s.openrouter_key}", "X-Title": title})
    sock = s.llm_socket
    if time.monotonic() < _open_until.get(sock, 0.0):
        raise Unavailable("breaker open")
    try:
        # The sidecar kills claude a little before the caller gives up, so its 504 arrives before our own timeout.
        return _client(sock).post(SIDE_URL, json=body, timeout=timeout + 2.0,
                                  headers={"X-Deadline-S": f"{max(1.0, timeout - 0.5):.1f}", "X-Title": title})
    except (httpx.ConnectError, FileNotFoundError, ConnectionRefusedError) as e:
        _open_until[sock] = time.monotonic() + BREAKER_S
        raise Unavailable(type(e).__name__) from None
