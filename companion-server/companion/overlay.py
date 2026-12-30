"""Fitness overlay, Phase 1 (contract: companion-server/OVERLAY_API.md; spec: eng-review fitness-overlay-p1).

Daily habits (food, sleep, alcohol), the runner's week, the Health Age profile, and the gate. Every gate miss is a 404 at
the route (B6: the app wipes its token on 401/403). Logs carry counts only, never a habit value.
"""
from __future__ import annotations

import hashlib
import logging
import math
import re
import threading
import time
from collections import defaultdict, deque
from datetime import date, datetime, timedelta
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, StrictBool, StrictFloat, StrictInt, field_validator, model_validator

from . import activities as act
from . import db
from . import deck_fitness as df
from . import habit_score as hs
from . import checkin_copy as cc
from . import default_week as dw
from .health_age import FORMULA_V
from .timeutil import iso, now_utc, parse_iso, to_local

log = logging.getLogger("companion")

HABIT_DAYS = 28           # habits returned / read: [M-27, M]
EDIT_BACK_DAYS = 3        # editable: M-3 .. M-1 (B7)
EDIT_PAST_CLAMP = timedelta(days=4)
EDIT_FUTURE_CLAMP = timedelta(minutes=2)
MAX_EDITS = 20
MAX_SLOTS = 28
CALLS_PER_HOUR = 120
MISSED_AHEAD_DAYS = 14    # a fixed day can be called off this far ahead
BACKFILL_DAYS = 35        # measured nights accepted: [M-35, M] (B3); also the Progress score's days
PROGRESS_MAX_PARTS = 10   # Progress parts: 3 today (recovery, load, health); strength and fuel join later

ROW_VALUES: dict[str, frozenset[str]] = {
    "food": frozenset({"yes", "no"}),
    "sleep": frozenset({"yes", "no"}),
    "alcohol": frozenset({"none", "few", "lot"}),
}
ROWS = ("food", "sleep", "alcohol")
CLEARED = "cleared"
OVERLAY_TABLES = ("daily_habits", "habit_ops", "habit_entries", "habit_entries_ops", "habit_score_daily",
                  "week_slots", "overlay_profile", "health_age_daily", "overlay_measured",
                  "overlay_activities", "overlay_fixed_slots", "overlay_slot_missed", "overlay_coach_weeks", "overlay_progress",
                  "overlay_vitals", "whoop_daily", "whoop_runs")   # emptied only by DELETE /v1/overlay/data (and with the runner)
NIGHT_FIELDS = ("rhr", "hrv_ms", "sleep_min", "sleep_mid_min", "coverage_pct")
MEASURED_GROUPS = (("night_at", NIGHT_FIELDS), ("steps_at", ("steps",)))
MEASURED_FIELDS = (*NIGHT_FIELDS, "steps")
# written by the hub only: what its DELETE /v1/overlay/app removes (reply key, table)
HUB_TABLES = (("measured", "overlay_measured"), ("activities", "overlay_activities"), ("fixed_slots", "overlay_fixed_slots"),
              ("slots_missed", "overlay_slot_missed"), ("progress", "overlay_progress"))
OP_KEEP_DAYS = 8   # an applied op_id is remembered this long: past the editable window (M-3) plus the 4-day clamp

_SAFE_TEXT = re.compile(r"^[^\x00-\x1f\x7f<>]*$")
# Bidi controls, invisible spaces and line/paragraph separators (review r2: not all of category Cf, so the ZWJ in emoji
# such as a runner with a skin tone or gender, and the soft hyphen, still pass).
_HIDDEN = frozenset("\u061c\u200b\u200c\u200e\u200f\u2028\u2029\u202a\u202b\u202c\u202d\u202e"
                    "\u2060\u2061\u2062\u2063\u2064\u2066\u2067\u2068\u2069\ufeff")
_LINKISH = re.compile(r"(https?://|www\.|@|\.(com|net|org|io|xyz)\b)", re.I)


# ------------------------------------------------------------------------------------------------- request models
class OverlayOnIn(BaseModel):
    model_config = ConfigDict(extra="forbid")


class HabitEdit(BaseModel):
    model_config = ConfigDict(extra="forbid")
    op_id: str = Field(min_length=8, max_length=64, pattern=r"^[A-Za-z0-9\-]+$")
    day: date
    row: Literal["food", "sleep", "alcohol"]
    value: Literal["yes", "no", "none", "few", "lot"] | None
    edited_at: datetime

    @field_validator("edited_at")
    @classmethod
    def _aware(cls, v: datetime) -> datetime:
        if v.tzinfo is None:
            raise ValueError("edited_at needs a timezone")
        return v


class HabitsIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    edits: list[HabitEdit] = Field(min_length=1, max_length=MAX_EDITS)


class HabitV2Edit(BaseModel):
    model_config = ConfigDict(extra="forbid")
    op_id: str = Field(min_length=8, max_length=64, pattern=r"^[A-Za-z0-9\-_]+$")
    day: date
    pillar: Literal["alcohol", "nutrition", "sugar", "sleep_night", "exercise"]
    value: Literal["none", "few", "mod", "lot", "clean", "mixed", "poor", "little", "great", "okay", "workout", "active", "rest"] | None
    edited_at: datetime

    @field_validator("edited_at")
    @classmethod
    def _aware(cls, v: datetime) -> datetime:
        if v.tzinfo is None:
            raise ValueError("edited_at needs a timezone")
        return v


class HabitsV2In(BaseModel):
    model_config = ConfigDict(extra="forbid")
    edits: list[HabitV2Edit] = Field(min_length=1, max_length=MAX_EDITS)


class HabitLogIn(BaseModel):
    """POST /api/habits/log, /v1/overlay/habits/log, and /internal/deck/habits.

    Supports single-pillar tap, 'clean_day' preset, 'reset' day clear, or batch 'edits'.
    """
    model_config = ConfigDict(extra="forbid")
    day: date | None = None
    pillar: Literal["alcohol", "nutrition", "sugar", "sleep_night", "exercise"] | None = None
    value: Literal["none", "few", "mod", "lot", "clean", "mixed", "poor", "little", "great", "okay", "workout", "active", "rest"] | None = None
    action: Literal["tap", "clean_day", "reset"] = "tap"
    op_id: str | None = Field(default=None, min_length=8, max_length=64, pattern=r"^[A-Za-z0-9\-_]+$")
    edited_at: datetime | None = None
    edits: list[HabitV2Edit] | None = Field(default=None, min_length=1, max_length=MAX_EDITS)

    @field_validator("edited_at")
    @classmethod
    def _aware(cls, v: datetime | None) -> datetime | None:
        if v is not None and v.tzinfo is None:
            raise ValueError("edited_at needs a timezone")
        return v

    @model_validator(mode="after")
    def _shape(self):
        if self.edits is not None:
            if self.pillar is not None or self.action != "tap":
                raise ValueError("send either edits or single tap/action")
            return self
        if self.action == "tap":
            if self.pillar is None:
                raise ValueError("pillar is required for tap")
            if self.value is not None and self.value not in hs.PILLAR_VALUES[self.pillar]:
                raise ValueError("invalid value for pillar")
        return self


def _clean_text(v: str | None) -> str | None:
    if v is None:
        return v
    if not _SAFE_TEXT.match(v) or _LINKISH.search(v) or any(ch in _HIDDEN for ch in v):
        raise ValueError("plain text only")
    return v


class WeekSlotIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    slot_id: str = Field(pattern=r"^[a-z0-9_]{1,16}$")
    date: date
    kind: Literal["run", "gym", "race_sim", "fixed", "rest"]
    title: str = Field(min_length=1, max_length=60)
    size: str | None = Field(default=None, max_length=24)
    state: Literal["planned", "done", "moved", "skipped"] = "planned"
    effort: Literal["easy", "long", "hard"] | None = None   # S5: Run's hint for Gym's run guard

    _t = field_validator("title", "size")(_clean_text)


class WeekPlanIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    monday: date
    slots: list[WeekSlotIn] = Field(max_length=MAX_SLOTS)

    @model_validator(mode="after")
    def _week(self):
        if self.monday.weekday() != 0:
            raise ValueError("monday must be a Monday")
        end = self.monday + timedelta(days=13)
        ids = set()
        for s in self.slots:
            if not self.monday <= s.date <= end:
                raise ValueError("slot date outside the two weeks")
            if s.slot_id in ids:
                raise ValueError("duplicate slot_id")
            ids.add(s.slot_id)
        return self


class Vo2In(BaseModel):
    model_config = ConfigDict(extra="forbid")
    value: StrictFloat | StrictInt = Field(ge=10, le=90)
    method: Literal["cooper", "vdot"]
    as_of: date


class ProfileIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    birth_year: StrictInt | None = None
    sex: Literal["m", "f"] | None = None
    vo2: Vo2In | None = None

    @field_validator("birth_year")
    @classmethod
    def _year(cls, v):
        if v is not None and not 1920 <= v <= now_utc().year - 10:
            raise ValueError("birth_year out of range")
        return v

    @field_validator("vo2")
    @classmethod
    def _not_future(cls, v):
        if v is not None and v.as_of > (now_utc() + timedelta(days=1)).date():
            raise ValueError("vo2.as_of is in the future")
        return v


class MeasuredIn(BaseModel):
    """One day's measured values from one source. Every value is nullable (B3)."""
    model_config = ConfigDict(extra="forbid")
    day: date
    source: Literal["strap", "health_connect"]
    computed_at: datetime
    rhr: StrictInt | None = Field(default=None, ge=30, le=120)
    hrv_ms: StrictFloat | StrictInt | None = Field(default=None, ge=5, le=250)
    sleep_min: StrictInt | None = Field(default=None, ge=0, le=960)
    sleep_mid_min: StrictInt | None = Field(default=None, ge=0, le=1439)
    steps: StrictInt | None = Field(default=None, ge=0, le=150000)
    coverage_pct: StrictFloat | StrictInt | None = Field(default=None, ge=0, le=100)

    @field_validator("computed_at")
    @classmethod
    def _aware(cls, v: datetime) -> datetime:
        if v.tzinfo is None:
            raise ValueError("computed_at needs a timezone")
        return v


SportKind = Literal["hockey", "walk", "cycle", "padel", "other", "gym", "swim", "football"]
NEW_KINDS = frozenset({"gym", "swim", "football"})   # taken only while coach_sports is on
_FX = r"^fx-[a-z0-9]{1,12}-[0-9]{8}$"


class ActivityIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    op_id: str = Field(min_length=8, max_length=64, pattern=r"^[A-Za-z0-9\-]+$")
    start: datetime
    end: datetime
    kind: SportKind
    source: Literal["strap_auto", "manual", "slot_confirm"]
    avg_hr: StrictInt | None = Field(default=None, ge=30, le=240)
    strain: StrictFloat | StrictInt | None = Field(default=None, ge=0, le=21)
    estimated: StrictBool
    slot_id: str | None = Field(default=None, pattern=_FX)
    hard: StrictBool | None = None                  # the runner's own word for it
    legs: StrictBool | None = None                  # gym only

    @model_validator(mode="after")
    def _span(self):
        if self.start.tzinfo is None or self.end.tzinfo is None:
            raise ValueError("start and end need a timezone")
        if not timedelta(0) < self.end - self.start <= timedelta(hours=24):
            raise ValueError("end must be after start, within 24 h")
        if self.start.year < 2000:   # the years at the edge of the calendar overflow in another zone
            raise ValueError("start is out of range")
        if (self.slot_id is None) == (self.source == "slot_confirm"):
            raise ValueError("slot_id goes with source slot_confirm, and only with it")
        if self.legs is not None and self.kind != "gym":
            raise ValueError("legs goes with kind gym")
        return self


class GymSessionIn(BaseModel):
    """PUT /v1/gym/session/{op_id}: a finished Gym session. Times, legs and how hard; never a set, a weight or a note."""
    model_config = ConfigDict(extra="forbid")
    start: datetime
    end: datetime
    legs: StrictBool
    hard: StrictBool | None = None

    @model_validator(mode="after")
    def _span(self):
        if self.start.tzinfo is None or self.end.tzinfo is None:
            raise ValueError("start and end need a timezone")
        if not timedelta(0) < self.end - self.start <= timedelta(hours=24):
            raise ValueError("end must be after start, within 24 h")
        if self.start.year < 2000:   # the years at the edge of the calendar overflow in another zone
            raise ValueError("start is out of range")
        return self


class CoachWeekUndoIn(BaseModel):
    """POST /v1/overlay/coach-week/undo: put the hard or the long run of that week back on its own day."""
    model_config = ConfigDict(extra="forbid")
    monday: date
    type: Literal["quality", "long"]


class SlotMissedIn(BaseModel):
    """PUT /v1/overlay/slot-missed: the answer to "Did you play?" on one date. false takes a "no" back."""
    model_config = ConfigDict(extra="forbid")
    slot_id: str = Field(pattern=_FX)
    missed: StrictBool


class ProgressIn(BaseModel):
    """PUT /v1/overlay/progress: Health Supreme's daily Progress score (fitness-score-link plan). The score only, never its
    part values. `score` must be sent; null = the hub had too little data that day (the chip shows a dash)."""
    model_config = ConfigDict(extra="forbid")
    day: date
    score: StrictInt | None = Field(ge=0, le=100)
    parts: StrictInt = Field(ge=0, le=PROGRESS_MAX_PARTS)
    of: StrictInt = Field(ge=1, le=PROGRESS_MAX_PARTS)
    formula_v: StrictInt = Field(ge=1, le=1000)
    computed_at: datetime

    @model_validator(mode="after")
    def _check(self):
        if self.computed_at.tzinfo is None:
            raise ValueError("computed_at needs a timezone")
        if self.parts > self.of:
            raise ValueError("parts must not exceed of")
        return self


MAX_VITALS_ITEMS = 200


class VitalItemIn(BaseModel):
    """One daily metric item for POST /v1/overlay/vitals or POST /v1/gym/bests (deck-fitness contract v1)."""
    model_config = ConfigDict(extra="forbid")
    day: date
    metric: Literal["recovery", "strain", "weight_kg", "body_fat_pct", "bench_1rm_kg", "chin_ups"]
    value: StrictFloat | StrictInt | None
    low: StrictFloat | StrictInt | None = None
    high: StrictFloat | StrictInt | None = None
    computed_at: datetime

    @model_validator(mode="after")
    def _check(self):
        if self.computed_at.tzinfo is None:
            raise ValueError("computed_at needs a timezone")
        if (self.low is None) != (self.high is None):
            raise ValueError("low and high must be sent together")
        if self.low is not None:
            if self.metric != "strain" or self.value is None:
                raise ValueError("low and high apply only to a non-null strain value")
            if not (math.isfinite(self.low) and math.isfinite(self.high)):
                raise ValueError("low and high must be finite")
            if not (0.0 <= float(self.low) <= float(self.high) <= 21.0):
                raise ValueError("strain target out of range")
        if self.value is not None:
            if not math.isfinite(self.value):
                raise ValueError("value must be finite")
            lo, hi, whole = df.METRIC_BOUNDS[self.metric]
            if whole and not isinstance(self.value, int):
                raise ValueError(f"{self.metric} must be a whole number")
            if not (lo <= float(self.value) <= hi):
                raise ValueError(f"{self.metric} out of range")
        return self


class HealthVitalItemIn(VitalItemIn):
    metric: Literal["recovery", "strain", "weight_kg", "body_fat_pct"]


class GymBestItemIn(VitalItemIn):
    metric: Literal["bench_1rm_kg", "chin_ups"]


class HealthVitalsIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    items: list[HealthVitalItemIn] = Field(min_length=1, max_length=MAX_VITALS_ITEMS)


class GymBestsIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    items: list[GymBestItemIn] = Field(min_length=1, max_length=MAX_VITALS_ITEMS)


class FixedSlotIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    slot_id: str = Field(pattern=r"^[a-z0-9]{1,12}$")
    weekday: StrictInt = Field(ge=0, le=6)          # 0 = Monday
    time: str = Field(pattern=r"^([01][0-9]|2[0-3]):[0-5][0-9]$")
    title: str = Field(min_length=1, max_length=60)
    match: StrictBool = False                       # only picks the default strain
    kind: SportKind | None = None                   # what the coach plans around; None = not said, so nothing
    hard: StrictBool | None = None
    legs: StrictBool | None = None                  # gym only

    _t = field_validator("title")(_clean_text)

    @model_validator(mode="after")
    def _legs(self):
        if self.legs is not None and self.kind != "gym":
            raise ValueError("legs goes with kind gym")
        return self


class FixedSlotsIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    slots: list[FixedSlotIn] = Field(max_length=7)

    @model_validator(mode="after")
    def _unique(self):
        if len({s.slot_id for s in self.slots}) != len(self.slots):
            raise ValueError("duplicate slot_id")
        return self


# ------------------------------------------------------------------------------------------------- pure helpers
def local_today(zone_id: str | None, now: datetime) -> date:
    return to_local(now, zone_id).date()


def editable_days(today: date) -> list[date]:
    return [today - timedelta(days=k) for k in range(EDIT_BACK_DAYS, 0, -1)]


def _part_op(base: str, pillar: str) -> str:
    """The op_id of one habit of a preset: the same for a second try, and never cut off into the id of another habit."""
    full = f"{base}-{pillar}"
    return full if len(full) <= 64 else f"{hashlib.sha256(base.encode()).hexdigest()[:40]}-{pillar}"


def clamp_edited_at(edited_at: datetime, now: datetime) -> datetime:
    return min(max(edited_at, now - EDIT_PAST_CLAMP), now + EDIT_FUTURE_CLAMP)


_RUN_WORD = {"easy": "Easy run", "long": "Long run", "tempo": "Tempo", "interval": "Intervals", "race": "Race",
             "trail": "Trail run"}


def _done_run_slots(hist: list[dict], zone_id: str | None, monday: date, today: date) -> list[dict]:
    """One `done` run slot per local day from Monday to today on which the runner ran. A run's day is where it was
    run (its own zone, else the runner's), as the app buckets it. Test uploads (real_upload = 0) are left out."""
    days: dict[date, list[dict]] = {}
    for r in hist:   # newest first
        if r.get("real_upload") == 0 or not r.get("start_utc"):
            continue
        day = to_local(parse_iso(r["start_utc"]), r.get("zone_id") or zone_id).date()
        if monday <= day <= today:
            days.setdefault(day, []).append(r)
    out = []
    for day in sorted(days):
        runs = days[day]
        main = max(runs, key=lambda r: r.get("duration_s") or 0)
        title = main.get("session_name") or _RUN_WORD.get(main.get("type"), "Run")
        km = round(sum(r.get("distance_m") or 0 for r in runs) / 1000)   # whole km, as the planned default slots
        out.append({"slot_id": f"r{day:%Y%m%d}", "date": day.isoformat(), "kind": "run",
                    "title": title if len(runs) == 1 else f"{title} +{len(runs) - 1}",
                    "size": f"{km} km" if km else "", "state": "done", "source": "default"})
    return out


def monday_of(d: date) -> date:
    return d - timedelta(days=d.weekday())


class UserLimiter:
    """CALLS_PER_HOUR overlay calls per runner (all overlay routes together). In memory: one uvicorn worker."""

    def __init__(self, n: int = CALLS_PER_HOUR, window_s: int = 3600):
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


# ------------------------------------------------------------------------------------------------- the service part
class Overlay:
    def __init__(self, svc):
        self.svc, self.s = svc, svc.s

    # ---- gate
    def allowlisted(self, u: Any) -> bool:
        a = self.s.overlay_allowlist
        return bool(a) and (u["id"] in a or (bool(u["tester_no"]) and f"T{u['tester_no']}" in a)
                            or f"{u['channel']}:{u['chat_ref']}" in a)

    def available(self, u: Any) -> bool:
        """Flag on and the runner allowlisted: the app may offer the switch (next_session.overlay)."""
        return bool(self.s.overlay) and self.allowlisted(u)

    def gate(self, c, uid: str) -> str | None:
        """None when the overlay is ON for this runner, else why not. Read fresh from the database."""
        if not self.s.overlay:
            return "off"
        u = c.execute("SELECT id, tester_no, channel, chat_ref, overlay_optin FROM users WHERE id=?", (uid,)).fetchone()
        if not u:
            return "gone"
        if not self.allowlisted(u):
            return "allowlist"
        if not u["overlay_optin"]:
            return "optin"
        return None

    def available_for(self, c, uid: str) -> bool:
        u = c.execute("SELECT id, tester_no, channel, chat_ref FROM users WHERE id=?", (uid,)).fetchone()
        return bool(u) and self.available(u)

    # ---- switch
    def turn_on(self, uid: str, now: datetime | None = None) -> bool:
        now = now or now_utc()
        with db.tx(self.s.db_path) as c:
            if not self.available_for(c, uid):
                return False
            c.execute("UPDATE users SET overlay_optin=1, last_overlay_at=? WHERE id=?", (iso(now), uid))
        log.info("overlay on user=%s", uid)
        return True

    def turn_off(self, uid: str) -> None:
        """Switch off: hidden everywhere and nothing new is taken, but every row stays for the next switch-on.
        Works with the flag off too (switching off must always work). Every reader of these rows must check overlay_optin."""
        with db.tx(self.s.db_path) as c:
            c.execute("UPDATE users SET overlay_optin=0, sports_optin=0 WHERE id=?", (uid,))
        log.info("overlay off user=%s", uid)

    def delete_data(self, uid: str) -> None:
        """DELETE /v1/overlay/data: the runner asked for it by name. Every app's overlay rows and the imported WHOOP history go, and
        it is switched off, so no app sends them again. Works with the overlay or the flag already off."""
        with db.tx(self.s.db_path) as c:
            self.delete_rows(c, uid)
            c.execute("UPDATE users SET overlay_optin=0, sports_optin=0 WHERE id=?", (uid,))
        db.checkpoint_truncate(self.s.db_path)   # health values must not linger in the WAL
        log.info("overlay data deleted user=%s", uid)

    @staticmethod
    def delete_rows(c, uid: str) -> None:
        for t in OVERLAY_TABLES:
            c.execute(f"DELETE FROM {t} WHERE user_id=?", (uid,))

    # ---- habits
    @staticmethod
    def upsert_habit(c, uid: str, day: date, row: str, value: str | None, edited_at: datetime, source: str,
                     op_id: str | None, now: datetime) -> str:
        """One row, last-write-wins on edited_at (B7). -> applied | stale. An op_id already applied answers "applied" and writes
        nothing (a replay after a newer edit with the same edited_at must not overwrite it). An equal edited_at otherwise: the
        later arrival wins (a new seq). Value None writes the 'cleared' tombstone."""
        stored = CLEARED if value is None else value
        if op_id is not None and c.execute("SELECT 1 FROM habit_ops WHERE user_id=? AND op_id=?", (uid, op_id)).fetchone():
            return "applied"
        cur = c.execute("SELECT edited_at, op_id FROM daily_habits WHERE user_id=? AND day=? AND row=?",
                        (uid, day.isoformat(), row)).fetchone()
        at = iso(edited_at)
        if cur is not None and cur["edited_at"] > at:
            return "stale"
        seq = c.execute("SELECT COALESCE(MAX(seq), 0) + 1 FROM daily_habits WHERE user_id=?", (uid,)).fetchone()[0]
        c.execute("INSERT INTO daily_habits (user_id, day, row, value, edited_at, source, op_id, seq) VALUES (?,?,?,?,?,?,?,?) "
                  "ON CONFLICT(user_id, day, row) DO UPDATE SET value=excluded.value, edited_at=excluded.edited_at, "
                  "source=excluded.source, op_id=excluded.op_id, seq=excluded.seq WHERE excluded.edited_at >= daily_habits.edited_at",
                  (uid, day.isoformat(), row, stored, at, source, op_id, seq))
        if op_id is not None:
            c.execute("INSERT OR IGNORE INTO habit_ops (user_id, op_id, day, row, applied_at) VALUES (?,?,?,?,?)",
                      (uid, op_id, day.isoformat(), row, iso(now)))
        c.execute("UPDATE users SET last_overlay_at=? WHERE id=?", (iso(now), uid))
        return "applied"

    def apply_edits(self, uid: str, edits: list[HabitEdit], source: str, now: datetime | None = None) -> dict | None:
        """POST /v1/overlay/habits. None = gate miss (404)."""
        now = now or now_utc()
        results: list[dict] = []
        with db.tx(self.s.db_path) as c:
            if self.gate(c, uid) is not None:
                return None
            zone_id = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()["zone_id"]
            today = local_today(zone_id, now)
            window = set(editable_days(today))
            for e in edits:
                if e.day not in window:
                    results.append({"op_id": e.op_id, "status": "rejected", "reason": "day"})
                    continue
                if e.value is not None and e.value not in ROW_VALUES[e.row]:
                    results.append({"op_id": e.op_id, "status": "rejected", "reason": "value"})
                    continue
                st = self.upsert_habit(c, uid, e.day, e.row, e.value, clamp_edited_at(e.edited_at.astimezone(now.tzinfo), now),
                                       source, e.op_id, now)
                results.append({"op_id": e.op_id, "status": st})
            touched_days = [e.day for e, r in zip(edits, results) if r["status"] == "applied" and e.row in ("food", "alcohol")]
            if touched_days:
                hs.recompute_from(c, uid, min(touched_days), now, zone_id)
            habits = self._habits(c, uid, today)
        n = {k: sum(1 for r in results if r["status"] == k) for k in ("applied", "stale", "rejected")}
        log.info("overlay habits user=%s applied=%s stale=%s rejected=%s", uid, n["applied"], n["stale"], n["rejected"])
        return {"results": results, "habits": habits}

    def apply_v2_edits(self, uid: str, edits: list[HabitV2Edit], source: str, now: datetime | None = None) -> dict | None:
        """Shared validator & writer for POST /v1/overlay/habits/v2, /api/habits/log, and /internal/deck/habits."""
        now = now or now_utc()
        results: list[dict] = []
        with db.tx(self.s.db_path) as c:
            if self.gate(c, uid) is not None:
                return None
            zone_id = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()["zone_id"]
            h_today = hs.habit_today(zone_id, now)
            window = set(hs.editable_days_v2(h_today))
            touched: list[date] = []
            for e in edits:
                if e.day not in window:
                    results.append({"op_id": e.op_id, "status": "rejected", "reason": "day"})
                    continue
                if e.value is not None and e.value not in hs.PILLAR_VALUES[e.pillar]:
                    results.append({"op_id": e.op_id, "status": "rejected", "reason": "value"})
                    continue
                st = hs.upsert_entry(
                    c, uid, e.day, e.pillar, e.value,
                    clamp_edited_at(e.edited_at.astimezone(now.tzinfo), now),
                    source, e.op_id, now,
                )
                results.append({"op_id": e.op_id, "status": st})
                if st == "applied":
                    touched.append(e.day)
            if touched:
                hs.recompute_from(c, uid, min(touched), now, zone_id)
            snap = hs.build_snapshot_c(c, uid, now, history_days=30)
        n = {k: sum(1 for r in results if r["status"] == k) for k in ("applied", "stale", "rejected")}
        log.info("overlay habits_v2 user=%s source=%s applied=%s stale=%s rejected=%s",
                 uid, source, n["applied"], n["stale"], n["rejected"])
        return {"results": results, "habit_score": snap}

    def apply_habit_log(self, uid: str, body: HabitLogIn, source: str, now: datetime | None = None) -> dict | None:
        """Apply a tap, clean_day preset, reset, or batch edits through the shared validator."""
        now = now or now_utc()
        if body.edits is not None:
            return self.apply_v2_edits(uid, body.edits, source, now=now)

        with db.ro(self.s.db_path) as c:
            if self.gate(c, uid) is not None:
                return None
            zone_id = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()["zone_id"]
        target_day = body.day or hs.habit_today(zone_id, now)
        ts = body.edited_at or now
        base_op = body.op_id

        if body.action == "clean_day":
            pairs = (("alcohol", "none"), ("nutrition", "clean"), ("sugar", "none"))
            edits = [
                HabitV2Edit(
                    op_id=_part_op(base_op, p) if base_op else f"clean-{target_day.isoformat()}-{p}-{int(now.timestamp()*1000)}",
                    day=target_day, pillar=p, value=v, edited_at=ts,
                )
                for p, v in pairs
            ]
            return self.apply_v2_edits(uid, edits, source, now=now)

        if body.action == "reset":
            # B3: RESET clears all 5 habit_entries pillars AND projects clears into daily_habits (food, alcohol).
            edits = [
                HabitV2Edit(
                    op_id=_part_op(base_op, p) if base_op else f"reset-{target_day.isoformat()}-{p}-{int(now.timestamp()*1000)}",
                    day=target_day, pillar=p, value=None, edited_at=ts,
                )
                for p in hs.PILLARS
            ]
            return self.apply_v2_edits(uid, edits, source, now=now)

        assert body.pillar is not None
        edit = HabitV2Edit(
            op_id=base_op or f"tap-{target_day.isoformat()}-{body.pillar}-{int(now.timestamp()*1000)}",
            day=target_day, pillar=body.pillar, value=body.value, edited_at=ts,
        )
        return self.apply_v2_edits(uid, [edit], source, now=now)

    def get_habits_today(self, uid: str, now: datetime | None = None) -> dict | None:
        """GET /api/habits/today & /v1/overlay/habits/today."""
        now = now or now_utc()
        with db.ro(self.s.db_path) as c:
            if self.gate(c, uid) is not None:
                return None
        return hs.read_snapshot(self.s.db_path, uid, now, history_days=30)

    def get_habits_history(self, uid: str, days: int = 30, now: datetime | None = None) -> dict | None:
        """GET /api/habits/history?days=30 & /v1/overlay/habits/history?days=30."""
        now = now or now_utc()
        with db.ro(self.s.db_path) as c:
            if self.gate(c, uid) is not None:
                return None
        snap = hs.read_snapshot(self.s.db_path, uid, now, history_days=days)
        if snap is None:
            return None
        n = max(1, min(hs.HISTORY_MAX_DAYS, int(days)))
        return {
            "v": 1,
            "formula_v": hs.FORMULA_V,
            "today_day": snap["today_day"],
            "days": n,
            "avg_7d": snap["avg_7d"],
            "avg_7d_n": snap["avg_7d_n"],
            "avg_30d": snap["avg_30d"],
            "avg_30d_n": snap["avg_30d_n"],
            "green_streak": snap["green_streak"],
            "items": snap["history"][-n:],
        }

    def get_deck_habits(self, uid: str, now: datetime | None = None) -> dict | None:
        """GET /internal/deck/habits (enforces overlay gate)."""
        now = now or now_utc()
        with db.ro(self.s.db_path) as c:
            if self.gate(c, uid) is not None:
                return None
        return hs.read_deck_habits(self.s.db_path, uid, now)

    @staticmethod
    def _habits(c, uid: str, today: date) -> list[dict]:
        lo = (today - timedelta(days=HABIT_DAYS - 1)).isoformat()
        return [{"day": r["day"], "row": r["row"], "value": None if r["value"] == CLEARED else r["value"],
                 "edited_at": r["edited_at"], "source": r["source"]}
                for r in c.execute("SELECT day, row, value, edited_at, source FROM daily_habits WHERE user_id=? AND day>=? AND day<=? "
                                   "ORDER BY day, CASE row WHEN 'food' THEN 0 WHEN 'sleep' THEN 1 ELSE 2 END",
                                   (uid, lo, today.isoformat()))]

    @staticmethod
    def day_rows(c, uid: str, day: date) -> dict[str, str]:
        """The answered rows of one day (cleared = unknown, left out)."""
        return {r["row"]: r["value"] for r in c.execute(
            "SELECT row, value FROM daily_habits WHERE user_id=? AND day=? AND value<>?", (uid, day.isoformat(), CLEARED))}

    # ---- week
    def put_week_plan(self, uid: str, body: WeekPlanIn, app: str = "run", now: datetime | None = None) -> int | None:
        """PUT /v1/overlay/week-plan. `app` is the token's app (never a request field): the call replaces only that app's
        app_plan rows, stores ids as '<app>:<id>' and stamps filled_by with the app (S5, B4)."""
        now = now or now_utc()
        with db.tx(self.s.db_path) as c:
            if self.gate(c, uid) is not None:
                return None
            c.execute("DELETE FROM week_slots WHERE user_id=? AND source='app_plan' AND owner_app=?", (uid, app))
            for s in body.slots:
                c.execute("INSERT INTO week_slots (user_id, slot_id, week_monday, date, kind, title, size, state, source, filled_by, "
                          "updated_at, owner_app, effort) VALUES (?,?,?,?,?,?,?,?,'app_plan',?,?,?,?) "
                          "ON CONFLICT(user_id, slot_id) DO UPDATE SET "
                          "week_monday=excluded.week_monday, date=excluded.date, kind=excluded.kind, title=excluded.title, "
                          "size=excluded.size, state=excluded.state, source=excluded.source, filled_by=excluded.filled_by, "
                          "updated_at=excluded.updated_at, owner_app=excluded.owner_app, effort=excluded.effort",
                          (uid, f"{app}:{s.slot_id}", monday_of(s.date).isoformat(), s.date.isoformat(), s.kind, s.title, s.size,
                           s.state, app, iso(now), app, s.effort))
            c.execute("UPDATE users SET last_overlay_at=? WHERE id=?", (iso(now), uid))
        log.info("overlay week plan user=%s app=%s slots=%s", uid, app, len(body.slots))
        return len(body.slots)

    @staticmethod
    def _first_scored_day(c, uid: str, app: str, zone_id: str | None) -> date | None:
        """The first habit day whose score uses a row that `delete_app_rows` removes for this app, or None."""
        days = []
        start = c.execute("SELECT MIN(start_utc) AS s FROM overlay_activities WHERE user_id=? AND owner_app=? AND deleted_at IS NULL",
                          (uid, app)).fetchone()["s"]
        if start:
            days.append(hs.habit_today(zone_id, parse_iso(start)))
        strain = c.execute("SELECT MIN(day) AS d FROM overlay_vitals WHERE user_id=? AND owner_app=? AND metric='strain'",
                           (uid, app)).fetchone()["d"]
        if strain:
            days.append(date.fromisoformat(strain))
        if app == "health":
            night = c.execute("SELECT MIN(day) AS d FROM overlay_measured WHERE user_id=?", (uid,)).fetchone()["d"]
            if night:
                days.append(date.fromisoformat(night))
        return min(days, default=None)

    def delete_app_rows(self, uid: str, app: str, token_hash: str | None = None) -> dict:
        """DELETE /v1/overlay/app: only this app's overlay-owned rows (its week slots; for Gym its workout summaries and sessions; for the
        hub its measured values, activities and fixed slots, with `measured`, `activities`, `fixed_slots` counts in the reply).
        Never the other app's slots, habits, the profile or the opt-in. Works with the flag off (switching off must never fail).
        The hub unlinks on this call, so its token is revoked in the same transaction (see Service.revoke_device)."""
        with db.tx(self.s.db_path) as c:
            u = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()
            first = self._first_scored_day(c, uid, app, u["zone_id"]) if u else None
            n = c.execute("DELETE FROM week_slots WHERE user_id=? AND owner_app=?", (uid, app)).rowcount
            w = 0
            if app == "gym" and c.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='workout_summaries'").fetchone():
                w = c.execute("DELETE FROM workout_summaries WHERE user_id=?", (uid,)).rowcount
            hub = {}
            if app == "gym":
                hub = {"gym_sessions": c.execute("DELETE FROM overlay_activities WHERE user_id=? AND owner_app='gym'", (uid,)).rowcount}
            if app in ("gym", "health"):
                self.svc.coach_week.forget(c, uid, now_utc())   # its reasons may name what this app sent
            if app == "health":
                hub = {key: c.execute(f"DELETE FROM {table} WHERE user_id=?"
                                      + (" AND owner_app='health'" if table == "overlay_activities" else ""), (uid,)).rowcount
                       for key, table in HUB_TABLES}
                if token_hash:
                    c.execute("UPDATE devices SET token_hash=? WHERE token_hash=?", (f"off:{token_hash}", token_hash))
            vitals_n = c.execute("DELETE FROM overlay_vitals WHERE user_id=? AND owner_app=?", (uid, app)).rowcount
            if vitals_n > 0:
                hub["vitals"] = vitals_n
            if first is not None:   # switched off too: the scores are kept, so they must follow
                hs.recompute_from(c, uid, first, now_utc(), u["zone_id"])
        for key in ("gym_sessions", "slots_missed"):   # with the switch off the reply is what it was before they existed
            if not self.s.coach_sports and not hub.get(key):
                hub.pop(key, None)
        db.checkpoint_truncate(self.s.db_path)   # health values must not linger in the WAL
        log.info("overlay app delete user=%s app=%s slots=%s summaries=%s", uid, app, n, w)
        return {"status": "ok", "app": app, "slots": n, "workout_summaries": w, **hub}

    @staticmethod
    def _slots(c, uid: str, monday: date, app: str, others: bool) -> list[dict]:
        """The week's stored slots. Default: this app's rows (own prefix stripped) plus owner-less rows. `others`: every app's
        rows, foreign ones with their stored '<app>:' id, and an owner_app on each."""
        out = []
        for r in c.execute("SELECT slot_id, date, kind, title, size, state, source, owner_app, effort FROM week_slots "
                           "WHERE user_id=? AND week_monday=? ORDER BY date, slot_id", (uid, monday.isoformat())):
            own = r["owner_app"] == app
            if not own and r["owner_app"] is not None and not others:
                continue
            d = {"slot_id": r["slot_id"][len(app) + 1:] if own and r["slot_id"].startswith(app + ":") else r["slot_id"],
                 "date": r["date"], "kind": r["kind"], "title": r["title"], "size": r["size"], "state": r["state"],
                 "source": r["source"]}
            if r["effort"] is not None:
                d["effort"] = r["effort"]
            if others:
                d["owner_app"] = r["owner_app"]
            out.append(d)
        return out

    @staticmethod
    def _has_own(c, uid: str, monday: date, app: str) -> bool:
        """`source` is app_plan only for a week the CALLING app planned: another app's rows never decide it."""
        return c.execute("SELECT 1 FROM week_slots WHERE user_id=? AND week_monday=? AND owner_app=?",
                         (uid, monday.isoformat(), app)).fetchone() is not None

    def _week(self, c, uid: str, zone_id: str, today: date, now: datetime, app: str = "run", others: bool = False) -> dict:
        monday = monday_of(today)
        rows = self._slots(c, uid, monday, app, others)
        fixed = act.fixed_week(c, uid, monday)   # merged at read time; they never change `source` (B4)
        if self._has_own(c, uid, monday, app):
            return {"monday": monday.isoformat(), "source": "app_plan",
                    "slots": sorted([*rows, *fixed], key=lambda s: s["date"])}
        # no plan of the caller's own: its default week, beside whatever other rows it may see and the fixed slots
        hist = [dict(r) for r in c.execute("SELECT * FROM runs WHERE user_id=? ORDER BY start_utc DESC LIMIT 80", (uid,))]
        mem = {r["key"]: r["value"] for r in c.execute("SELECT key, value FROM memory WHERE user_id=?", (uid,))}
        # the default week is only the sessions still to come: the runs already done this week are its done slots
        # a day another app's run slot already covers (`with=others`) gets no second dot
        planned_run_days = {s["date"] for s in rows if s["kind"] == "run"}
        slots = [s for s in _done_run_slots(hist, zone_id, monday, today) if s["date"] not in planned_run_days]
        done_days = {s["date"] for s in slots}
        for x in dw.build_week(hist, memory=mem, zone_id=zone_id, today=today, now=now,
                               **self.svc.coach_week.around(c, uid, zone_id, today)):
            if x.day > monday + timedelta(days=6):
                break
            if x.day.isoformat() in done_days:
                continue
            slots.append({"slot_id": f"d{x.day:%Y%m%d}", "date": x.day.isoformat(), "kind": "run",
                          "title": x.name or cc.WORD.get(x.type, "Run"), "size": f"{dw._km(x.distance_m)} km",
                          "state": "planned", "source": "default"})
        return {"monday": monday.isoformat(), "source": "default",
                "slots": sorted([*rows, *slots, *fixed], key=lambda s: s["date"])}

    def _next_week(self, c, uid: str, today: date, app: str, others: bool) -> dict:
        monday = monday_of(today) + timedelta(days=7)
        rows = self._slots(c, uid, monday, app, others)
        return {"monday": monday.isoformat(), "source": "app_plan" if self._has_own(c, uid, monday, app) else "none",
                "slots": sorted([*rows, *act.fixed_week(c, uid, monday)], key=lambda s: s["date"])}

    # ---- profile
    def put_profile(self, uid: str, body: ProfileIn, now: datetime | None = None) -> bool:
        now = now or now_utc()
        sent = body.model_fields_set
        wipe_wal = False
        with db.tx(self.s.db_path) as c:
            if self.gate(c, uid) is not None:
                return False
            prev = c.execute("SELECT birth_year, sex, vo2, vo2_as_of FROM overlay_profile WHERE user_id=?", (uid,)).fetchone()
            was_complete = bool(prev and prev["birth_year"] is not None and prev["sex"] is not None)
            c.execute("INSERT OR IGNORE INTO overlay_profile (user_id, updated_at) VALUES (?,?)", (uid, iso(now)))
            if "birth_year" in sent:
                c.execute("UPDATE overlay_profile SET birth_year=? WHERE user_id=?", (body.birth_year, uid))
            if "sex" in sent:
                c.execute("UPDATE overlay_profile SET sex=? WHERE user_id=?", (body.sex, uid))
            vo2_updated = False
            if "vo2" in sent:
                v = body.vo2
                as_of = v.as_of.isoformat() if v else None
                # Last write wins by as_of: an older figure never replaces a newer one. null still deletes.
                vo2_updated = c.execute(
                    "UPDATE overlay_profile SET vo2=?, vo2_method=?, vo2_as_of=? WHERE user_id=? "
                    "AND (? IS NULL OR vo2_as_of IS NULL OR vo2_as_of <= ?)",
                    (float(v.value) if v else None, v.method if v else None, as_of, uid, as_of, as_of),
                ).rowcount > 0
            c.execute("UPDATE overlay_profile SET updated_at=? WHERE user_id=?", (iso(now), uid))
            c.execute("UPDATE users SET last_overlay_at=? WHERE id=?", (iso(now), uid))
            p = c.execute("SELECT birth_year, sex, vo2, vo2_as_of FROM overlay_profile WHERE user_id=?", (uid,)).fetchone()
            if p["birth_year"] is None or p["sex"] is None:
                # Health Age off (or the referent gone): the stored numbers carry chrono_age, so they go too (decision B2).
                del_ha = c.execute("DELETE FROM health_age_daily WHERE user_id=?", (uid,)).rowcount
                del_vo2 = c.execute("DELETE FROM overlay_vitals WHERE user_id=? AND metric='vo2'", (uid,)).rowcount
                if del_ha or del_vo2:
                    wipe_wal = True
            elif "vo2" in sent and body.vo2 is None:
                # Only the reading it clears. Run sends null ahead of a value it has no record of (relink, reinstall, or an older
                # app switched off and on again), and that must not take the kept history with it.
                if c.execute("DELETE FROM overlay_vitals WHERE user_id=? AND metric='vo2' AND day=?",
                             (uid, prev["vo2_as_of"] if prev else None)).rowcount:
                    wipe_wal = True
            elif self.s.deck_fitness and p["vo2"] is not None and p["vo2_as_of"] is not None:
                vo2_changed = (prev is None or prev["vo2"] != p["vo2"] or prev["vo2_as_of"] != p["vo2_as_of"]
                               or not was_complete)
                if vo2_changed and (vo2_updated or not was_complete):
                    c.execute(
                        "INSERT INTO overlay_vitals (user_id, day, metric, owner_app, value, low, high, computed_at) "
                        "VALUES (?, ?, 'vo2', 'server', ?, NULL, NULL, ?) "
                        "ON CONFLICT(user_id, day, metric) DO UPDATE SET value=excluded.value, computed_at=excluded.computed_at",
                        (uid, p["vo2_as_of"], float(p["vo2"]), iso(now)),
                    )
        if wipe_wal:
            db.checkpoint_truncate(self.s.db_path)
        log.info("overlay profile user=%s keys=%s", uid, len(sent))
        return True

    # ---- measured (B3)
    def put_measured(self, uid: str, body: MeasuredIn, now: datetime | None = None) -> dict | None:
        """POST /v1/overlay/measured. One row per (day, source). Only the keys sent are written (null clears), so the steps of a
        day cannot wipe that morning's night. Last write wins on the device's computed_at, kept per group (night | steps).
        None = gate miss. Never touches last_overlay_at (an automatic upload must not stop the idle purge, B7) and never logs a
        value."""
        now = now or now_utc()
        sent = body.model_fields_set
        with db.tx(self.s.db_path) as c:
            if self.gate(c, uid) is not None:
                return None
            zone_id = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()["zone_id"]
            today = local_today(zone_id, now)
            if not today - timedelta(days=BACKFILL_DAYS) <= body.day <= today:
                return {"status": "rejected", "reason": "day"}
            at = iso(min(body.computed_at.astimezone(now.tzinfo), now + EDIT_FUTURE_CLAMP))
            key = (uid, body.day.isoformat(), body.source)
            c.execute("INSERT OR IGNORE INTO overlay_measured (user_id, day, source) VALUES (?,?,?)", key)
            cur = c.execute("SELECT night_at, steps_at FROM overlay_measured WHERE user_id=? AND day=? AND source=?", key).fetchone()
            stale = wrote = False
            for stamp, fields in MEASURED_GROUPS:
                keys = [k for k in fields if k in sent]
                if not keys:
                    continue
                if cur[stamp] is not None and cur[stamp] > at:
                    stale = True
                    continue
                sets = ", ".join(f"{k}=?" for k in (*keys, stamp))
                c.execute(f"UPDATE overlay_measured SET {sets} WHERE user_id=? AND day=? AND source=?",
                          (*(getattr(body, k) for k in keys), at, *key))
                wrote = True
            if wrote:
                hs.recompute_from(c, uid, body.day, now, zone_id)
            status = "stale" if stale and not wrote else "applied"
        log.info("overlay measured user=%s status=%s", uid, status)
        return {"status": status}

    # ---- the daily Progress score (fitness-score-link plan)
    def put_progress(self, uid: str, body: ProgressIn, now: datetime | None = None) -> dict | None:
        """PUT /v1/overlay/progress. One row per (runner, day); last write wins on the device's computed_at (clamped to now + 2
        min), an equal one goes to the later arrival, so a later null for today replaces a number. A day outside [M-35, M] in
        the runner's zone is rejected. None = gate miss. Never touches last_overlay_at (an automatic upload must not stop the
        idle purge, B7) and never logs the score."""
        now = now or now_utc()
        with db.tx(self.s.db_path) as c:
            if self.gate(c, uid) is not None:
                return None
            zone_id = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()["zone_id"]
            today = local_today(zone_id, now)
            if not today - timedelta(days=BACKFILL_DAYS) <= body.day <= today:
                status = "rejected"
            else:
                at = iso(min(body.computed_at.astimezone(now.tzinfo), now + EDIT_FUTURE_CLAMP))
                n = c.execute("INSERT INTO overlay_progress (user_id, day, score, parts, parts_of, formula_v, computed_at) "
                              "VALUES (?,?,?,?,?,?,?) ON CONFLICT(user_id, day) DO UPDATE SET score=excluded.score, "
                              "parts=excluded.parts, parts_of=excluded.parts_of, formula_v=excluded.formula_v, "
                              "computed_at=excluded.computed_at WHERE excluded.computed_at >= overlay_progress.computed_at",
                              (uid, body.day.isoformat(), body.score, body.parts, body.of, body.formula_v, at)).rowcount
                status = "applied" if n else "stale"
        log.info("overlay progress user=%s status=%s", uid, status)
        return {"status": status, "reason": "day"} if status == "rejected" else {"status": status}

    @staticmethod
    def _progress(c, uid: str, today: date) -> dict | None:
        """`progress` in GET /v1/overlay: today's row only (the runner's local day), else null; never an older day's score.
        `delta` only against the row for exactly today - 7 with a number, the same formula_v and the same parts and of."""
        rows = {r["day"]: r for r in c.execute(
            "SELECT day, score, parts, parts_of, formula_v, computed_at FROM overlay_progress WHERE user_id=? AND day IN (?,?)",
            (uid, today.isoformat(), (today - timedelta(days=7)).isoformat()))}
        r = rows.get(today.isoformat())
        if r is None:
            return None
        w = rows.get((today - timedelta(days=7)).isoformat())
        same = (w is not None and r["score"] is not None and w["score"] is not None
                and (w["formula_v"], w["parts"], w["parts_of"]) == (r["formula_v"], r["parts"], r["parts_of"]))
        return {"day": r["day"], "score": r["score"], "parts": r["parts"], "of": r["parts_of"], "computed_at": r["computed_at"],
                "delta": r["score"] - w["score"] if same else None}

    # ---- deck fitness vitals & gym bests (deck-fitness contract v1)
    def put_vitals(self, uid: str, items: list[VitalItemIn], app: str, now: datetime | None = None) -> dict | None:
        """POST /v1/overlay/vitals (health) and POST /v1/gym/bests (gym). Last write wins per (day, metric) on computed_at
        clamped to now + 2 min; equal = later arrival wins. value: null stores a tombstone keeping computed_at.
        Never touches last_overlay_at and never logs a value."""
        if not self.s.deck_fitness:
            return None
        now = now or now_utc()
        applied = stale = rejected = 0
        strain_days: list[date] = []
        with db.tx(self.s.db_path) as c:
            if self.gate(c, uid) is not None:
                return None
            zone_id = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()["zone_id"]
            today = local_today(zone_id, now)
            oldest = today - timedelta(days=df.VITALS_WINDOW_DAYS)
            for item in items:
                if not (oldest <= item.day <= today):
                    rejected += 1
                    continue
                at = iso(min(item.computed_at.astimezone(now.tzinfo), now + EDIT_FUTURE_CLAMP))
                val = None if item.value is None else float(item.value)
                low = None if item.low is None else float(item.low)
                high = None if item.high is None else float(item.high)
                n = c.execute(
                    "INSERT INTO overlay_vitals (user_id, day, metric, owner_app, value, low, high, computed_at) "
                    "VALUES (?,?,?,?,?,?,?,?) ON CONFLICT(user_id, day, metric) DO UPDATE SET "
                    "owner_app=excluded.owner_app, value=excluded.value, low=excluded.low, high=excluded.high, "
                    "computed_at=excluded.computed_at WHERE excluded.computed_at >= overlay_vitals.computed_at",
                    (uid, item.day.isoformat(), item.metric, app, val, low, high, at),
                ).rowcount
                if n:
                    applied += 1
                    if item.metric == "strain":
                        strain_days.append(item.day)
                else:
                    stale += 1
            if strain_days:
                hs.recompute_from(c, uid, min(strain_days), now, zone_id)
        log.info("overlay vitals user=%s app=%s applied=%s stale=%s rejected=%s", uid, app, applied, stale, rejected)
        return {"status": "ok", "applied": applied, "stale": stale, "rejected": rejected}

    def delete_vitals(self, uid: str, app: str) -> dict:
        """DELETE /v1/overlay/vitals (health) and DELETE /v1/gym/bests (gym): remove all this app's metrics.
        Works with the switch off and with the overlay off."""
        with db.tx(self.s.db_path) as c:
            first = c.execute("SELECT MIN(day) AS d FROM overlay_vitals WHERE user_id=? AND owner_app=? AND metric='strain'",
                              (uid, app)).fetchone()["d"]
            removed = c.execute("DELETE FROM overlay_vitals WHERE user_id=? AND owner_app=?", (uid, app)).rowcount
            if first is not None:
                u = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()
                if u:   # switched off too: the scores are kept, so they must follow
                    now = now_utc()
                    hs.recompute_from(c, uid, date.fromisoformat(first), now, u["zone_id"])
        db.checkpoint_truncate(self.s.db_path)
        log.info("overlay vitals delete user=%s app=%s removed=%s", uid, app, removed)
        return {"status": "ok", "removed": removed}

    # ---- activities and fixed slots (B4, B5, B6). None = gate miss (404). Like measured values, none of these touch
    # last_overlay_at or log a value.
    def put_activity(self, uid: str, body: ActivityIn, now: datetime | None = None) -> dict | None:
        now = now or now_utc()
        with db.tx(self.s.db_path) as c:
            if self.gate(c, uid) is not None:
                return None
            known = c.execute("SELECT deleted_at, owner_app FROM overlay_activities WHERE user_id=? AND op_id=?", (uid, body.op_id)).fetchone()
            if known is not None and known["owner_app"] != "health":
                return {"status": "rejected", "reason": "op_id"}
            if known is not None:
                return {"status": "deleted" if known["deleted_at"] else "applied"}
            zone_id = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()["zone_id"]
            oldest = local_today(zone_id, now) - timedelta(days=BACKFILL_DAYS)
            if body.end > now + EDIT_FUTURE_CLAMP or local_today(zone_id, body.start) < oldest:
                return {"status": "rejected", "reason": "time"}
            if not self.s.coach_sports and body.kind in NEW_KINDS:
                return {"status": "rejected", "reason": "kind"}
            rate = body.kind
            if body.slot_id is not None:
                _, sid, day = body.slot_id.split("-")
                slot = c.execute("SELECT weekday, is_match FROM overlay_fixed_slots WHERE user_id=? AND slot_id=?",
                                 (uid, f"fx-{sid}")).fetchone()
                started = local_today(zone_id, body.start)   # the local day the activity began
                if slot is None or f"{started:%Y%m%d}" != day or started.weekday() != slot["weekday"]:
                    return {"status": "rejected", "reason": "slot"}
                if c.execute("SELECT 1 FROM overlay_activities WHERE user_id=? AND slot_id=? AND deleted_at IS NULL",
                             (uid, body.slot_id)).fetchone():
                    return {"status": "rejected", "reason": "slot"}   # one live confirm per slot; delete it to confirm again
                if slot["is_match"] and body.kind == "hockey":
                    rate = "hockey_match"
            strain = (float(body.strain) if body.strain is not None
                      else act.estimate_strain(rate, (body.end - body.start).total_seconds()))
            hard, legs = (body.hard, body.legs) if self.s.coach_sports else (None, None)
            c.execute("INSERT INTO overlay_activities (user_id, op_id, start_utc, end_utc, kind, source, avg_hr, strain, "
                      "estimated, slot_id, created_at, hard, legs) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)",
                      (uid, body.op_id, iso(body.start), iso(body.end), body.kind, body.source, body.avg_hr, strain,
                       int(body.estimated or body.strain is None), body.slot_id, iso(now), hard, legs))
            if body.slot_id is not None:   # it did happen after all
                c.execute("DELETE FROM overlay_slot_missed WHERE user_id=? AND slot_id=?", (uid, body.slot_id))
            hs.recompute_from(c, uid, hs.habit_today(zone_id, body.start), now, zone_id)
        log.info("overlay activity user=%s stored", uid)
        self.svc.coach_week.refresh(uid, now)
        return {"status": "applied"}

    def delete_activity(self, uid: str, op_id: str, now: datetime | None = None, app: str = "health") -> dict | None:
        """A tombstone, also for an op_id not seen yet (its POST may still be queued). Another app's row is left alone."""
        now = now or now_utc()
        with db.tx(self.s.db_path) as c:
            prev = c.execute("SELECT start_utc FROM overlay_activities WHERE user_id=? AND op_id=? AND owner_app=?",
                             (uid, op_id, app)).fetchone()
            # A row that is held can always be deleted, whatever is off: a 404 tells the phone the server does not hold it.
            if not prev and self.gate(c, uid) is not None:
                return None
            c.execute("INSERT INTO overlay_activities (user_id, op_id, deleted_at, created_at, owner_app) VALUES (?,?,?,?,?) "
                      "ON CONFLICT(user_id, op_id) DO UPDATE SET start_utc=NULL, end_utc=NULL, kind=NULL, source=NULL, "
                      "avg_hr=NULL, strain=NULL, estimated=NULL, slot_id=NULL, hard=NULL, legs=NULL, "
                      "deleted_at=COALESCE(deleted_at, excluded.deleted_at) WHERE owner_app=excluded.owner_app",
                      (uid, op_id, iso(now), iso(now), app))
            if prev and prev["start_utc"]:
                zone_id = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()["zone_id"]
                hs.recompute_from(c, uid, hs.habit_today(zone_id, parse_iso(prev["start_utc"])), now, zone_id)
        log.info("overlay activity user=%s app=%s deleted", uid, app)
        self.svc.coach_week.refresh(uid, now)
        return {"status": "deleted"}

    def put_gym_session(self, uid: str, op_id: str, body: GymSessionIn, now: datetime | None = None) -> dict | None:
        """PUT /v1/gym/session/{op_id}. Sent again after an edit it replaces the row; a deleted one stays deleted."""
        now = now or now_utc()
        with db.tx(self.s.db_path) as c:
            if self.gate(c, uid) is not None or not self.s.coach_sports:
                return None
            known = c.execute("SELECT deleted_at, owner_app, start_utc FROM overlay_activities WHERE user_id=? AND op_id=?", (uid, op_id)).fetchone()
            if known is not None and known["owner_app"] != "gym":
                return {"status": "rejected", "reason": "op_id"}
            if known is not None and known["deleted_at"]:
                return {"status": "deleted"}
            zone_id = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()["zone_id"]
            oldest = local_today(zone_id, now) - timedelta(days=BACKFILL_DAYS)
            if body.end > now + EDIT_FUTURE_CLAMP or local_today(zone_id, body.start) < oldest:
                return {"status": "rejected", "reason": "time"}
            c.execute("INSERT INTO overlay_activities (user_id, op_id, start_utc, end_utc, kind, source, strain, estimated, created_at, "
                      "hard, legs, owner_app) VALUES (?,?,?,?,'gym','gym',?,1,?,?,?,'gym') ON CONFLICT(user_id, op_id) DO UPDATE SET "
                      "start_utc=excluded.start_utc, end_utc=excluded.end_utc, strain=excluded.strain, hard=excluded.hard, "
                      "legs=excluded.legs",
                      (uid, op_id, iso(body.start), iso(body.end),
                       act.estimate_strain("gym", (body.end - body.start).total_seconds()), iso(now), body.hard, body.legs))
            starts = [body.start] + ([parse_iso(known["start_utc"])] if known is not None else [])   # an edit can move it to a later day
            hs.recompute_from(c, uid, min(hs.habit_today(zone_id, t) for t in starts), now, zone_id)
        log.info("overlay gym session user=%s stored", uid)
        self.svc.coach_week.refresh(uid, now)
        return {"status": "applied"}

    def put_slot_missed(self, uid: str, body: SlotMissedIn, now: datetime | None = None) -> dict | None:
        """The answer to "Did you play?" for one date of a fixed slot. A confirmed one is not marked missed."""
        now = now or now_utc()
        with db.tx(self.s.db_path) as c:
            if self.gate(c, uid) is not None:
                return None
            if not self.s.coach_sports:   # not a 404: the hub reads that as "overlay off" and drops everything it has queued
                return {"status": "rejected", "reason": "off"}
            _, sid, day = body.slot_id.split("-")
            today = local_today(c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()["zone_id"], now)
            slot = c.execute("SELECT weekday FROM overlay_fixed_slots WHERE user_id=? AND slot_id=?", (uid, f"fx-{sid}")).fetchone()
            try:
                d = date(int(day[:4]), int(day[4:6]), int(day[6:]))
            except ValueError:
                return {"status": "rejected", "reason": "slot"}
            if slot is None or slot["weekday"] != d.weekday():
                return {"status": "rejected", "reason": "slot"}
            if not today - timedelta(days=BACKFILL_DAYS) <= d <= today + timedelta(days=MISSED_AHEAD_DAYS):
                return {"status": "rejected", "reason": "time"}
            c.execute("DELETE FROM overlay_slot_missed WHERE user_id=? AND (slot_id=? OR created_at<?)",
                      (uid, body.slot_id, iso(now - timedelta(days=2 * BACKFILL_DAYS))))
            if body.missed:
                if c.execute("SELECT 1 FROM overlay_activities WHERE user_id=? AND slot_id=? AND deleted_at IS NULL",
                             (uid, body.slot_id)).fetchone():
                    return {"status": "rejected", "reason": "slot"}
                c.execute("INSERT INTO overlay_slot_missed (user_id, slot_id, created_at) VALUES (?,?,?)", (uid, body.slot_id, iso(now)))
        log.info("overlay slot answer user=%s stored", uid)
        self.svc.coach_week.refresh(uid, now)
        return {"status": "applied"}

    def activities(self, uid: str, first: date, last: date, now: datetime | None = None) -> dict | None:
        with db.ro(self.s.db_path) as c:
            if self.gate(c, uid) is not None:
                return None
            zone_id = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()["zone_id"]
            return {"v": 1, "from": first.isoformat(), "to": last.isoformat(), **act.timeline(c, uid, zone_id, first, last)}

    def put_fixed_slots(self, uid: str, body: FixedSlotsIn, now: datetime | None = None) -> int | None:
        now = now or now_utc()
        with db.tx(self.s.db_path) as c:
            if self.gate(c, uid) is not None:
                return None
            c.execute("DELETE FROM overlay_fixed_slots WHERE user_id=?", (uid,))
            for s in body.slots:
                kind, hard, legs = (s.kind, s.hard, s.legs) if self.s.coach_sports else (None, None, None)
                c.execute("INSERT INTO overlay_fixed_slots (user_id, slot_id, weekday, time, title, is_match, updated_at, kind, hard, legs) "
                          "VALUES (?,?,?,?,?,?,?,?,?,?)", (uid, f"fx-{s.slot_id}", s.weekday, s.time, s.title, int(s.match), iso(now),
                                                           kind, hard, legs))
            # an answer belongs to its slot: gone or on another weekday, it means nothing any more
            keep = {(f"fx-{s.slot_id}", s.weekday) for s in body.slots}
            for r in c.execute("SELECT slot_id FROM overlay_slot_missed WHERE user_id=?", (uid,)).fetchall():
                sid, day = r["slot_id"].rsplit("-", 1)
                if (sid, date(int(day[:4]), int(day[4:6]), int(day[6:])).weekday()) not in keep:
                    c.execute("DELETE FROM overlay_slot_missed WHERE user_id=? AND slot_id=?", (uid, r["slot_id"]))
        log.info("overlay fixed slots user=%s slots=%s", uid, len(body.slots))
        self.svc.coach_week.refresh(uid, now)
        return len(body.slots)

    # ---- read
    @staticmethod
    def _fixed_as_sent(c, uid: str) -> list[dict]:
        """The fixed days as PUT /v1/overlay/fixed-slots takes them, plus `missed`: the dates answered with "did not happen"."""
        missed: dict[str, list[str]] = {}
        for r in c.execute("SELECT slot_id FROM overlay_slot_missed WHERE user_id=? ORDER BY slot_id", (uid,)):
            sid, day = r["slot_id"].rsplit("-", 1)
            missed.setdefault(sid, []).append(f"{day[:4]}-{day[4:6]}-{day[6:]}")
        return [{"slot_id": r["slot_id"].removeprefix("fx-"), "weekday": r["weekday"], "time": r["time"], "title": r["title"],
                 "match": bool(r["is_match"]), "kind": r["kind"], "hard": None if r["hard"] is None else bool(r["hard"]),
                 "legs": None if r["legs"] is None else bool(r["legs"]), "missed": missed.get(r["slot_id"], [])}
                for r in c.execute("SELECT slot_id, weekday, time, title, is_match, kind, hard, legs FROM overlay_fixed_slots "
                                   "WHERE user_id=? ORDER BY weekday, time, slot_id", (uid,))]

    def get(self, uid: str, now: datetime | None = None, app: str = "run", others: bool = False) -> dict | None:
        """GET /v1/overlay. None = gate miss (404). Computes today's Health Age first if it is not stored yet."""
        from . import health_age as ha
        now = now or now_utc()
        with db.ro(self.s.db_path) as c:
            if self.gate(c, uid) is not None:
                return None
        ha.ensure_today(self.s.db_path, uid, now)
        hs.ensure_finalized(self.s.db_path, uid, now)
        self.svc.coach_week.refresh(uid, now)
        with db.ro(self.s.db_path) as c:
            if self.gate(c, uid) is not None:
                return None
            zone_id = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()["zone_id"]
            today = local_today(zone_id, now)
            tile, why = ha.tile(c, uid, today)
            coach_week = self.svc.coach_week.view(c, uid, now) if app == "run" else None
            # the hub's own settings, so a new phone can show and change them: its PUT replaces all of them
            fixed = {"fixed_slots": self._fixed_as_sent(c, uid)} if app == "health" and self.s.coach_sports else {}
            # only the hub shows it; the other apps would keep it on the phone for nothing
            score = {"habit_score": hs.build_snapshot_c(c, uid, now, history_days=30)} if app == "health" else {}
            return {**({"coach_week": coach_week} if coach_week else {}), **fixed, "v": 1, "generated_at": iso(now), "today": today.isoformat(),
                    "editable_days": [d.isoformat() for d in editable_days(today)],
                    "habits": self._habits(c, uid, today), "week": self._week(c, uid, zone_id, today, now, app, others),
                    "next_week": self._next_week(c, uid, today, app, others), "caps": {"plan_ownership": True, **({"coach_sports": True} if self.s.coach_sports else {})},
                    "health_age": tile, "why": why, "formula_v": FORMULA_V, "progress": self._progress(c, uid, today),
                    **score}

    # ---- export (GET /v1/me)
    @staticmethod
    def export(c, uid: str) -> dict:
        return {
            "habits": [dict(r) for r in c.execute("SELECT day, row, value, edited_at, source FROM daily_habits WHERE user_id=? "
                                                  "ORDER BY day, row", (uid,))],
            "habit_entries": [dict(r) for r in c.execute("SELECT day, pillar, value, edited_at, source FROM habit_entries WHERE user_id=? "
                                                         "ORDER BY day, pillar", (uid,))],
            "habit_scores": [dict(r) for r in c.execute("SELECT day, formula_v, score, band, status, base_score, alcohol_mult, "
                                                        "logged_n, total_n, used_neutral_rest, parts_json, computed_at "
                                                        "FROM habit_score_daily WHERE user_id=? ORDER BY day, formula_v", (uid,))],
            "week_slots": [dict(r) for r in c.execute("SELECT slot_id, week_monday, date, kind, title, size, state, source, owner_app, effort, filled_by, updated_at "
                                                      "FROM week_slots WHERE user_id=? ORDER BY date, slot_id", (uid,))],
            "overlay_profile": next((dict(r) for r in c.execute(
                "SELECT birth_year, sex, vo2, vo2_method, vo2_as_of, updated_at FROM overlay_profile WHERE user_id=?", (uid,))), None),
            "health_age": [dict(r) for r in c.execute(
                "SELECT local_date, formula_v, chrono_age, offset_y, health_age, factors_json, computed_at, estimated FROM health_age_daily "
                "WHERE user_id=? ORDER BY local_date, formula_v", (uid,))],
            "measured": [dict(r) for r in c.execute(
                f"SELECT day, source, night_at, steps_at, {', '.join(MEASURED_FIELDS)} FROM overlay_measured WHERE user_id=? "
                "ORDER BY day, source", (uid,))],
            "activities": [dict(r) for r in c.execute(
                "SELECT op_id, start_utc, end_utc, kind, source, avg_hr, strain, estimated, slot_id, hard, legs, owner_app, "
                "deleted_at, created_at "
                "FROM overlay_activities WHERE user_id=? ORDER BY created_at, op_id", (uid,))],
            "fixed_slots": [dict(r) for r in c.execute(
                "SELECT slot_id, weekday, time, title, is_match, kind, hard, legs, updated_at FROM overlay_fixed_slots WHERE user_id=? "
                "ORDER BY weekday, time", (uid,))],
            "coach_weeks": [dict(r) for r in c.execute(
                "SELECT monday, week_json, updated_at FROM overlay_coach_weeks WHERE user_id=? ORDER BY monday", (uid,))],
            "slots_missed": [dict(r) for r in c.execute(
                "SELECT slot_id, created_at FROM overlay_slot_missed WHERE user_id=? ORDER BY slot_id", (uid,))],
            "progress": [dict(r) for r in c.execute(
                'SELECT day, score, parts, parts_of AS "of", formula_v, computed_at FROM overlay_progress WHERE user_id=? '
                "ORDER BY day", (uid,))],
            "vitals": [dict(r) for r in c.execute(
                "SELECT day, metric, owner_app, value, low, high, computed_at FROM overlay_vitals WHERE user_id=? "
                "ORDER BY day, metric", (uid,))],
        }

