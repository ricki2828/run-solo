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


def cli_allowed(s, uid: str | None) -> bool:
    """May a model call for this runner go out on this backend? Always on OpenRouter; on claude-cli only for a runner in the
    EXPLICIT operator list (COMPANION_COACH_OPERATORS). Not Settings.is_operator: that falls back to COACH_MEMORY_OVERRIDE
    when the list is unset, which is right for cap exemptions and wrong here (Opus gate on #489, P1)."""
    if getattr(s, "llm_backend", "openrouter") != "claude-cli":
        return True
    return bool(uid) and uid in (getattr(s, "coach_operators", None) or frozenset())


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
    if not cli_allowed(s, uid):
        raise Refused("claude-cli is for operators only")
    if s.llm_backend != "claude-cli":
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
