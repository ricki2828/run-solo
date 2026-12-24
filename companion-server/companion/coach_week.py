"""The coach's default week, remembered and planned around other sports (OVERLAY_API.md "Other sports").

The rules are in plan_around (pure). Here: which other sports there are, the stored week per runner and Monday, the view for the
Run app and the undo. One rule holds it together: a reader (next session, week card, recap) loads and steps in memory and never
writes; only `refresh`, `undo` and `runner_changed` write, on the real clock. Off (flag, or no overlay): nothing is read or
stored and every caller gets the week it always got.

The reasons name a sport. They leave this module through `view`, for the runner's own app, and through `for_coach`, for the coach
model, only while the runner's own switch for that is on. Never in a log.
"""
from __future__ import annotations

import logging
import time
from datetime import date, datetime, timedelta
from typing import Any

from . import activities as act
from . import checkins as ci
from . import db
from . import default_week as dw
from . import plan_around as pa
from .timeutil import iso, now_utc, parse_iso, to_local

log = logging.getLogger("companion")

KEEP_DAYS = 14          # a stored week goes this long after its Monday at the latest (purge); normally with the next Monday
TICK_EVERY_S = 60
MAX_TOLD = 20           # done sessions the coach model gets, the newest
WORD = {"easy": "Easy run", "long": "Long run", "quality": "Hard run"}


def monday_of(d: date) -> date:
    return d - timedelta(days=d.weekday())


def other_sports(c, uid: str, zone_id: str, today: date) -> list[pa.Other]:
    """What the coach plans around: of all other sports the hard ones and legs, from the day before this week."""
    return [o for o in all_sports(c, uid, zone_id, today) if (o.heavy or o.legs) and o.day >= monday_of(today) - timedelta(days=1)]


def all_sports(c, uid: str, zone_id: str, today: date) -> list[pa.Other]:
    """Done and fixed, from last Monday to the end of the third week. A fixed day counts until the
    runner says it did not happen; one that did happen (confirmed, or a session of that kind that day) counts as that session."""
    first = monday_of(today) - timedelta(days=7)
    last = first + timedelta(days=27)
    out, seen = [], set()
    for s in act.sessions(c, uid, zone_id, first, last):
        out.append(pa.Other(s["day"], s["kind"], hard=bool(s["hard"]), legs=bool(s["legs"]), done=True))   # a run is neither
        seen |= {(s["day"], s["kind"]), s["slot_id"]}
    missed = {r["slot_id"] for r in c.execute("SELECT slot_id FROM overlay_slot_missed WHERE user_id=?", (uid,))}
    for r in c.execute("SELECT slot_id, weekday, kind, hard, legs FROM overlay_fixed_slots WHERE user_id=? AND kind IS NOT NULL", (uid,)):
        for week in range(4):
            day = first + timedelta(days=7 * week + r["weekday"])
            dated = f"{r['slot_id']}-{day:%Y%m%d}"
            if dated not in missed and dated not in seen and (day, r["kind"]) not in seen:
                out.append(pa.Other(day, r["kind"], hard=bool(r["hard"]), legs=bool(r["legs"]), planned=True))
    return out


class CoachWeek:
    def __init__(self, svc):
        self.svc, self.s = svc, svc.s
        self._ticked = 0.0

    # ---- reading: in memory only
    def active(self, c, uid: str) -> bool:
        return bool(self.s.coach_sports) and self.svc.overlay.gate(c, uid) is None

    @staticmethod
    def _load(c, uid: str) -> dict[date, pa.Week]:
        out = {}
        for r in c.execute("SELECT monday, week_json FROM overlay_coach_weeks WHERE user_id=?", (uid,)):
            try:
                week = pa.loads(r["week_json"])
                if week.monday.isoformat() == r["monday"]:
                    out[week.monday] = week
            except (ValueError, KeyError, TypeError, AttributeError, IndexError):
                log.warning("stored coach week not readable user=%s: built afresh", uid)
        return out

    def around(self, c, uid: str, zone_id: str, today: date) -> dict[str, Any]:
        """The extra arguments for default_week.build_week: {} when there is nothing to plan around."""
        if not self.active(c, uid):
            return {}
        others, weeks = other_sports(c, uid, zone_id, today), self._load(c, uid)
        return {"others": others, "weeks": weeks} if others or weeks else {}

    @staticmethod
    def ease_blocked(res: ci.Resolved | None, around: dict[str, Any]) -> ci.Resolved | None:
        """A check-in answer moved the hard or long run onto a day another sport blocks: easy there, as on any blocked day."""
        if res is None or not res.moved or res.type == "easy" or not pa.blockers(res.type, res.day, around.get("others", ())):
            return res
        return ci.Resolved("easy", res.day, res.moved, res.original_day, True, res.planned)

    def _build(self, c, uid: str, now: datetime) -> tuple[date, dict[str, Any], list[dw.DaySession], list[dict]] | None:
        """(today, around, sessions, history), the weeks in `around` brought up to date. None: nothing to plan around, or the
        runner has a 4-week plan in the app, which the coach leaves alone."""
        if not self.active(c, uid):
            return None
        zone_id = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()["zone_id"]
        today = to_local(now, zone_id).date()
        around = self.around(c, uid, zone_id, today)
        if not around:
            return None
        hist = [dict(r) for r in c.execute("SELECT * FROM runs WHERE user_id=? ORDER BY start_utc DESC LIMIT 80", (uid,))]
        plan = ci.planned_from_run(hist[0]) if hist else None
        if plan is not None and plan.day >= today:
            return None
        memory = {r["key"]: r["value"] for r in c.execute("SELECT key, value FROM memory WHERE user_id=?", (uid,))}
        return today, around, dw.build_week(hist, memory=memory, zone_id=zone_id, today=today, now=now, **around), hist

    def for_coach(self, c, uid: str, now: datetime) -> dict | None:
        """What the coach model may know, and only with the runner's own switch on (sports_optin), the overlay on and the coach
        allowed: kind, day, length, hard, legs, and why a run moved. No heart rate, strain, title or id. None otherwise."""
        if not self.active(c, uid) or self.svc.coach.gate(c, uid) is not None:
            return None
        u = c.execute("SELECT zone_id, sports_optin FROM users WHERE id=?", (uid,)).fetchone()
        if not u["sports_optin"]:
            return None
        today = to_local(now, u["zone_id"]).date()
        first, days = monday_of(today) - timedelta(days=7), []
        for s in act.sessions(c, uid, u["zone_id"], first, today):
            if s["kind"] != "run":
                minutes = round((parse_iso(s["end"]) - parse_iso(s["start"])).total_seconds() / 60)
                days.append({"date": s["day"].isoformat(), "weekday": f"{s['day']:%A}", "sport": s["kind"], "state": "done", "minutes": minutes,
                             **({"hard": bool(s["hard"])} if s["hard"] is not None else {}), **({"legs": True} if s["legs"] else {})})
        days, more = days[-MAX_TOLD:], max(0, len(days) - MAX_TOLD)      # the newest: the whole answer has a size limit
        for o in all_sports(c, uid, u["zone_id"], today):
            if o.planned and today <= o.day <= today + timedelta(days=7):
                days.append({"date": o.day.isoformat(), "weekday": f"{o.day:%A}", "sport": o.kind, "state": "fixed day",
                             **({"hard": True} if o.hard else {}), **({"legs": True} if o.legs else {})})
        view = self.view(c, uid, now) or {"weeks": []}
        changes = [{"date": d["date"], "run": d["type"], "why": d["why"]} for w in view["weeks"] for d in w["days"]
                   if d["why"] and d["date"] >= today.isoformat()]
        return {"days": sorted(days, key=lambda d: d["date"]), "run_changes": changes, **({"older_sessions_left_out": more} if more else {}),
                "meaning": "The runner lets you see their other sports. Fixed rules already planned the runs around them; run_changes says "
                           "where and why. Explain it when asked; do not move runs again for the same reason. A fixed day may be cancelled."}

    # ---- writing
    @staticmethod
    def _save(c, uid: str, weeks: dict[date, pa.Week], today: date, now: datetime) -> None:
        c.execute("DELETE FROM overlay_coach_weeks WHERE user_id=? AND monday<?", (uid, monday_of(today).isoformat()))
        for monday, week in weeks.items():
            if monday >= monday_of(today):
                c.execute("INSERT INTO overlay_coach_weeks (user_id, monday, week_json, updated_at) VALUES (?,?,?,?) "
                          "ON CONFLICT(user_id, monday) DO UPDATE SET week_json=excluded.week_json, updated_at=excluded.updated_at",
                          (uid, monday.isoformat(), week.dumps(), iso(now)))

    def _pretend(self, c, uid: str, now: datetime) -> bool:
        """A replay plays old days: what it shows is never the runner's real week."""
        from .service import replay_hold
        return db.origin_active() or c.execute(f"SELECT 1 FROM users WHERE id=? AND id IN {replay_hold(now)}", (uid,)).fetchone() is not None

    def refresh(self, uid: str, now: datetime | None = None) -> None:
        """Bring the stored week up to date before it is shown. Never raises: a reader works without it."""
        if not self.s.coach_sports:
            return
        now = now or now_utc()
        try:
            with db.ro(self.s.db_path) as c:
                before = self._load(c, uid)
                built = None if self._pretend(c, uid, now) else self._build(c, uid, now)
            if built is None or {m: w for m, w in built[1]["weeks"].items() if m >= monday_of(built[0])} == before:
                return
            with db.tx(self.s.db_path) as c:   # again, inside the lock: an undo may have come between
                built = self._build(c, uid, now)
                if built is not None:
                    self._save(c, uid, built[1]["weeks"], built[0], now)
        except Exception as e:
            log.error("coach week refresh failed: %s", type(e).__name__)

    def tick(self, now: datetime) -> None:
        """Every minute, so what a message shows between two app calls is stored too."""
        if not self.s.coach_sports or time.monotonic() - self._ticked < TICK_EVERY_S:
            return
        self._ticked = time.monotonic()
        with db.ro(self.s.db_path) as c:
            uids = [r["id"] for r in c.execute("SELECT id FROM users WHERE overlay_optin=1")]
        for uid in uids:
            self.refresh(uid, now)

    def undo(self, uid: str, monday: date, typ: str, now: datetime | None = None) -> dict | None:
        """Put the hard or the long run of that week back on its own day; it stays there. None = gate miss (404)."""
        now = now or now_utc()
        with db.tx(self.s.db_path) as c:
            if not self.active(c, uid):
                return None
            built = self._build(c, uid, now)
            week = built[1]["weeks"].get(monday) if built else None
            if week is None or not (typ in week.moved or typ in week.lost):
                return {"status": "rejected", "reason": "nothing"}
            back = pa.put_back(week, typ, today=built[0], ran=self._ran(c, uid, built[3]))
            if back is None:
                return {"status": "rejected", "reason": "over"}
            built[1]["weeks"][monday] = back
            self._save(c, uid, built[1]["weeks"], built[0], now)
        log.info("coach week undo user=%s", uid)
        return {"status": "applied"}

    def runner_changed(self, c, uid: str, frm: date, to: date | None, now: datetime) -> None:
        """The runner confirmed the coach's proposal: that is their week now, and no sport moves that run again."""
        built = self._build(c, uid, now)
        week = built[1]["weeks"].get(monday_of(frm)) if built else None
        if week is not None and not self._pretend(c, uid, now):
            built[1]["weeks"][week.monday] = pa.runner_change(week, frm, to)
            self._save(c, uid, built[1]["weeks"], built[0], now)

    @staticmethod
    def forget(c, uid: str) -> None:
        c.execute("DELETE FROM overlay_coach_weeks WHERE user_id=?", (uid,))

    @staticmethod
    def purge(c, now: datetime) -> None:
        c.execute("DELETE FROM overlay_coach_weeks WHERE monday<?", ((now - timedelta(days=KEEP_DAYS)).date().isoformat(),))

    # ---- the Run app's coach card
    @staticmethod
    def _ran(c, uid: str, hist: list[dict]) -> set[date]:
        zone_id = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()["zone_id"]
        return {dw.local_day(r, zone_id) for r in hist}

    def view(self, c, uid: str, now: datetime) -> dict | None:
        """This week and the next, day by day, with what changed, why, and which run can be put back."""
        built = self._build(c, uid, now)
        if built is None or not built[2]:
            return None
        today, around, sessions, hist = built
        coming, ran = {s.day: s for s in sessions}, self._ran(c, uid, hist)
        weeks = []
        for monday in (monday_of(today), monday_of(today) + timedelta(days=7)):
            week = around["weeks"].get(monday)
            if week is None:
                continue
            undo = {t for t in (*week.moved, *week.lost) if pa.put_back(week, t, today=today, ran=ran) is not None}
            days = []
            for day, p in sorted(week.days().items()):
                s = coming.get(day)
                typ = s.type if s else p.type
                here = {t for t in (p.type if p.source_day else None, *(t for t, _why in p.eased)) if t}
                days.append({"date": day.isoformat(), "type": typ, "title": (s.name if s else None) or WORD[typ],
                             "size": f"{dw._km(s.distance_m)} km" if s else None,
                             "state": "done" if day in ran else "planned" if s else "past",
                             "from": p.source_day.isoformat() if p.source_day and typ == p.type else None,
                             "why": (pa.why_text(day, p) or None) if typ == p.type else None,
                             "undo": sorted(here & undo)})
            weeks.append({"monday": monday.isoformat(), "days": days})
        return {"weeks": weeks} if weeks else None
