"""FastAPI surface: /v1 (device token), /hooks (signed/secret-checked), /healthz."""
from __future__ import annotations

import hmac
import logging
import threading
import time
from contextlib import asynccontextmanager
from collections import defaultdict, deque
from datetime import date, timedelta
from typing import Literal

import httpx
from fastapi import Depends, FastAPI, Header, HTTPException, Path, Query, Request, Response
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field, StrictBool, StrictInt, field_validator

from . import llm, logs
from .channels import TelegramChannel, WhatsAppChannel, verify_wa_signature
from .coach import llmhealth
from .config import Settings
from .overlay import ActivityIn, FixedSlotsIn, HabitsIn, MeasuredIn, OverlayOnIn, ProfileIn, UserLimiter, WeekPlanIn
from .service import NotFound, RateLimited, RunIn, Service
from .timeutil import now_utc, valid_zone

log = logging.getLogger("companion")

V1_LIMIT = 8 * 1024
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
        limit = HOOK_LIMIT if scope["path"].startswith("/hooks") else V1_LIMIT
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


class ConsentIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    consent_version: StrictInt = Field(ge=0, le=1000)  # kCompanionConsentVersion the runner agreed to in the app
    # Consent v4 sub-choices; omitted = leave as stored. Only kept while consent is at or above the memory version.
    health_notes: StrictBool | None = None   # "Keep health notes too" (default off)
    training_sync: StrictBool | None = None  # training-numbers sync (default on)
    coach_chat: StrictBool | None = None     # False = turn the coach chat off: delete chats and memory, drop to check-ins only
    coach_memory: StrictBool | None = None   # False = turn coach memory off: delete it, drop to v3, keep check-ins and the coach
    # Open-mode PR3a (B4): the coach sheet's wording the runner just agreed to, echoed from coach_offer.wording. A value that
    # is not a current wording (llm.WORDING) is a 422; one that is not the wording for this runner's route is not stored
    # (service). Omitted (every old build) = leave as stored, never set and never cleared.
    coach_wording: str | None = Field(default=None, max_length=16)

    @field_validator("coach_wording")
    @classmethod
    def _known_wording(cls, v):
        if v is not None and v not in llm.WORDING.values():
            raise ValueError("unknown coach wording")
        return v


class SettingsIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    quiet_start_min: int | None = Field(default=None, ge=0, lt=1440)
    quiet_end_min: int | None = Field(default=None, ge=0, lt=1440)
    zone_id: str | None = Field(default=None, max_length=64, pattern=ZONE_RE)
    weather: StrictBool | None = None  # "Weather in suggestions" switch; false also deletes the stored area
    route_shape: StrictBool | None = None  # "Show route shape on cards" switch; false also deletes every stored shape
    heart_rate: StrictBool | None = None   # "Heart rate on cards": a trail block's hr series is stored and drawn only while true; false drops stored series
    place_names: StrictBool | None = None  # the place opt-in: a trail name is stored and drawn only while true; false drops stored names

    _zone = field_validator("zone_id")(_check_zone)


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

    def current_user(authorization: str | None = Header(default=None)) -> str:
        if not authorization or not authorization.lower().startswith("bearer "):
            raise HTTPException(401, "unauthorised")
        uid = svc.authenticate(authorization[7:].strip())
        if not uid:
            raise HTTPException(401, "unauthorised")
        return uid

    @app.get("/healthz")
    def healthz():
        return {"ok": True, "overdue_outbox": svc.overdue_count(), "replay_held": svc.replay_held(),
                # coach jobs in a row with no model answer (llmhealth); health-watch alerts at 3+
                "coach_llm_failing": llmhealth.failing(svc.s.db_path), "llm_backend": svc.s.llm_backend,
                "llm_others": svc.s.llm_others}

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
        svc.set_settings(uid, body.quiet_start_min, body.quiet_end_min, body.zone_id, body.weather, body.route_shape, body.place_names, body.heart_rate)
        return {"status": "ok"}

    @app.put("/v1/me/consent")
    def put_consent(body: ConsentIn, uid: str = Depends(current_user)):
        """The app calls this when the runner taps Agree on the companion consent card (and may repeat it). The latest
        value wins, so a lower one withdraws check-ins. Check-ins need a value at or above the server's requirement."""
        try:
            ok = svc.set_checkin_consent(uid, body.consent_version, health_notes=body.health_notes, training_sync=body.training_sync, coach_memory=body.coach_memory, coach_chat=body.coach_chat,
                                         coach_wording=body.coach_wording)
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
    NO_STORE = {"Cache-Control": "no-store"}

    def overlay_device(authorization: str | None = Header(default=None)) -> tuple[str, str]:
        """(user id, app) for an overlay call: the app decides a habit row's source (run | gym)."""
        if not authorization or not authorization.lower().startswith("bearer "):
            raise HTTPException(401, "unauthorised")
        found = svc.authenticate_device(authorization[7:].strip())
        if not found:
            raise HTTPException(401, "unauthorised")
        if not overlay_limiter.allow(found[0]):
            raise HTTPException(429, "slow down", headers=NO_STORE)
        return found

    def overlay_user(dev: tuple[str, str] = Depends(overlay_device)) -> str:
        return dev[0]

    def _404():
        return HTTPException(404, "not found", headers=NO_STORE)

    @app.put("/v1/overlay")
    def overlay_on(body: OverlayOnIn | None = None, dev: tuple[str, str] = Depends(overlay_device)):
        uid = dev[0]
        if not svc.overlay.turn_on(uid):
            raise _404()
        out = svc.overlay.get(uid, app=dev[1])
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.delete("/v1/overlay")
    def overlay_off(uid: str = Depends(current_user)):   # not rate limited: switching off must never be refused
        svc.overlay.turn_off(uid)   # always works, even with the flag off: switching off must never fail
        return JSONResponse({"status": "off"}, headers=NO_STORE)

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
                    dev: tuple[str, str] = Depends(overlay_device)):
        out = svc.overlay.get(dev[0], app=dev[1], others=with_ == "others")
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.post("/v1/overlay/habits")
    def overlay_habits(body: HabitsIn, dev: tuple[str, str] = Depends(overlay_device)):
        out = svc.overlay.apply_edits(dev[0], body.edits, dev[1])
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.put("/v1/overlay/week-plan")
    def overlay_week_plan(body: WeekPlanIn, dev: tuple[str, str] = Depends(overlay_device)):
        if dev[1] == "health":   # the hub has no plan of its own, and this PUT replaces the app plan: it must not wipe Run's
            raise HTTPException(422, "no week plan for this app", headers=NO_STORE)
        n = svc.overlay.put_week_plan(dev[0], body, dev[1])   # the owner is the token's app, never a request field
        if n is None:
            raise _404()
        return JSONResponse({"status": "ok", "slots": n}, headers=NO_STORE)

    @app.post("/v1/overlay/measured")
    def overlay_measured(body: MeasuredIn, uid: str = Depends(overlay_user)):
        out = svc.overlay.put_measured(uid, body)
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.post("/v1/overlay/activities")
    def overlay_activity(body: ActivityIn, uid: str = Depends(overlay_user)):
        out = svc.overlay.put_activity(uid, body)
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.delete("/v1/overlay/activities/{op_id}")
    def overlay_activity_delete(op_id: str = Path(min_length=8, max_length=64, pattern=r"^[A-Za-z0-9\-]+$"),
                                uid: str = Depends(overlay_user)):
        out = svc.overlay.delete_activity(uid, op_id)
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.get("/v1/overlay/activities")
    def overlay_activities(first: date = Query(alias="from"), last: date = Query(alias="to"),
                           uid: str = Depends(overlay_user)):
        if not (2000 <= first.year <= 2100 and timedelta(0) <= last - first <= timedelta(days=62)):
            raise HTTPException(422, "from..to must be 0 to 62 days", headers=NO_STORE)
        out = svc.overlay.activities(uid, first, last)
        if out is None:
            raise _404()
        return JSONResponse(out, headers=NO_STORE)

    @app.put("/v1/overlay/fixed-slots")
    def overlay_fixed_slots(body: FixedSlotsIn, dev: tuple[str, str] = Depends(overlay_device)):
        if dev[1] != "health":   # written by the hub only
            raise HTTPException(422, "no fixed slots for this app", headers=NO_STORE)
        n = svc.overlay.put_fixed_slots(dev[0], body)
        if n is None:
            raise _404()
        return JSONResponse({"status": "ok", "slots": n}, headers=NO_STORE)

    @app.put("/v1/overlay/profile")
    def overlay_profile(body: ProfileIn, uid: str = Depends(overlay_user)):
        if not svc.overlay.put_profile(uid, body):
            raise _404()
        return JSONResponse({"status": "ok"}, headers=NO_STORE)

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
