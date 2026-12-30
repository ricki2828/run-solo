"""FastAPI surface: /v1 (device token), /hooks (signed/secret-checked), /healthz."""
from __future__ import annotations

import hmac
import logging
import re
import threading
import time
from contextlib import asynccontextmanager
from collections import defaultdict, deque
from datetime import date, timedelta
from typing import Literal

import httpx
from fastapi import Depends, FastAPI, Header, HTTPException, Path, Query, Request, Response
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field, StrictBool, StrictFloat, StrictInt, field_validator

from . import db, deck_fitness, deck_tiles, gym_edit, logs
from .channels import Inbound, TelegramChannel, WhatsAppChannel, verify_wa_signature
from .coach import llmhealth
from .config import Settings
from .notes import clean as clean_note
from .overlay import (ActivityIn, CoachWeekUndoIn, FixedSlotsIn, GymBestsIn, GymSessionIn, HabitLogIn, HabitsIn,
                      HabitsV2In, HealthVitalsIn, MeasuredIn, OverlayOnIn, ProfileIn, ProgressIn, SlotMissedIn,
                      UserLimiter, WeekPlanIn)
from .service import NotFound, RateLimited, RunIn, Service
from .timeutil import now_utc, valid_zone

log = logging.getLogger("companion")

V1_LIMIT = 8 * 1024
VITALS_LIMIT = 64 * 1024   # POST /v1/overlay/vitals and /v1/gym/bests take up to 200 items
HOOK_LIMIT = 256 * 1024
ENROLS_PER_HOUR = 5
STATUS_PER_MIN = 60
CONFIRMS_PER_HOUR = 20


def safe_eq(a: str, b: str) -> bool:
    """Constant-time compare that never raises on non-ASCII input."""
    return hmac.compare_digest(a.encode(), b.encode())


class BodyLimit:
    """ASGI middleware: 8 KB on /v1, 256 KB on webhooks. Counts streamed bytes too."""

    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            return await self.app(scope, receive, send)
        path = scope["path"]
        limit = (HOOK_LIMIT if path.startswith("/hooks")
                 else VITALS_LIMIT if path in ("/v1/overlay/vitals", "/v1/gym/bests")
                 else V1_LIMIT)
        for k, v in scope["headers"]:
            if k == b"content-length" and v.isdigit() and int(v) > limit:
                return await self._reject(send)
        seen = 0

        async def guarded():
            nonlocal seen
            msg = await receive()
            if msg["type"] == "http.request":
                seen += len(msg.get("body", b""))
                if seen > limit:
                    raise _TooLarge()
            return msg

        try:
            await self.app(scope, guarded, send)
        except _TooLarge:
            await self._reject(send)

    @staticmethod
    async def _reject(send):
        await send({"type": "http.response.start", "status": 413, "headers": [(b"content-type", b"application/json")]})
        await send({"type": "http.response.body", "body": b'{"detail":"too large"}'})


class _TooLarge(Exception):
    pass


class EnrolStartIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    app: Literal["run", "gym", "health"] = "run"   # B1: which app's token the confirm rotates


class FeelIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    feel: Literal["easy", "right", "hard"]


class WorkPaceIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    work_pace_actual_s_per_km: StrictFloat | StrictInt = Field(gt=0, lt=3600)


class EnrolStatusIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    nonce: str = Field(min_length=8, max_length=64)
    poll_secret: str = Field(min_length=8, max_length=64)


class EnrolConfirmIn(EnrolStatusIn):
    code: str = Field(pattern=r"^\d{6}$")


ZONE_RE = r"^[A-Za-z][A-Za-z0-9_+\-]*(/[A-Za-z0-9_+\-]+){0,2}$"


def _check_zone(v: str | None) -> str | None:
    if v is not None and not valid_zone(v):
        raise ValueError("unknown time zone")
    return v


class TimezoneIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    zone_id: str = Field(max_length=64, pattern=ZONE_RE)  # IANA name, e.g. Europe/Athens

    _zone = field_validator("zone_id")(_check_zone)


_DECK_MSG_ID_RE = re.compile(r"^[A-Za-z0-9:_-]{8,80}$")
_FORWARDED_HEADERS = ("cf-connecting-ip", "x-forwarded-for", "forwarded", "x-real-ip")


class DeckCoachMessageIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    msg_id: str = Field(min_length=8, max_length=80, pattern=r"^[A-Za-z0-9:_-]+$")
    text: str = Field(min_length=1, max_length=2000)

    @field_validator("text")
    @classmethod
    def _nonempty(cls, v: str) -> str:
        if not clean_note(v):
            raise ValueError("text must not be empty")
        return v


class ConsentIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    consent_version: StrictInt = Field(ge=0, le=1000)  # kCompanionConsentVersion the runner agreed to in the app
    # Consent v4 sub-choices; omitted = leave as stored. Only kept while consent is at or above the memory version.
    health_notes: StrictBool | None = None   # "Keep health notes too" (default off)
    training_sync: StrictBool | None = None  # training-numbers sync (default on)
    coach_chat: StrictBool | None = None     # False = turn the coach chat off: delete chats and memory, drop to check-ins only
    coach_memory: StrictBool | None = None   # False = turn coach memory off: delete it, drop to v3, keep check-ins and the coach


class SettingsIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    quiet_start_min: int | None = Field(default=None, ge=0, lt=1440)
    quiet_end_min: int | None = Field(default=None, ge=0, lt=1440)
    zone_id: str | None = Field(default=None, max_length=64, pattern=ZONE_RE)
    weather: StrictBool | None = None  # "Weather in suggestions" switch; false also deletes the stored area
    route_shape: StrictBool | None = None  # "Show route shape on cards" switch; false also deletes every stored shape
    heart_rate: StrictBool | None = None   # "Heart rate on cards": a trail block's hr series is stored and drawn only while true; false drops stored series
    place_names: StrictBool | None = None  # the place opt-in: a trail name is stored and drawn only while true; false drops stored names

    other_sports: StrictBool | None = None  # "The coach may see my other sports" (off by default); true counts only while the coach plans around them

    _zone = field_validator("zone_id")(_check_zone)


# Token scope (fitness-score-link plan, phase 1): which app's device token may call which group of routes. A token of another
# app gets 404, never 401/403 (B6: the apps wipe their token on those). Unscoped on purpose: enrolment (no token yet),
# DELETE /v1/overlay/app and POST /v1/devices/self/revoke (every app must be able to switch itself off and unlink).
SCOPE: dict[str, frozenset[str]] = {
    "account": frozenset({"run"}),                    # /v1/runs*, /v1/me*, DELETE /v1/overlay, POST /v1/overlay/off, DELETE /v1/overlay/data (wipes every app's rows)
    "overlay_read": frozenset({"run", "health"}),     # GET /v1/overlay (gym removed: its token reaches only /v1/gym/edit plus the unscoped self-service routes)
    "overlay_write": frozenset({"run", "health"}),    # PUT /v1/overlay, POST /v1/overlay/habits, PUT /v1/overlay/profile
    "week_plan": frozenset({"run"}),                  # PUT /v1/overlay/week-plan
    "gym_edit": frozenset({"gym"}),                   # POST /v1/gym/edit (the sentence box)
    "gym_session": frozenset({"gym"}),                # PUT, DELETE /v1/gym/session/{op_id} (its own finished sessions)
    "gym_bests": frozenset({"gym"}),                  # POST, DELETE /v1/gym/bests (daily bench 1RM and chin-ups)
    "hub": frozenset({"health"}),                     # measured, activities (all three), fixed-slots, progress, vitals
}


class IpLimiter:
    def __init__(self, n: int, window_s: int):
        self.n, self.w, self.hits = n, window_s, defaultdict(deque)
        self.lock = threading.Lock()

    def allow(self, key: str) -> bool:
        now = time.monotonic()
        with self.lock:
            q = self.hits[key]
            while q and q[0] < now - self.w:
                q.popleft()
            if len(q) >= self.n:
                return False
            q.append(now)
            return True


def create_app(settings: Settings, http: httpx.Client | None = None, *, run_worker: bool = True) -> FastAPI:
    logs.setup()
    http = http or httpx.Client(timeout=10)
    svc = Service(settings, http)
    limiter = IpLimiter(ENROLS_PER_HOUR, 3600)
    status_limiter = IpLimiter(STATUS_PER_MIN, 60)
    confirm_limiter = IpLimiter(CONFIRMS_PER_HOUR, 3600)
    revoke_limiter = IpLimiter(STATUS_PER_MIN, 60)
    stop = threading.Event()

    def loop() -> None:
        while not stop.wait(30):
            try:
                svc.tick()
            except Exception as e:  # keep the loop alive
                log.error("tick failed: %s", type(e).__name__)

    @asynccontextmanager
    async def lifespan(_app):
        t = threading.Thread(target=loop, name="outbox", daemon=True) if run_worker else None
        if t:
            svc.mark_replay_aware()
            t.start()
        if run_worker and svc.coach.enabled:   # one coach thread; jobs live in SQLite, so a restart picks them up
            threading.Thread(target=svc.coach.run_forever, args=(stop,), name="coach", daemon=True).start()
        if run_worker:
            svc.coach.proactive.cancel_stranded()   # a proactive job left running by a restart, or with the flag now off, is never resumed
        if run_worker and svc.coach.enabled and settings.coach_proactive:   # its own timer; off unless COMPANION_COACH_PROACTIVE
            threading.Thread(target=svc.coach.proactive.run_forever, args=(stop,), name="coach-proactive", daemon=True).start()
        yield
        stop.set()
        svc.coach.wake.set()

    app = FastAPI(title="Run Supreme companion", lifespan=lifespan, docs_url=None, redoc_url=None, openapi_url=None)
    app.add_middleware(BodyLimit)
    app.state.svc = svc

    def client_ip(request: Request) -> str:
        return request.headers.get("cf-connecting-ip") or (request.client.host if request.client else "?")

    NO_STORE = {"Cache-Control": "no-store"}

    def device(authorization: str | None) -> tuple[str, str]:
        """(user id, app) for a bearer token; 401 when there is none or it is unknown or revoked."""
        if not authorization or not authorization.lower().startswith("bearer "):
            raise HTTPException(401, "unauthorised")
        found = svc.authenticate_device(authorization[7:].strip())
        if not found:
            raise HTTPException(401, "unauthorised")
        return found

    def in_scope(found: tuple[str, str], group: str) -> tuple[str, str]:
        if found[1] not in SCOPE[group]:   # a known token of another app: 404, so the app keeps its token (B6)
            raise HTTPException(404, "not found", headers=NO_STORE)
        return found

    def current_user(authorization: str | None = Header(default=None)) -> str:
        """The account routes: Run's token only (SCOPE["account"])."""
        return in_scope(device(authorization), "account")[0]

    @app.get("/healthz")
    def healthz():
        return {"ok": True, "overdue_outbox": svc.overdue_count(), "replay_held": svc.replay_held(),
                # coach jobs in a row with no model answer (llmhealth); health-watch alerts at 3+
                "coach_llm_failing": llmhealth.failing(svc.s.db_path), "llm_backend": svc.s.llm_backend}

    # --- enrolment (no token yet) ---
    @app.post("/v1/enrol/start")
    def enrol_start(request: Request, body: EnrolStartIn | None = None):
        if not limiter.allow(client_ip(request)):
            raise HTTPException(429, "slow down")
        return svc.enrol_start(app=body.app if body else "run")

    @app.post("/v1/enrol/status")
    def enrol_status(body: EnrolStatusIn, request: Request):
        if not status_limiter.allow(client_ip(request)):
            raise HTTPException(429, "slow down")
        return svc.enrol_status(body.nonce, body.poll_secret)

    @app.post("/v1/enrol/confirm")
    def enrol_confirm(body: EnrolConfirmIn, request: Request):
        if not confirm_limiter.allow(client_ip(request)):
            raise HTTPException(429, "slow down")
        result, token, chat_name = svc.enrol_confirm(body.nonce, body.poll_secret, body.code)
        if result == "ok":
            return {"state": "claimed", "token": token, "chat_name": chat_name}
        if result == "wrong":
            raise HTTPException(403, "wrong code")
        raise HTTPException(410, "enrolment expired")

    # --- authenticated ---
    @app.post("/v1/runs")
    def post_run(run: RunIn, response: Response, uid: str = Depends(current_user)):
        try:
            out = svc.ingest_run(uid, run)
        except RateLimited:
            raise HTTPException(429, "daily limit")
        except ValueError:
            raise HTTPException(422, "start_utc is in the future")
        response.status_code = 200 if out["status"] in ("duplicate", "updated") else 202
        return out

    @app.patch("/v1/runs/{run_id}/feel")
    def patch_feel(run_id: str, body: FeelIn, uid: str = Depends(current_user)):
        try:
            svc.set_feel(uid, run_id, body.feel)
        except NotFound:
            raise HTTPException(404, "unknown run")
        return {"status": "ok"}

    @app.patch("/v1/runs/{run_id}/work-pace")
    def patch_work_pace(run_id: str, body: WorkPaceIn, uid: str = Depends(current_user)):
        try:
            svc.set_work_pace_actual(uid, run_id, body.work_pace_actual_s_per_km)
        except NotFound:
            raise HTTPException(404, "unknown run")
        return {"status": "ok"}

    @app.get("/v1/me")
    def get_me(uid: str = Depends(current_user)):
        try:
            return svc.get_me(uid)
        except NotFound:
            raise HTTPException(404, "gone")

    @app.get("/v1/me/next-session")
    def get_next_session(response: Response, uid: str = Depends(current_user)):
        """Read-only, for the app's Home: the coach's next session and the latest coach line. Same device token as the
        run upload. Shape v1 is in README.md; it holds no check-in answer, only whether the session was moved."""
        try:
            out = svc.next_session(uid)
        except NotFound:
            raise HTTPException(404, "gone")
        response.headers["Cache-Control"] = "no-store"
        return out

    @app.get("/v1/me/briefing")
    def get_briefing(uid: str = Depends(current_user)):
        """C2b: the coach's spoken briefing TEMPLATE for the runner's next session (slots, no numbers; the app renders them).
        Every gate is re-checked on every call. 200 {session_ref, fingerprint, template, generated_at, prompt_hash};
        200 {"status": "suppress"} when the gates pass but a safety block is on (the app speaks no briefing at all);
        202 {"status": "pending"} while a job is queued or running (the app keeps its cache); 204 otherwise (the app clears
        its cache and uses its own start line). Never calls a model."""
        status, body = svc.coach.briefing.serve(uid)
        headers = {"Cache-Control": "no-store"}
        if body is None:
            return Response(status_code=status, headers=headers)
        return JSONResponse(body, status_code=status, headers=headers)

    @app.delete("/v1/me")
    def delete_me(uid: str = Depends(current_user)):
        svc.delete_me(uid)
        return {"status": "deleted"}

    @app.put("/v1/me/settings")
    def put_settings(body: SettingsIn, uid: str = Depends(current_user)):
        svc.set_settings(uid, body.quiet_start_min, body.quiet_end_min, body.zone_id, body.weather, body.route_shape, body.place_names, body.heart_rate,
                         other_sports=body.other_sports)
        return {"status": "ok"}

    @app.put("/v1/me/consent")
    def put_consent(body: ConsentIn, uid: str = Depends(current_user)):
        """The app calls this when the runner taps Agree on the companion consent card (and may repeat it). The latest
        value wins, so a lower one withdraws check-ins. Check-ins need a value at or above the server's requirement."""
        try:
            ok = svc.set_checkin_consent(uid, body.consent_version, health_notes=body.health_notes, training_sync=body.training_sync, coach_memory=body.coach_memory, coach_chat=body.coach_chat)
        except NotFound:
            raise HTTPException(404, "gone")
        return {"status": "ok" if ok else "ignored"}   # ignored: a lower report, or a v4 grant from a runner below the coach version

    @app.put("/v1/me/timezone")
    def put_timezone(body: TimezoneIn, uid: str = Depends(current_user)):
        """The app calls this when the phone's zone changes (travel). The 8 pm suggestion and the 7 pm Sunday
        recap follow the new zone from the next planning tick."""
        try:
            return svc.set_timezone(uid, body.zone_id)
        except NotFound:
            raise HTTPException(404, "gone")

    # --- fitness overlay (OVERLAY_API.md). Every gate miss is a 404, never 403 (B6: the app wipes its token on 401/403). ---
    overlay_limiter = UserLimiter()

    def overlay_scope(group: str, limiter: UserLimiter = overlay_limiter):
        """Dependency: (user id, app) for an overlay call whose token's app is in SCOPE[group]; the app also decides a habit
        row's source. The scope is checked before the rate limit, so a refused app never spends the runner's calls."""
        def dep(authorization: str | None = Header(default=None)) -> tuple[str, str]:
            found = in_scope(device(authorization), group)
            if not limiter.allow(found[0]):
                raise HTTPException(429, "slow down", headers=NO_STORE)
            return found
        return dep

    overlay_read = overlay_scope("overlay_read")
    overlay_write = overlay_scope("overlay_write")
    overlay_week_plan_dev = overlay_scope("week_plan")
    overlay_hub = overlay_scope("hub")
    overlay_gym = overlay_scope("gym_session", UserLimiter())   # its own: Gym never spends the hub's calls
    vitals_limiter = UserLimiter()
    gym_bests_limiter = UserLimiter()

    def _404():
        return HTTPException(404, "not found", headers=NO_STORE)

    def vitals_write_dep(group: str, limiter: UserLimiter):
        def dep(authorization: str | None = Header(default=None)) -> tuple[str, str]:
            found = in_scope(device(authorization), group)
            if not svc.s.deck_fitness:
                raise _404()
            if not limiter.allow(found[0]):
                raise HTTPException(429, "slow down", headers=NO_STORE)
            return found
        return dep

    def vitals_delete_dep(group: str):
        def dep(authorization: str | None = Header(default=None)) -> tuple[str, str]:
            return in_scope(device(authorization), group)
        return dep

    overlay_vitals_write = vitals_write_dep("hub", vitals_limiter)
    overlay_vitals_delete = vitals_delete_dep("hub")
    tiles_read = vitals_write_dep("hub", UserLimiter())   # its own limiter: the widget never spends the hub's calls
    gym_bests_write = vitals_write_dep("gym_bests", gym_bests_limiter)
    gym_bests_delete = vitals_delete_dep("gym_bests")

    def deck_internal(request: Request, authorization: str | None = Header(default=None)) -> str:
        """Server-to-server gate for /internal/deck/* and /internal/coach/*. Every refusal is 404, never 401."""
        s = svc.s
        tok = (s.deck_token or "").strip()
        uid = (s.deck_user or "").strip()
        if not s.deck_fitness or not tok or not uid:
            raise _404()
        if any(h in request.headers for h in _FORWARDED_HEADERS):
            raise _404()
        if not authorization or not authorization.lower().startswith("bearer "):
            raise _404()
        if not safe_eq(tok, authorization[7:].strip()):
            raise _404()
        with db.ro(s.db_path) as c:
            if c.execute("SELECT 1 FROM users WHERE id=?", (uid,)).fetchone() is None:
                raise _404()
        return uid

    gym_edit_limiter = UserLimiter(gym_edit.CALLS_PER_HOUR, 3600)

    def gym_edit_gate(authorization: str | None = Header(default=None)) -> str:
        """A dependency, so a missing token is 401 before the body is validated. Order: token scope (gym only), kill switch,
        allowlist (all 404, so the app keeps its token), then the per-runner limit (a refused body still spends a call)."""
        uid = in_scope(device(authorization), "gym_edit")[0]
        if not settings.gym_edit:
            raise _404()
        with db.ro(settings.db_path) as c:
            u = c.execute("SELECT id, tester_no, channel, chat_ref FROM users WHERE id=?", (uid,)).fetchone()
        a = settings.gym_edit_allowlist
        if not u or not (u["id"] in a or (bool(u["tester_no"]) and f"T{u['tester_no']}" in a)
                         or f"{u['channel']}:{u['chat_ref']}" in a):
            raise _404()
        route = settings.gym_edit_route   # None (bad value, or openrouter without a usable key) = route off
        if route is None:
            raise _404()
        if route == "claude-cli":   # Ricki's Max plan, not ZDR: same scope as writer._cli_scope (operators + coach allowlist)
            if not settings.cli_scope_ok(uid, u):
                raise _404()
        if not gym_edit_limiter.allow(uid):
            raise HTTPException(429, "slow down", headers=NO_STORE)
        return uid

    @app.post("/v1/gym/edit")
    def gym_edit_route(body: gym_edit.GymEditIn, uid: str = Depends(gym_edit_gate)):
        return JSONResponse(gym_edit.run(settings, http, body), headers=NO_STORE)

    @app.put("/v1/overlay")
    def overlay_on(body: OverlayOnIn | None = None, dev: tuple[str, str] = Depends(overlay_write)):
        uid = dev[0]
        if not svc.overlay.turn_on(uid):
            raise _404()
        out = svc.overlay.get(uid, app=dev[1])
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.delete("/v1/overlay")
    @app.post("/v1/overlay/off")
    def overlay_off(uid: str = Depends(current_user)):   # not rate limited: switching off must never be refused
        """Off, and every row is kept. Installed Run apps still send DELETE /v1/overlay for this; it deletes nothing any more.
        New ones use POST .../off, which a server from before 30-Dec-2026 answers with 404 instead of wiping."""
        svc.overlay.turn_off(uid)   # always works, even with the flag off: switching off must never fail
        return JSONResponse({"status": "off", "data": "kept"}, headers=NO_STORE)

    @app.delete("/v1/overlay/data")
    def overlay_data_delete(uid: str = Depends(current_user)):   # not rate limited and not gated, like switching off
        svc.overlay.delete_data(uid)
        return JSONResponse({"status": "deleted"}, headers=NO_STORE)

    @app.delete("/v1/overlay/app")
    def overlay_app_off(authorization: str | None = Header(default=None)):
        """S5: delete only the calling token's app's overlay rows (never rate limited, like DELETE /v1/overlay)."""
        if not authorization or not authorization.lower().startswith("bearer "):
            raise HTTPException(401, "unauthorised")
        token = authorization[7:].strip()
        found = svc.authenticate_device(token)
        if found:
            return JSONResponse(svc.overlay.delete_app_rows(found[0], found[1], svc.token_hash(token)), headers=NO_STORE)
        app_off = svc.switched_off_app(token)
        if not app_off:
            raise HTTPException(401, "unauthorised")
        return JSONResponse({"status": "ok", "app": app_off, "slots": 0, "workout_summaries": 0}, headers=NO_STORE)

    @app.post("/v1/devices/self/revoke")
    def revoke_self(request: Request, authorization: str | None = Header(default=None)):
        """Unlink: the calling token stops working; no data is touched. Not gated; limited per IP."""
        if not revoke_limiter.allow(client_ip(request)):
            raise HTTPException(429, "slow down")
        if not authorization or not authorization.lower().startswith("bearer "):
            raise HTTPException(401, "unauthorised")
        found = svc.revoke_device(authorization[7:].strip())
        if not found:
            raise HTTPException(401, "unauthorised")
        return JSONResponse({"status": "ok", "app": found[1]}, headers=NO_STORE)

    @app.get("/v1/overlay")
    def overlay_get(with_: Literal["others"] | None = Query(default=None, alias="with"),
                    dev: tuple[str, str] = Depends(overlay_read)):
        out = svc.overlay.get(dev[0], app=dev[1], others=with_ == "others")
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.post("/v1/overlay/habits")
    def overlay_habits(body: HabitsIn, dev: tuple[str, str] = Depends(overlay_write)):
        out = svc.overlay.apply_edits(dev[0], body.edits, dev[1])
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.post("/v1/overlay/habits/v2")
    def overlay_habits_v2(body: HabitsV2In, dev: tuple[str, str] = Depends(overlay_write)):
        out = svc.overlay.apply_v2_edits(dev[0], body.edits, dev[1])
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.get("/v1/overlay/habits/today")
    @app.get("/api/habits/today")
    def api_habits_today(dev: tuple[str, str] = Depends(overlay_read)):
        out = svc.overlay.get_habits_today(dev[0])
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.post("/v1/overlay/habits/log")
    @app.post("/api/habits/log")
    def api_habits_log(body: HabitLogIn, dev: tuple[str, str] = Depends(overlay_write)):
        out = svc.overlay.apply_habit_log(dev[0], body, dev[1])
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.get("/v1/overlay/habits/history")
    @app.get("/api/habits/history")
    def api_habits_history(days: int = Query(default=30, ge=1, le=183),
                           dev: tuple[str, str] = Depends(overlay_read)):
        out = svc.overlay.get_habits_history(dev[0], days=days)
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.put("/v1/overlay/week-plan")
    def overlay_week_plan(body: WeekPlanIn, dev: tuple[str, str] = Depends(overlay_week_plan_dev)):
        n = svc.overlay.put_week_plan(dev[0], body, dev[1])   # the owner is the token's app, never a request field
        if n is None:
            raise _404()
        return JSONResponse({"status": "ok", "slots": n}, headers=NO_STORE)

    @app.post("/v1/overlay/measured")
    def overlay_measured(body: MeasuredIn, dev: tuple[str, str] = Depends(overlay_hub)):
        out = svc.overlay.put_measured(dev[0], body)
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.put("/v1/overlay/progress")
    def overlay_progress(body: ProgressIn, dev: tuple[str, str] = Depends(overlay_hub)):
        out = svc.overlay.put_progress(dev[0], body)
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.post("/v1/overlay/vitals")
    def overlay_vitals_post(body: HealthVitalsIn, dev: tuple[str, str] = Depends(overlay_vitals_write)):
        out = svc.overlay.put_vitals(dev[0], body.items, dev[1])
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.delete("/v1/overlay/vitals")
    def overlay_vitals_delete_route(dev: tuple[str, str] = Depends(overlay_vitals_delete)):
        return JSONResponse(svc.overlay.delete_vitals(dev[0], dev[1]), headers=NO_STORE)

    @app.post("/v1/gym/bests")
    def gym_bests_post(body: GymBestsIn, dev: tuple[str, str] = Depends(gym_bests_write)):
        out = svc.overlay.put_vitals(dev[0], body.items, dev[1])
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.delete("/v1/gym/bests")
    def gym_bests_delete_route(dev: tuple[str, str] = Depends(gym_bests_delete)):
        return JSONResponse(svc.overlay.delete_vitals(dev[0], dev[1]), headers=NO_STORE)

    @app.post("/v1/overlay/activities")
    def overlay_activity(body: ActivityIn, dev: tuple[str, str] = Depends(overlay_hub)):
        out = svc.overlay.put_activity(dev[0], body)
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.delete("/v1/overlay/activities/{op_id}")
    def overlay_activity_delete(op_id: str = Path(min_length=8, max_length=64, pattern=r"^[A-Za-z0-9\-]+$"),
                                dev: tuple[str, str] = Depends(overlay_hub)):
        out = svc.overlay.delete_activity(dev[0], op_id)
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.get("/v1/overlay/activities")
    def overlay_activities(first: date = Query(alias="from"), last: date = Query(alias="to"),
                           dev: tuple[str, str] = Depends(overlay_hub)):
        if not (2000 <= first.year <= 2100 and timedelta(0) <= last - first <= timedelta(days=62)):
            raise HTTPException(422, "from..to must be 0 to 62 days", headers=NO_STORE)
        out = svc.overlay.activities(dev[0], first, last)
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.put("/v1/overlay/fixed-slots")
    def overlay_fixed_slots(body: FixedSlotsIn, dev: tuple[str, str] = Depends(overlay_hub)):   # written by the hub only
        n = svc.overlay.put_fixed_slots(dev[0], body)
        if n is None:
            raise _404()
        return JSONResponse({"status": "ok", "slots": n}, headers=NO_STORE)

    @app.put("/v1/overlay/slot-missed")
    def overlay_slot_missed(body: SlotMissedIn, dev: tuple[str, str] = Depends(overlay_hub)):
        out = svc.overlay.put_slot_missed(dev[0], body)
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.get("/v1/overlay/training-week")
    def training_week(dev: tuple[str, str] = Depends(overlay_week_plan_dev)):
        """Its own address: an app that does not know it keeps the whole overlay reply on the phone, and these are the other sports."""
        out = svc.coach_week.training_week(dev[0])
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.post("/v1/overlay/coach-week/undo")
    def coach_week_undo(body: CoachWeekUndoIn, dev: tuple[str, str] = Depends(overlay_week_plan_dev)):
        out = svc.coach_week.undo(dev[0], body.monday, body.type)
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.put("/v1/gym/session/{op_id}")
    def gym_session_put(body: GymSessionIn, op_id: str = Path(min_length=8, max_length=64, pattern=r"^[A-Za-z0-9\-]+$"),
                        dev: tuple[str, str] = Depends(overlay_gym)):
        out = svc.overlay.put_gym_session(dev[0], op_id, body)
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.delete("/v1/gym/session/{op_id}")
    def gym_session_delete(op_id: str = Path(min_length=8, max_length=64, pattern=r"^[A-Za-z0-9\-]+$"),
                           dev: tuple[str, str] = Depends(overlay_gym)):
        out = svc.overlay.delete_activity(dev[0], op_id, app="gym")
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.put("/v1/overlay/profile")
    def overlay_profile(body: ProfileIn, dev: tuple[str, str] = Depends(overlay_write)):
        if not svc.overlay.put_profile(dev[0], body):
            raise _404()
        return JSONResponse({"status": "ok"}, headers=NO_STORE)

    @app.get("/v1/overlay/tiles")
    def overlay_tiles(dev: tuple[str, str] = Depends(tiles_read)):
        """The desk deck's figures as ready tiles, for Health Supreme's home-screen widget."""
        out = deck_tiles.read_tiles(svc.s.db_path, dev[0], enabled=svc.s.deck_fitness)
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    # --- local server-to-server deck routes (deck-fitness contract v1, sections 3 and 4) ---
    @app.get("/internal/deck/fitness", include_in_schema=False)
    def internal_deck_fitness(uid: str = Depends(deck_internal)):
        out = deck_fitness.read_fitness(svc.s.db_path, uid, enabled=svc.s.deck_fitness)
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.get("/internal/deck/trend", include_in_schema=False)
    def internal_deck_trend(metric: str | None = Query(default=None), uid: str = Depends(deck_internal)):
        if not metric or metric not in deck_fitness.METRICS:
            raise _404()
        out = deck_fitness.read_trend(svc.s.db_path, uid, metric, enabled=svc.s.deck_fitness)
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.get("/internal/deck/habits", include_in_schema=False)
    def internal_deck_habits(uid: str = Depends(deck_internal)):
        out = svc.overlay.get_deck_habits(uid)
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.post("/internal/deck/habits", include_in_schema=False)
    def internal_deck_habits_tap(body: HabitLogIn, uid: str = Depends(deck_internal)):
        out = svc.overlay.apply_habit_log(uid, body, "deck")
        if out is None:
            raise _404()
        deck_state = svc.overlay.get_deck_habits(uid)
        if deck_state is None:
            raise _404()
        return JSONResponse({"results": out["results"], "habits": deck_state}, headers=NO_STORE)

    @app.post("/internal/coach/message", include_in_schema=False)
    def internal_coach_message(body: DeckCoachMessageIn, uid: str = Depends(deck_internal)):
        with db.ro(svc.s.db_path) as c:
            u = c.execute("SELECT * FROM users WHERE id=?", (uid,)).fetchone()
        if u is None:
            raise _404()
        user = dict(u)
        ch = svc.channels.get(user["channel"])
        inb = Inbound(
            channel=user["channel"],
            ref=user["chat_ref"],
            msg_id=f"{deck_fitness.DECK_MSG_PREFIX}{body.msg_id}",
            text=body.text,
        )
        taken = svc.coach.accept(ch, inb, user, now_utc())
        if not taken:
            return JSONResponse({"status": "off"}, status_code=409, headers=NO_STORE)
        return JSONResponse({"status": "accepted"}, status_code=200, headers=NO_STORE)

    @app.get("/internal/coach/reply", include_in_schema=False)
    def internal_coach_reply(msg_id: str | None = Query(default=None), uid: str = Depends(deck_internal)):
        if not msg_id or not _DECK_MSG_ID_RE.match(msg_id):
            raise _404()
        mac = svc._mac(f"{deck_fitness.DECK_MSG_PREFIX}{msg_id}")
        out = deck_fitness.read_coach_reply(svc.s.db_path, uid, mac)
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    # --- webhooks ---
    @app.post("/hooks/telegram")
    async def hook_telegram(request: Request):
        want = settings.telegram_webhook_secret or ""
        got = request.headers.get("x-telegram-bot-api-secret-token", "")
        if not want or not safe_eq(want, got):
            raise HTTPException(403, "forbidden")
        try:
            update = await request.json()
        except ValueError:
            return {"ok": True}
        try:
            inb = TelegramChannel.parse(update) if isinstance(update, dict) else None
        except (AttributeError, TypeError, KeyError, ValueError):
            inb = None  # odd shapes from a signed sender are ignored, never a 500
        if inb:
            await _run_sync(svc.handle_inbound, inb)
        return {"ok": True}

    @app.get("/hooks/whatsapp")
    def hook_wa_verify(hub_mode: str = Query("", alias="hub.mode"), hub_token: str = Query("", alias="hub.verify_token"),
                       hub_challenge: str = Query("", alias="hub.challenge")):
        if not settings.wa_ready or hub_mode != "subscribe" or not safe_eq(settings.wa_verify_token or "", hub_token):
            raise HTTPException(403, "forbidden")
        return Response(hub_challenge, media_type="text/plain")

    @app.post("/hooks/whatsapp")
    async def hook_wa(request: Request):
        if not settings.wa_ready:
            raise HTTPException(404, "disabled")
        raw = await request.body()  # signature is over the raw bytes, before any parsing
        if not verify_wa_signature(settings.wa_app_secret or "", raw, request.headers.get("x-hub-signature-256")):
            raise HTTPException(403, "bad signature")
        try:
            payload = await request.json()
        except ValueError:
            return {"ok": True}
        try:
            msgs = WhatsAppChannel.parse(payload) if isinstance(payload, dict) else []
        except (AttributeError, TypeError, KeyError, ValueError):
            msgs = []
        for inb in msgs:
            await _run_sync(svc.handle_inbound, inb)
        return {"ok": True}

    if settings.miniapp_enabled and settings.telegram_enabled:
        from . import miniapp
        miniapp.install(app, settings, svc)

    return app


async def _run_sync(fn, *a):
    import asyncio
    await asyncio.to_thread(fn, *a)


def app_from_env() -> FastAPI:
    return create_app(Settings.from_env())
