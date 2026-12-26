"""The coach's default week, remembered and planned around other sports (OVERLAY_API.md "Other sports").

The rules are in plan_around (pure). Here: which other sports there are, the stored week per runner and Monday, the view for the
Run app and the undo. One rule holds it together: a reader (next session, week card, recap) loads and steps in memory and never
writes; only `refresh`, `undo`, `runner_change` and `forget` write, on the real clock. Off (flag, or no overlay): nothing is read or
stored and every caller gets the week it always got.

The reasons name a sport. They leave this module through `view`, for the runner's own app, and through `for_coach`, for the coach
model, only while the runner's own switch for that is on. Never in a log.
"""
from __future__ import annotations

import logging
import re
import time
from datetime import date, datetime, timedelta
from statistics import median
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


# the usual week: the mean of up to this many weeks before this one, and from how many it is told
USUAL_WEEKS, USUAL_MIN_WEEKS = 4, 3


def other_sports(c, uid: str, zone_id: str, today: date) -> list[pa.Other]:
    """What the coach plans around: of all other sports the hard ones and legs, from the day before this week.
    Older ones move nothing, and with only those there is no coach card."""
    return [o for o in all_sports(c, uid, zone_id, today) if (o.heavy or o.legs) and o.day >= monday_of(today) - timedelta(days=1)]


def all_sports(c, uid: str, zone_id: str, today: date) -> list[pa.Other]:
    """Done and fixed, from last Monday to the end of the third week. A fixed day counts until the
    runner says it did not happen; one that did happen (confirmed, or a session of that kind that day) counts as that session."""
    first = monday_of(today) - timedelta(days=7)
    last = first + timedelta(days=27)
    slots = c.execute("SELECT slot_id, weekday, kind, hard, legs FROM overlay_fixed_slots WHERE user_id=? AND kind IS NOT NULL", (uid,)).fetchall()
    out, seen = [], set()
    for x in act.sessions(c, uid, zone_id, first, last):
        # what the session itself does not say (an old confirm, the band's copy) is taken from its fixed day
        fixed = next((r for r in slots if x["slot_id"] == f"{r['slot_id']}-{x['day']:%Y%m%d}"), None) or next(
            (r for r in slots if (r["weekday"], r["kind"]) == (x["day"].weekday(), x["kind"])), {"hard": None, "legs": None})
        hard, legs = (x[k] if x[k] is not None else fixed[k] for k in ("hard", "legs"))
        out.append(pa.Other(x["day"], x["kind"], hard=bool(hard), legs=bool(legs), done=True))   # a run is neither
        seen |= {(x["day"], x["kind"]), x["slot_id"]}
    missed = {r["slot_id"] for r in c.execute("SELECT slot_id FROM overlay_slot_missed WHERE user_id=?", (uid,))}
    for r in slots:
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

    def _build(self, c, uid: str, now: datetime, force: bool = False) -> tuple[date, dict[str, Any], list[dw.DaySession], list[dict]] | None:
        """(today, around, sessions, history), the weeks in `around` brought up to date. None: nothing to plan around, or the
        runner has a 4-week plan in the app, which the coach leaves alone. `force`: also without any other sport."""
        if not self.active(c, uid):
            return None
        zone_id = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()["zone_id"]
        today = to_local(now, zone_id).date()
        around = self.around(c, uid, zone_id, today) or ({"others": [], "weeks": {}} if force else {})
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

    # ---- the whole week, every sport, on one scale
    def training_week(self, uid: str, now: datetime | None = None) -> dict | None:
        """Reads only, and never raises for what is in the runs: None is "nothing to show"."""
        with db.ro(self.s.db_path) as c:
            return self.training(c, uid, now or now_utc())

    def training(self, c, uid: str, now: datetime) -> dict | None:
        """This Monday-to-Sunday week for the Run app: each session done or planned with its strain (activities.py's 0-21 scale, the
        only one every sport has), and the runner's usual week. A strain nobody knows is None, never a guess."""
        if not self.active(c, uid):
            return None
        zone_id = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()["zone_id"]
        today = to_local(now, zone_id).date()
        monday = monday_of(today)
        past = act.sessions(c, uid, zone_id, monday - timedelta(days=7 * USUAL_WEEKS), monday + timedelta(days=6))
        items = [{"date": x["day"].isoformat(), "kind": x["kind"], "state": "done", "strain": x["strain"], "estimated": x["estimated"],
                  "minutes": round((parse_iso(x["end"]) - parse_iso(x["start"])).total_seconds() / 60)}
                 for x in past if x["day"] >= monday]
        ran = {x["day"] for x in past if x["kind"] == "run"}
        # The app's own plan first, as Home's old strip does: _build asks the newest run, and that forgets the plan after a skipped day.
        built = None if self.svc.overlay._has_own(c, uid, monday, "run") else self._build(c, uid, now, force=True)
        if built is None:   # its days as the app sent them; the length only where its size is a time ("30 min", not "4 reps")
            for r in c.execute("SELECT date, size FROM week_slots WHERE user_id=? AND week_monday=? AND kind='run' AND state='planned' "
                               "AND date>=?", (uid, monday.isoformat(), today.isoformat())):
                if date.fromisoformat(r["date"]) not in ran:
                    size = re.fullmatch(r"(\d{1,3}) min", r["size"] or "")
                    minutes = int(size[1]) if size and int(size[1]) else None
                    items.append({"date": r["date"], "kind": "run", "state": "planned", "estimated": True, "minutes": minutes,
                                  "strain": act.estimate_strain("run", minutes * 60) if minutes else None})
        else:
            pace = self._pace(built[3])
            for s in built[2]:
                if today <= s.day <= monday + timedelta(days=6) and s.day not in ran:
                    secs = s.distance_m / 1000 * pace if pace else None
                    items.append({"date": s.day.isoformat(), "kind": "run", "state": "planned", "estimated": True, "type": s.type,
                                  "strain": act.estimate_strain("run", secs) if secs else None, "minutes": round(secs / 60) if secs else None})
        for o in all_sports(c, uid, zone_id, today):
            if o.planned and today <= o.day <= monday + timedelta(days=6):   # how long it takes is not known
                items.append({"date": o.day.isoformat(), "kind": o.kind, "state": "planned", "strain": None, "estimated": True, "minutes": None})
        usual, weeks = self._usual(c, uid, zone_id, monday, past)
        return {"v": 1, "monday": monday.isoformat(), "today": today.isoformat(), "sessions": sorted(items, key=lambda x: x["date"]), "usual": usual, "usual_weeks": weeks,
                "usual_needs": USUAL_MIN_WEEKS}

    @staticmethod
    def _pace(hist: list[dict]) -> float | None:
        """Seconds per km of the last runs, for how long a planned one takes. None under three."""
        got = [r["duration_s"] / (r["distance_m"] / 1000) for r in hist[:10] if r.get("duration_s") and (r.get("distance_m") or 0) >= 1000]
        return median(got) if len(got) >= 3 else None

    @staticmethod
    def _usual(c, uid: str, zone_id: str, monday: date, past: list[dict]) -> tuple[float | None, int]:
        """(the mean of the last weeks that had a session, how many). Only whole weeks after the last of the other apps began to
        send: before that a week lacks that app's sessions, and against it every week with one would look heavy."""
        first = c.execute("SELECT MAX(t) AS t FROM (SELECT MIN(start_utc) AS t FROM overlay_activities WHERE user_id=? AND deleted_at IS NULL "
                          "GROUP BY owner_app)", (uid,)).fetchone()["t"]
        since = date.min
        if first is not None:
            day = to_local(parse_iso(first), zone_id).date()
            since = day if day.weekday() == 0 else monday_of(day) + timedelta(days=7)
        sums: dict[date, float] = {}
        for x in past:
            if since <= monday_of(x["day"]) < monday:
                sums[monday_of(x["day"])] = sums.get(monday_of(x["day"]), 0.0) + x["strain"]
        n = len(sums)
        return (round(sum(sums.values()) / n, 1) if n >= USUAL_MIN_WEEKS else None), n

    # ---- writing
    @staticmethod
    def _worth(around: dict[str, Any], today: date) -> dict[date, pa.Week]:
        """The weeks to store: this one and the coming ones, and without other sports only one that is not simply the habit."""
        return {m: w for m, w in around["weeks"].items() if m >= monday_of(today) and (around["others"] or w != pa.new_week(w.plain))}

    @staticmethod
    def _save(c, uid: str, weeks: dict[date, pa.Week], now: datetime) -> None:
        for r in c.execute("SELECT monday FROM overlay_coach_weeks WHERE user_id=?", (uid,)).fetchall():
            if date.fromisoformat(r["monday"]) not in weeks:
                c.execute("DELETE FROM overlay_coach_weeks WHERE user_id=? AND monday=?", (uid, r["monday"]))
        for monday, week in weeks.items():
            c.execute("INSERT INTO overlay_coach_weeks (user_id, monday, week_json, updated_at) VALUES (?,?,?,?) "
                      "ON CONFLICT(user_id, monday) DO UPDATE SET week_json=excluded.week_json, updated_at=excluded.updated_at",
                      (uid, monday.isoformat(), week.dumps(), iso(now)))

    def _pretend(self, c, uid: str, now: datetime) -> bool:
        """A replay plays old days: what it shows is never the runner's real week."""
        from .service import replay_hold
        return db.origin_active() or c.execute(f"SELECT 1 FROM users WHERE id=? AND id IN {replay_hold(now)}", (uid,)).fetchone() is not None

    def _current(self, c, uid: str, now: datetime) -> tuple[dict[date, pa.Week], Any]:
        """(the weeks as they should be stored now, what _build gave)."""
        built = self._build(c, uid, now)
        if built is not None:
            return self._worth(built[1], built[0]), built
        # nothing to plan around, or an app plan rules, so this is not what the runner sees now: only their own choices stay
        left = {m: pa.without_sports(w) for m, w in self._load(c, uid).items()}
        return {m: w for m, w in left.items() if w is not None}, None

    def refresh(self, uid: str, now: datetime | None = None) -> None:
        """Bring the stored week up to date before it is shown. Never raises: a reader works without it."""
        if not self.s.coach_sports:
            return
        now = now or now_utc()
        try:
            with db.ro(self.s.db_path) as c:
                if self._pretend(c, uid, now) or self._current(c, uid, now)[0] == self._load(c, uid):
                    return
            with db.tx(self.s.db_path) as c:   # again, inside the lock: an undo may have come between
                self._save(c, uid, self._current(c, uid, now)[0], now)
        except Exception as e:
            log.error("coach week refresh failed: %s", type(e).__name__)

    def tick(self, now: datetime) -> None:
        """Every minute, so what a message shows between two app calls is stored too. Switched off: once per start, forget the
        stored weeks, since from now on the runner sees another week."""
        if not self.s.coach_sports:
            if self._ticked == 0.0:
                self._ticked = time.monotonic()
                with db.tx(self.s.db_path) as c:
                    for r in c.execute("SELECT DISTINCT user_id FROM overlay_coach_weeks").fetchall():
                        self.forget(c, r["user_id"], now)
            return
        if self._ticked and time.monotonic() - self._ticked < TICK_EVERY_S:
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
            self._save(c, uid, self._worth(built[1], built[0]), now)
        log.info("coach week undo user=%s", uid)
        return {"status": "applied"}

    def runner_change(self, c, uid: str, planned: ci.Planned, shown: str, to: date | None, now: datetime, *, save: bool) -> bool | None:
        """The runner's change to the run `planned` (moved, or `to` None: made easy). They saw it as `shown`: an answer may have made
        a hard run easy, and then it is an easy run that moves. Written into their week, also when no other
        sport is known yet: no sport moves that run again. True: the week holds it. False: it cannot (see plan_around). None: not
        ours (switched off, an app plan, a replay): the caller's own override applies, as before."""
        built = self._build(c, uid, now, force=True) if planned.derived and not self._pretend(c, uid, now) else None
        if built is None or not built[2]:
            return None
        week = built[1]["weeks"].get(monday_of(planned.day))
        changed = pa.runner_change(week, planned.day, to, shown) if week else None
        if changed is None:
            return False
        if save:
            built[1]["weeks"][week.monday] = changed
            self._save(c, uid, self._worth(built[1], built[0]), now)
        return True

    def holds(self, c, uid: str, day: date) -> bool:
        """Is the week of this day stored and in use? Then a change the runner confirmed is in it already."""
        return self.active(c, uid) and c.execute("SELECT 1 FROM overlay_coach_weeks WHERE user_id=? AND monday=?",
                                                 (uid, monday_of(day).isoformat())).fetchone() is not None

    def forget(self, c, uid: str, now: datetime) -> None:
        """No sport or reason stays; what the runner chose does."""
        left = {m: pa.without_sports(w) for m, w in self._load(c, uid).items()}
        self._save(c, uid, {m: w for m, w in left.items() if w is not None}, now)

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
            if week is None or self.svc.overlay._has_own(c, uid, monday, "run"):   # the app's own plan: the coach moved none of its runs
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
