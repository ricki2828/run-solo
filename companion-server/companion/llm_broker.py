"""companion-llm: the sidecar that answers the companion's model calls with `claude -p` on Ricki's Max login.

    python -m companion.llm_broker --socket ~/companion-data/llm/llm.sock

Why a sidecar: companion.service cannot run claude (ProtectHome=tmpfs hides the binary and the login, MemoryMax=200M is
less than one claude process, and it has no user bus for systemd-run). This process holds no companion secret: no bot
token, no DB. It reads one OpenAI-shaped chat-completions body per request on a unix socket and answers in the same shape.

Rules it keeps (memory: pattern-claude-p-from-capped-service):
  - the caller never chooses flags: only the model (mapped to an alias, unknown = refused), system text, messages, an
    optional tool list and an optional JSON schema are read; the argv is built here;
  - each call runs in its own `systemd-run --user --scope` with MemoryMax, from a cwd outside $HOME (no CLAUDE.md is
    loaded), with no tools, no MCP, no settings, no session saved, `--effort low`, and an allowlisted env (no API keys:
    paid-plan login only);
  - at most MAX_PARALLEL calls at once; the wait counts against the caller's deadline; the scope is killed at the deadline;
  - the socket dir is 0700, the socket 0600, and a peer whose uid is not ours is dropped (SO_PEERCRED).

Errors keep HTTP meaning for the client: 400 bad request, 401 login problem, 402 Max quota/usage limit, 403 wrong peer,
502 claude failed or gave unusable output, 503 busy or low memory, 504 deadline. GET /healthz reports the state.
Nothing here logs a prompt or a reply, nor claude's own error text (it may quote either). A failed call logs only what
went wrong in words from this file: the error types it recognised (ERROR_TYPES), the exit code and the output sizes.

A long-running sidecar can go bad while claude works everywhere else on the host (31 Dec: 10 calls in a row, 26 hours,
cured by a restart). After RESTART_AFTER failures in a row it exits with RESTART_EXIT once its open calls are answered,
and systemd (Restart=on-failure) starts it again with a fresh view of the disk. Restarts are spaced by RESTART_GAPS_S,
kept in a file beside the socket so the spacing survives the restart; a usage or rate limit never counts towards one.
"""
from __future__ import annotations

import argparse
import errno
import http.server
import json
import logging
import math
import os
import re
import shutil
import socket
import socketserver
import struct
import subprocess
import tempfile
import threading
import time
import uuid
from contextlib import contextmanager
from dataclasses import dataclass, field
from typing import Any

log = logging.getLogger("companion-llm")

MAX_PARALLEL = 2
MAX_BODY = 1024 * 1024
DEFAULT_DEADLINE_S = 60.0
MAX_DEADLINE_S = 240.0
MIN_FREE_MB = 700
SCOPE_MEMORY_MAX = "700M"
WORKDIR = "/var/tmp/companion-llm"   # outside $HOME: no CLAUDE.md above it (~12k tokens a call otherwise)
ENV_KEEP = ("HOME", "USER", "LOGNAME", "LANG", "LC_ALL", "TZ", "XDG_RUNTIME_DIR", "DBUS_SESSION_BUS_ADDRESS", "XDG_CONFIG_HOME")
MODEL_RE = re.compile(r"^(?:anthropic/)?claude-(haiku|sonnet|opus)\b", re.I)
QUOTA_RE = re.compile(r"usage limit|hit your (?:usage |weekly )?limit|(?:5-hour|session|weekly|opus) limit reached|"
                      r"out of (?:extra )?usage|credit balance is too low|weekly limit", re.I)
AUTH_RE = re.compile(r"not logged in|/login|log ?in again|invalid api key|authenticat|oauth|token (?:has )?expired|unauthori[sz]ed", re.I)

# What a failure log may say: these labels, never the text that matched. Add one when a log says "unrecognised".
ERROR_TYPES = tuple((label, re.compile(rx, re.I)) for label, rx in (
    ("bus_unreachable", r"failed to connect to (?:\S+ )*bus|no medium found"),
    ("scope_failed", r"failed to start transient|unit \S+ (?:already exists|was already loaded)|failed to parse \w+="),
    ("executable_missing", r"failed to find executable|failed to execute|command not found|\bexec\b.*(?:no such file|failed)"),
    ("claude_config_bad", r"configuration file at .* is corrupted|configuration error in"),
    ("system_prompt_missing", r"system prompt file not found"),
    ("bad_option", r"unknown option|unknown argument|invalid (?:option|value|argument)|argument missing"),
    ("no_such_file", r"ENOENT|no such file or directory"),
    ("read_only_disk", r"EROFS|read-only file system"),
    ("permission_denied", r"EACCES|EPERM|permission denied|operation not permitted"),
    ("disk_full", r"ENOSPC|EDQUOT|no space left|quota exceeded"),
    ("too_many_files", r"EMFILE|ENFILE|too many open files"),
    ("file_busy", r"EBUSY|ETXTBSY|text file busy|resource busy"),
    ("stale_file", r"ESTALE|stale file handle"),
    ("no_more_processes", r"EAGAIN|resource temporarily unavailable"),
    ("out_of_memory", r"ENOMEM|out of memory|cannot allocate memory|heap limit"),
    ("dns_failed", r"ENOTFOUND|EAI_AGAIN|getaddrinfo"),
    ("network_failed", r"ECONNREFUSED|ECONNRESET|ETIMEDOUT|ENETUNREACH|EHOSTUNREACH|connection error|unable to connect|fetch failed|socket hang up"),
    ("certificate_failed", r"certificate|CERT_"),
    ("overloaded", r"overloaded"),
    ("prompt_too_long", r"prompt is too long"),
    ("json_error", r"JSON Parse error|unexpected (?:token|end of)"),
    ("crash", r"segmentation fault|illegal instruction|core dumped|panic|\b(?:Type|Reference|Syntax|Range)Error\b"),
))

RESTART_AFTER = 3
RESTART_EXIT = 75                       # EX_TEMPFAIL: any non-zero exit makes Restart=on-failure start it again
RESTART_GAPS_S = (0, 900, 3600, 21600)  # wait since the last restart, by how many there were in the last day (then the last one)
RESTART_WINDOW_S = 86400
# Claude started, reached Anthropic and was told to wait: a restart cannot help.
LIMIT_CODES = ("quota", "rate_limited")

ENVELOPE = {
    "type": "object",
    "properties": {
        "reply": {"type": ["string", "null"], "description": "Your message, or null when you are calling tools this turn."},
        "tool_calls": {"type": "array", "items": {
            "type": "object", "properties": {"name": {"type": "string"}, "arguments": {"type": "object"}},
            "required": ["name", "arguments"]}},
    },
    "required": ["reply", "tool_calls"],
}

TOOL_RULES = """

# Tools (this server's protocol)
You cannot run tools yourself. Answer with the JSON object the schema asks for:
- to look something up, put one or more calls in "tool_calls" ({"name": ..., "arguments": {...}}) and set "reply" to null;
  the results come back in the next turn inside <tool_result> blocks;
- when you have what you need, put your message to the runner in "reply" and leave "tool_calls" empty.
Call only the tools listed below, with arguments that match their parameters.
Available tools (JSON):
"""


class BrokerError(Exception):
    def __init__(self, status: int, code: str, detail: str = ""):
        super().__init__(code)
        self.status, self.code, self.detail = status, code, detail   # detail is logged: labels and numbers only


def error_types(text: str) -> str:
    """The ERROR_TYPES labels found in claude's (or systemd-run's) error text. The text itself never leaves here."""
    if not (text or "").strip():
        return "no_error_text"
    return ",".join(label for label, rx in ERROR_TYPES if rx.search(text)) or "unrecognised"


def crash_type(e: BaseException) -> str:
    """An exception as its class, plus the errno name for an OSError; never its message (that carries paths)."""
    no = getattr(e, "errno", None)
    return type(e).__name__ + (f":{errno.errorcode[no]}" if isinstance(no, int) and no in errno.errorcode else "")


# ------------------------------------------------------------------------------------------------ request -> claude
def text_of(content: Any) -> str:
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return "".join(p.get("text", "") for p in content if isinstance(p, dict) and isinstance(p.get("text"), str))
    return ""


def model_alias(model: Any) -> str:
    m = MODEL_RE.match(str(model or "").strip())
    if not m:
        raise BrokerError(400, "unknown_model")
    return m.group(1).lower()


@dataclass
class Plan:
    model: str
    system: str
    prompt: str
    schema: dict | None = None
    mode: str = "text"            # text | tools | json
    thinking_off: bool = False
    extra: dict = field(default_factory=dict)


UNCOUNTED_TITLE = "Run Supreme gym sentence box"   # companion.gym_edit.TITLE; kept as a literal so the broker imports nothing from the app


def plan_for(body: Any) -> Plan:
    """The OpenAI-shaped body -> what to run. Raises BrokerError(400) on a body it will not run."""
    if not isinstance(body, dict) or not isinstance(body.get("messages"), list) or not body["messages"]:
        raise BrokerError(400, "bad_request")
    model = model_alias(body.get("model"))
    system = "\n\n".join(text_of(m.get("content")) for m in body["messages"] if isinstance(m, dict) and m.get("role") == "system")
    rest = [m for m in body["messages"] if isinstance(m, dict) and m.get("role") != "system"]
    if not rest:
        raise BrokerError(400, "bad_request")
    tools = body.get("tools") if isinstance(body.get("tools"), list) else []
    use_tools = bool(tools) and body.get("tool_choice") != "none"
    rf = body.get("response_format") if isinstance(body.get("response_format"), dict) else {}
    schema, mode = None, "text"
    if use_tools:
        specs = [t.get("function") for t in tools if isinstance(t, dict) and isinstance(t.get("function"), dict)]
        specs = [{"name": f.get("name"), "description": f.get("description", ""), "parameters": f.get("parameters", {})} for f in specs]
        system += TOOL_RULES + json.dumps(specs, ensure_ascii=False)
        schema, mode = ENVELOPE, "tools"
    elif rf.get("type") == "json_schema" and isinstance((rf.get("json_schema") or {}).get("schema"), dict):
        schema, mode = rf["json_schema"]["schema"], "json"
    reasoning = body.get("reasoning") if isinstance(body.get("reasoning"), dict) else {}
    return Plan(model, system, render(rest), schema, mode, thinking_off=reasoning.get("enabled") is False)


def esc(text: str) -> str:
    """Inside the transcript nothing may open or close a tag: runner text and tool results are data (review P2-3)."""
    return (text or "").replace("<", "\u2039").replace(">", "\u203a")   # ‹ › like validator.defang; & is left alone


def render(messages: list[dict]) -> str:
    """The turns after the system prompt as one prompt. A single user turn goes as it is; a longer exchange (history, tool
    calls and results, a repair note) as a tagged transcript, every content escaped, ending with the request for the next
    assistant turn."""
    if len(messages) == 1 and messages[0].get("role") == "user":
        return text_of(messages[0].get("content"))
    out = ["<conversation>"]
    for m in messages:
        role = m.get("role")
        if role == "tool":
            out.append(f'<tool_result id="{esc(str(m.get("tool_call_id", "")))}">\n{esc(text_of(m.get("content")))}\n</tool_result>')
            continue
        text = esc(text_of(m.get("content")))
        if role == "assistant":
            if text:
                out.append(f"<assistant>\n{text}\n</assistant>")
            for k, call in enumerate(m.get("tool_calls") or []):
                fn = call.get("function") if isinstance(call, dict) and isinstance(call.get("function"), dict) else {}
                cid = str(call.get("id", f"call_{k}")) if isinstance(call, dict) else ""
                out.append(f'<tool_call id="{esc(cid)}" name="{esc(str(fn.get("name", "")))}">{esc(str(fn.get("arguments", "{}")))}</tool_call>')
        else:
            out.append(f"<user>\n{text}\n</user>")
    out.append("</conversation>\nWrite the assistant's next turn.")
    return "\n".join(out)


def argv_for(claude: str, plan: Plan, system_file: str) -> list[str]:
    argv = [claude, "-p", "--model", plan.model, "--effort", "low", "--no-session-persistence", "--tools", "",
            "--setting-sources", "", "--disable-slash-commands", "--strict-mcp-config", "--mcp-config", '{"mcpServers":{}}',
            "--system-prompt-file", system_file, "--output-format", "json",
            "--max-turns", "2" if plan.schema else "1"]   # structured output takes one extra internal turn
    if plan.schema is not None:
        argv += ["--json-schema", json.dumps(plan.schema)]
    return argv


def child_env(plan: Plan, base: dict[str, str] | None = None) -> dict[str, str]:
    """An allowlist, never a strip-list: no provider key can reach claude (paid-plan login only)."""
    src = os.environ if base is None else base
    env = {k: src[k] for k in ENV_KEEP if k in src}
    env["PATH"] = "/usr/local/bin:/usr/bin:/bin"
    env["DISABLE_AUTOUPDATER"] = "1"    # 22-Nov: a spawned claude self-updated and removed its own binary mid-run
    env["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
    # Prompts carry runner text. Without these an "@/path" in it attaches that file to the call, even with --tools "".
    env["CLAUDE_CODE_DISABLE_ATTACHMENTS"] = "1"
    env["CLAUDE_CODE_DISABLE_FILE_MENTIONS"] = "1"
    env["CLAUDE_CODE_DISABLE_ADVISOR_TOOL"] = "1"
    if plan.thinking_off:
        env["MAX_THINKING_TOKENS"] = "0"
    return env


# ------------------------------------------------------------------------------------------------ claude -> response
def classify_failure(text: str, api_status: Any = None) -> BrokerError:
    if QUOTA_RE.search(text or ""):
        return BrokerError(402, "quota")
    if AUTH_RE.search(text or "") or api_status in (401, 403):
        return BrokerError(401, "auth")
    if api_status == 429:
        return BrokerError(429, "rate_limited")
    return BrokerError(502, "claude_error")


def failure_detail(rc: int, text: str, api_status: Any, out_n: int, err_n: int) -> str:
    """One log-safe line: the exit code (negative = killed by that signal), the recognised error types, numbers."""
    api = api_status if isinstance(api_status, int) and not isinstance(api_status, bool) else None
    return f"exit={rc} types={error_types(text)} api_status={api} out_chars={out_n} err_bytes={err_n}"


def to_response(raw: str, plan: Plan, model_name: str) -> dict:
    """claude's --output-format json -> an OpenAI chat-completions dict. Raises BrokerError on anything unusable."""
    try:
        d = json.loads(raw)
    except ValueError:
        raise BrokerError(502, "bad_output") from None
    if not isinstance(d, dict):
        raise BrokerError(502, "bad_output")
    if d.get("is_error") or d.get("subtype") not in (None, "success"):
        if d.get("subtype") == "error_max_turns":
            raise BrokerError(502, "bad_output")
        e = classify_failure(str(d.get("result") or ""), d.get("api_error_status"))
        e.detail = failure_detail(0, str(d.get("result") or ""), d.get("api_error_status"), len(raw), 0)
        raise e
    message: dict[str, Any] = {"role": "assistant", "content": None}
    if plan.mode == "text":
        if not isinstance(d.get("result"), str):
            raise BrokerError(502, "bad_output")
        message["content"] = d["result"]
    else:
        so = d.get("structured_output")
        if so is None and isinstance(d.get("result"), str):
            try:
                so = json.loads(d["result"])
            except ValueError:
                so = None
        if not isinstance(so, dict):
            raise BrokerError(502, "bad_output")
        if plan.mode == "json":
            message["content"] = json.dumps(so, ensure_ascii=False)
        else:
            calls = so.get("tool_calls") if isinstance(so.get("tool_calls"), list) else []
            calls = [c for c in calls if isinstance(c, dict) and isinstance(c.get("name"), str)]
            reply = so.get("reply") if isinstance(so.get("reply"), str) else None
            if calls:
                message["tool_calls"] = [{"id": f"call_{uuid.uuid4().hex[:12]}", "type": "function",
                                          "function": {"name": c["name"], "arguments": json.dumps(
                                              c.get("arguments") if isinstance(c.get("arguments"), dict) else {})}} for c in calls]
                message["content"] = reply
            elif reply is None:
                raise BrokerError(502, "bad_output")
            else:
                message["content"] = reply
    u = d.get("usage") if isinstance(d.get("usage"), dict) else {}

    def n(k: str) -> int:
        v = u.get(k)
        return int(v) if isinstance(v, (int, float)) and not isinstance(v, bool) else 0
    cached, write = n("cache_read_input_tokens"), n("cache_creation_input_tokens")
    usage = {"prompt_tokens": n("input_tokens") + cached + write, "completion_tokens": n("output_tokens"),
             "total_tokens": n("input_tokens") + cached + write + n("output_tokens"),
             "prompt_tokens_details": {"cached_tokens": cached, "cache_write_tokens": write},
             # Max subscription: nothing is billed per call. Explicit, so no caller estimates a cost from the tokens.
             "cost": 0.0,
             "api_equivalent_usd": d.get("total_cost_usd") if isinstance(d.get("total_cost_usd"), (int, float)) else None}
    return {"id": f"cli-{d.get('session_id', uuid.uuid4().hex)}", "object": "chat.completion", "model": model_name,
            "provider": "claude-max",
            "choices": [{"index": 0, "finish_reason": "tool_calls" if message.get("tool_calls") else "stop", "message": message}],
            "usage": usage}


# ------------------------------------------------------------------------------------------------ the runner
def mem_available_mb() -> int:
    try:
        with open("/proc/meminfo") as f:
            for line in f:
                if line.startswith("MemAvailable:"):
                    return int(line.split()[1]) // 1024
    except OSError:
        pass
    return 1 << 20


@dataclass
class Broker:
    claude: str
    workdir: str = WORKDIR
    scope: bool = True                # systemd-run --user --scope per call; off only in tests (CI has no user bus)
    max_parallel: int = MAX_PARALLEL
    min_free_mb: int = MIN_FREE_MB
    mem: Any = mem_available_mb
    restart_file: str | None = None   # where restart times are kept; None = never ask for a restart (tests, one-offs)
    stats: dict = field(default_factory=lambda: {"calls_ok": 0, "calls_failed": 0, "consecutive_failures": 0, "last_error": None,
                                                  "last_ok_at": None, "last_error_at": None})

    def __post_init__(self):
        self.sem = threading.BoundedSemaphore(self.max_parallel)
        self.inflight = 0
        self._streak = 0              # failures in a row that a restart might cure
        self._lock = threading.Lock()
        os.makedirs(self.workdir, mode=0o700, exist_ok=True)
        os.chmod(self.workdir, 0o700)

    def health(self) -> dict:
        with self._lock:
            st = dict(self.stats)
            st["inflight"] = self.inflight
        st["restarts_24h"] = len(self._restarts(time.time()) or [])
        st["claude_found"] = os.access(self.claude, os.X_OK)
        st["ok_state"] = st["claude_found"] and st["consecutive_failures"] < 3
        return st

    def _note(self, err: str | None) -> None:
        with self._lock:
            now = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
            if err is None:
                self._streak = 0
                self.stats.update(calls_ok=self.stats["calls_ok"] + 1, consecutive_failures=0, last_ok_at=now)
            else:
                self._streak = 0 if err in LIMIT_CODES else self._streak + 1
                self.stats.update(calls_failed=self.stats["calls_failed"] + 1, consecutive_failures=self.stats["consecutive_failures"] + 1,
                                  last_error=err, last_error_at=now)

    def _restarts(self, now: float) -> list[float] | None:
        """Restart times in the last day, oldest first; None when the file cannot be read for sure (then: no restart)."""
        if self.restart_file is None:
            return None
        try:
            with open(self.restart_file, encoding="utf-8") as f:
                ts = json.load(f)
        except FileNotFoundError:
            return []
        except (OSError, ValueError):
            return None
        if not isinstance(ts, list) or not all(type(t) is int or type(t) is float and math.isfinite(t) for t in ts):
            return None
        # A time ahead of the clock (it was set back) counts as now: that holds a restart, never allows one early.
        return sorted(min(t, now) for t in ts if t > now - RESTART_WINDOW_S)

    def restart_due(self, now: float) -> list[float] | None:
        """The restarts of the last day when another one is due and allowed now, else None."""
        with self._lock:
            streak = self._streak
        if streak < RESTART_AFTER or self.restart_file is None:
            return None
        past = self._restarts(now)
        if past is None:
            log.error("restart skipped: restart file unreadable")
            return None
        gap = RESTART_GAPS_S[min(len(past), len(RESTART_GAPS_S) - 1)]
        if past and now - past[-1] < gap:
            log.warning("restart held: %d failures in a row, %d restarts in 24h, next allowed in %ds",
                        streak, len(past), gap - (now - past[-1]))
            return None
        return past

    def claim_restart(self, now: float | None = None) -> bool:
        """True when a restart is due and allowed, and only once its time is on disk: a restart that cannot be recorded
        could loop, so it does not happen."""
        now = time.time() if now is None else now
        past = self.restart_due(now)
        if past is None:
            return False
        tmp = f"{self.restart_file}.tmp"
        try:
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(past + [now], f)
            os.replace(tmp, self.restart_file)
        except OSError as e:
            log.error("restart skipped: cannot record it (%s)", crash_type(e))
            return False
        log.error("restarting after %d or more failures in a row, restart %d in 24h", RESTART_AFTER, len(past) + 1)
        return True

    def complete(self, body: Any, deadline_s: float, count: bool = True) -> dict:
        """count=False (the Gym sentence box): the call never touches the health counters, so a slow or failing optional
        feature cannot flip /healthz or the coach alert."""
        t0 = time.monotonic()
        deadline_s = max(1.0, min(deadline_s, MAX_DEADLINE_S))
        plan = plan_for(body)   # 400s are the caller's fault: not counted against the backend
        try:
            out = self._complete(plan, str(body.get("model")), t0, deadline_s)
        except BrokerError as e:
            if e.status != 503 and count:   # busy / low memory is load, not a broken backend
                self._note(e.code)
            raise
        except Exception:   # e.g. the work folder is gone: as broken as a failed claude; the handler logs its type
            if count:
                self._note("broker_error")
            raise
        if count:
            self._note(None)
        return out

    def _complete(self, plan: Plan, model_name: str, t0: float, deadline_s: float) -> dict:
        if self.mem() < self.min_free_mb:
            raise BrokerError(503, "low_memory")
        if not self.sem.acquire(timeout=max(0.0, deadline_s - 1.0)):
            raise BrokerError(503, "busy")
        try:
            with self._lock:
                self.inflight += 1
            left = deadline_s - (time.monotonic() - t0)
            if left < 1.0:
                raise BrokerError(504, "timeout")
            return self._run(plan, model_name, left)
        finally:
            with self._lock:
                self.inflight -= 1
            self.sem.release()

    def _run(self, plan: Plan, model_name: str, left: float) -> dict:
        if not os.access(self.claude, os.X_OK):
            raise BrokerError(502, "claude_missing")
        tmp = tempfile.mkdtemp(prefix="call-", dir=self.workdir)
        unit = f"companion-llm-{uuid.uuid4().hex[:12]}"
        try:
            sysfile = os.path.join(tmp, "system.txt")
            with open(sysfile, "w", encoding="utf-8") as f:
                f.write(plan.system)
            argv = argv_for(self.claude, plan, sysfile)
            if self.scope:
                argv = ["systemd-run", "--user", "--scope", "--quiet", "--collect", "-p", f"MemoryMax={SCOPE_MEMORY_MAX}",
                        "-p", "MemorySwapMax=0", "--unit", unit, "--"] + argv
            proc = subprocess.Popen(argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                    cwd=tmp, env=child_env(plan), start_new_session=True)
            try:
                out, err = proc.communicate(plan.prompt.encode("utf-8"), timeout=left)
            except subprocess.TimeoutExpired:
                self._kill(proc, unit)
                raise BrokerError(504, "timeout") from None
            text = out.decode("utf-8", "replace")
            if proc.returncode != 0:
                # claude prints its JSON result even on most failures; classify from it, else from stderr
                errtext = err.decode("utf-8", "replace")
                try:
                    d = json.loads(text)
                    said, api = str(d.get("result") or ""), d.get("api_error_status")
                    e = classify_failure(said, api)
                except (ValueError, AttributeError):
                    said, api = text[-2000:], None
                    e = classify_failure(errtext[-2000:] + said)
                e.detail = failure_detail(proc.returncode, errtext[-4000:] + "\n" + said, api, len(text), len(err))
                raise e
            return to_response(text, plan, model_name)
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    def _kill(self, proc: subprocess.Popen, unit: str) -> None:
        if self.scope:
            try:
                subprocess.run(["systemctl", "--user", "kill", "--signal=KILL", f"{unit}.scope"], timeout=5, capture_output=True)
            except (OSError, subprocess.SubprocessError):
                pass
        try:
            os.killpg(proc.pid, 9)
        except OSError:
            pass
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            pass


# ------------------------------------------------------------------------------------------------ HTTP over a unix socket
class Handler(http.server.BaseHTTPRequestHandler):
    server_version = "companion-llm"
    protocol_version = "HTTP/1.1"
    timeout = 30   # seconds a read or write may stall: a half-sent body must not hold a restart up for ever

    def address_string(self) -> str:   # unix socket: no client address
        return "unix"

    def log_message(self, fmt: str, *args) -> None:   # never log paths with content; one line per call is enough
        pass

    def _send(self, status: int, obj: dict) -> None:
        data = json.dumps(obj).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self) -> None:
        if self.path == "/healthz":
            h = self.server.broker.health()
            self._send(200, {"ok": h["ok_state"], **{k: v for k, v in h.items() if k != "ok_state"}})
        else:
            self._send(404, {"error": {"message": "not_found"}})

    def do_POST(self) -> None:
        with self.server.call() as open_:
            if open_:
                self._post()
            else:   # on its way out: 503 is "busy" to the client, and no claude is started only to be orphaned
                self.close_connection = True
                self._send(503, {"error": {"message": "restarting", "code": 503}})

    def _post(self) -> None:
        if self.path != "/v1/chat/completions":
            self._send(404, {"error": {"message": "not_found"}})
            return
        t0 = time.monotonic()
        try:
            n = int(self.headers.get("Content-Length") or 0)
            if n <= 0 or n > MAX_BODY:
                raise BrokerError(400, "bad_request")
            try:
                body = json.loads(self.rfile.read(n))
            except ValueError:
                raise BrokerError(400, "bad_request") from None
            try:
                deadline = float(self.headers.get("X-Deadline-S") or DEFAULT_DEADLINE_S)
            except ValueError:
                deadline = DEFAULT_DEADLINE_S
            out = self.server.broker.complete(body, deadline, count=self.headers.get("X-Title") != UNCOUNTED_TITLE)
            log.info("llm call model=%s ok %.1fs tokens_in=%s out=%s", out["model"], time.monotonic() - t0,
                     out["usage"]["prompt_tokens"], out["usage"]["completion_tokens"])
            self._send(200, out)
        except BrokerError as e:
            self.close_connection = True   # the body may be unread (early 400): never reuse this connection
            log.warning("llm call failed status=%d code=%s %.1fs%s", e.status, e.code, time.monotonic() - t0,
                        f" {e.detail}" if e.detail else "")
            self._send(e.status, {"error": {"message": e.code, "code": e.status}})
        except Exception as e:   # never take the server down
            self.close_connection = True
            log.error("llm call crashed: %s", crash_type(e))
            self._send(502, {"error": {"message": "broker_error", "code": 502}})


class Server(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
    daemon_threads = True

    def __init__(self, path: str, broker: Broker, uid: int | None = None):
        self.broker = broker
        self.uid = os.getuid() if uid is None else uid
        self.draining = False     # a restart is due: no new calls, the open ones are still answered
        self.restarting = False
        self._open = 0
        self._open_lock = threading.Lock()
        d = os.path.dirname(path)
        os.makedirs(d, mode=0o700, exist_ok=True)
        os.chmod(d, 0o700)
        if os.path.exists(path):
            os.unlink(path)
        old = os.umask(0o177)
        try:
            super().__init__(path, Handler)
        finally:
            os.umask(old)
        os.chmod(path, 0o600)

    @contextmanager
    def call(self):
        """Around one POST. Once a restart is due, new calls are refused (steady traffic must not put it off) and the open
        ones finish. After the last one: still due -> stop serving, and main() exits; an answer came after all -> carry on."""
        with self._open_lock:
            ok = not self.draining
            self._open += ok
        try:
            yield ok
        finally:
            if ok:
                with self._open_lock:
                    self._open -= 1
                    self.draining = self.draining or self.broker.restart_due(time.time()) is not None
                    if self.draining and self._open == 0:
                        self.restarting = self.draining = self.broker.claim_restart()
                    stop = self.restarting
                if stop:
                    self.shutdown()   # this is a handler thread, so serve_forever can finish its loop

    def verify_request(self, request, client_address) -> bool:
        try:
            _pid, uid, _gid = struct.unpack("3i", request.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, struct.calcsize("3i")))
        except OSError:
            return False
        if uid != self.uid:
            log.warning("llm peer refused uid=%d", uid)
            return False
        return True


def main(argv: list[str] | None = None) -> None:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--socket", default=os.path.expanduser("~/companion-data/llm/llm.sock"))
    ap.add_argument("--claude", default=os.environ.get("COMPANION_LLM_CLAUDE") or os.path.expanduser("~/.npm-global/bin/claude"))
    ap.add_argument("--workdir", default=os.environ.get("COMPANION_LLM_WORKDIR") or WORKDIR)
    ap.add_argument("--no-scope", action="store_true", help="run claude without its own systemd scope (tests only)")
    a = ap.parse_args(argv)
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    if os.path.realpath(a.workdir).startswith(os.path.realpath(os.path.expanduser("~")) + os.sep):
        raise SystemExit("workdir must be outside $HOME (claude -p would load ~/CLAUDE.md on every call)")
    srv = Server(a.socket, Broker(a.claude, a.workdir, scope=not a.no_scope,
                                  restart_file=os.path.join(os.path.dirname(os.path.abspath(a.socket)), "restarts.json")))
    log.info("companion-llm listening on %s (claude=%s, parallel=%d)", a.socket, a.claude, MAX_PARALLEL)
    srv.serve_forever()
    srv.server_close()
    if srv.restarting:
        raise SystemExit(RESTART_EXIT)


if __name__ == "__main__":
    main()
