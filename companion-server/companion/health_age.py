"""Health Age v1 (formula_v=1), eng-review fitness-overlay-p1 "Health Age v1".

A lifestyle score against a population-median referent, NOT a clinical age. Years = 10*ln(HR); the hazard ratios come from
abstracts only (Kodama, Arem, Wood). Each factor maps an input to years and is clamped; a factor without input is MISSING,
never zero. The fitness block (VO2 + zone minutes) is capped at |8| and multiplied by the 0.75 overlap factor; habits are
added without it; the total is clamped to +-10.

Computed once per local day and stored in health_age_daily. A new FORMULA_V starts a new series and nothing is recomputed
backwards. Age and sex (B2, pending Ricki) are used ONLY through `chrono_age_and_referent`: if it returns None the result is
`health_age: null` and `offset_y` only (and VO2, which needs the age/sex referent, is missing).
"""
from __future__ import annotations

import json
import logging
import math
from datetime import date, datetime, timedelta
from typing import Any, Mapping, Sequence

from . import db, friend_norms
from .timeutil import iso, parse_iso, to_local

log = logging.getLogger("companion")

FORMULA_V = 1
LABEL = "lifestyle score, population-median referent"
BAND_Y = 3
WINDOW_DAYS = 28
VO2_MAX_AGE_DAYS = 90
MET = 3.5                     # ml/kg/min
VO2_Y_PER_MET = -1.39         # Kodama
FITNESS_CAP = 8.0
OVERLAP = 0.75
TOTAL_CAP = 10.0
MIN_ANSWERED_OF_7 = 4
TREND_AFTER = 14
# Today's snapshot waits until yesterday is complete (its three rows are in) or this local time, whichever comes first, so a
# snapshot taken just after midnight does not freeze before the 07:30 habits message has been answered.
COMPUTE_AFTER_MIN = 12 * 60
ALCOHOL_G = {"none": 0.0, "few": 20.0, "lot": 60.0}

# (input, years) knots, linear between them, flat past the ends
Z13_KNOTS = ((0.0, 3.7), (75.0, 1.5), (150.0, 0.0), (450.0, -1.2))        # Arem; min/wk
Z45_KNOTS = ((0.0, 1.0), (10.0, 0.0), (30.0, -0.5), (75.0, -1.0))         # min/wk
ALC_KNOTS = ((0.0, 0.0), (100.0, 0.0), (200.0, 0.75), (350.0, 2.0), (450.0, 3.0))   # Wood; g/wk
CLAMP = {"vo2": (-6.0, 6.0), "z13": (-4.0, 4.0), "z45": (-2.0, 2.0), "alcohol": (0.0, 3.0), "sleep": (0.0, 0.6),
         "food": (-0.5, 0.5)}
FITNESS_KEYS = ("vo2", "z13", "z45")
HABIT_KEYS = ("alcohol", "sleep", "food")


def years_from_hr(hr: float) -> float:
    """The v1 conversion the knot tables were derived with: 10 * ln(HR)."""
    return 10.0 * math.log(hr)


def _interp(knots: Sequence[tuple[float, float]], x: float) -> float:
    if x <= knots[0][0]:
        return knots[0][1]
    for (x0, y0), (x1, y1) in zip(knots, knots[1:]):
        if x <= x1:
            return y0 + (y1 - y0) * (x - x0) / (x1 - x0)
    return knots[-1][1]


def _clamp(key: str, v: float) -> float:
    lo, hi = CLAMP[key]
    return min(max(v, lo), hi)


# ------------------------------------------------------------------------------------------------- B2 seam
def chrono_age_and_referent(profile: Mapping[str, Any] | None, today: date) -> tuple[float, float] | None:
    """THE one place age and sex are read (B2). -> (chronological age in years, FRIEND p50 VO2 for that age and sex), or None
    when either is not on the server. gates() then says need_profile, so no number is computed or stored."""
    if not profile or profile.get("birth_year") is None or profile.get("sex") not in ("m", "f"):
        return None
    age = float(today.year - int(profile["birth_year"]))
    return age, friend_norms.p50(age, female=profile["sex"] == "f")


# ------------------------------------------------------------------------------------------------- factors (pure)
def vo2_factor(profile: Mapping[str, Any] | None, referent: float | None, today: date) -> dict:
    vo2, as_of = (profile or {}).get("vo2"), (profile or {}).get("vo2_as_of")
    if vo2 is None or as_of is None or referent is None:
        return {"key": "vo2", "years": None, "status": "missing"}
    if (today - date.fromisoformat(as_of)).days > VO2_MAX_AGE_DAYS:
        return {"key": "vo2", "years": None, "status": "missing"}
    mets = (float(vo2) - referent) / MET
    return {"key": "vo2", "years": _clamp("vo2", VO2_Y_PER_MET * mets), "status": "ok"}


def zone_factors(runs: Sequence[Mapping[str, Any]]) -> tuple[dict, dict]:
    """Z1-3 and Z4-5 minutes a week over the 28-d window. A run without zones counts its duration as Z1-3 when easy or long
    (tagged estimated). Zones come from runs only (P2: "runs only")."""
    if not runs:
        return ({"key": "z13", "years": None, "status": "missing"}, {"key": "z45", "years": None, "status": "missing"})
    from .convo.touches import _zone_minutes
    z13 = z45 = 0.0
    estimated = counted = False
    for r in runs:
        z = _zone_minutes(r)
        if z:
            z13 += sum(v for k, v in z.items() if k <= 3)
            z45 += sum(v for k, v in z.items() if k >= 4)
            counted = True
        elif r.get("type") in ("easy", "long"):
            z13 += (r.get("duration_s") or 0) / 60.0
            estimated = counted = True
    if not counted:   # no run with zones and none that counts as easy or long: unknown, not zero minutes (+3.7 y)
        return ({"key": "z13", "years": None, "status": "missing"}, {"key": "z45", "years": None, "status": "missing"})
    weeks = WINDOW_DAYS / 7
    st = "estimated" if estimated else "ok"
    return ({"key": "z13", "years": _clamp("z13", _interp(Z13_KNOTS, z13 / weeks)), "status": st},
            {"key": "z45", "years": _clamp("z45", _interp(Z45_KNOTS, z45 / weeks)), "status": st})


def habit_factors(rows: Sequence[Mapping[str, Any]]) -> tuple[dict, dict, dict]:
    """rows: daily_habits rows (row, value) in the window, 'cleared' already dropped."""
    alc = [ALCOHOL_G[r["value"]] for r in rows if r["row"] == "alcohol" and r["value"] in ALCOHOL_G]
    slp = [r["value"] for r in rows if r["row"] == "sleep" and r["value"] in ("yes", "no")]
    food = [r["value"] for r in rows if r["row"] == "food" and r["value"] in ("yes", "no")]
    a = ({"key": "alcohol", "years": _clamp("alcohol", _interp(ALC_KNOTS, sum(alc) / len(alc) * 7)), "status": "ok"}
         if alc else {"key": "alcohol", "years": None, "status": "missing"})
    s = ({"key": "sleep", "years": _clamp("sleep", 0.6 * slp.count("no") / len(slp)), "status": "ok"}
         if slp else {"key": "sleep", "years": None, "status": "missing"})
    f = ({"key": "food", "years": _clamp("food", 0.5 * (food.count("no") - food.count("yes")) / len(food)), "status": "ok"}
         if food else {"key": "food", "years": None, "status": "missing"})
    return a, s, f


def combine(factors: Sequence[Mapping[str, Any]]) -> float:
    fit = sum(f["years"] for f in factors if f["key"] in FITNESS_KEYS and f["years"] is not None)
    fit = min(max(fit, -FITNESS_CAP), FITNESS_CAP) * OVERLAP
    hab = sum(f["years"] for f in factors if f["key"] in HABIT_KEYS and f["years"] is not None)
    return min(max(fit + hab, -TOTAL_CAP), TOTAL_CAP)


def gates(profile: Mapping[str, Any] | None, habit_rows_7: Sequence[Mapping[str, Any]], runs_28: Sequence[Any],
          today: date) -> list[str]:
    """What still blocks the first number: need_profile, need_vo2, need_answers, need_run. [] = a number may be shown."""
    why = []
    p = profile or {}
    if chrono_age_and_referent(profile, today) is None:
        why.append("need_profile")   # no birth year or sex: no referent, so no VO2 term; the series must not start without it
    if p.get("vo2") is None or p.get("vo2_as_of") is None or (today - date.fromisoformat(p["vo2_as_of"])).days > VO2_MAX_AGE_DAYS:
        why.append("need_vo2")
    by_day: dict[str, set[str]] = {}
    for r in habit_rows_7:
        by_day.setdefault(r["day"], set()).add(r["row"])
    if sum(1 for rows in by_day.values() if {"food", "sleep", "alcohol"} <= rows) < MIN_ANSWERED_OF_7:
        why.append("need_answers")
    if not runs_28:
        why.append("need_run")
    return why


def compute(profile: Mapping[str, Any] | None, habit_rows: Sequence[Mapping[str, Any]], runs: Sequence[Mapping[str, Any]],
            today: date) -> dict:
    """Pure: everything one day's snapshot needs. habit_rows: the 28 days [today-28, today-1], cleared dropped."""
    ref = chrono_age_and_referent(profile, today)
    chrono, referent = (ref if ref is not None else (None, None))
    z13, z45 = zone_factors(runs)
    factors = [vo2_factor(profile, referent, today), z13, z45, *habit_factors(habit_rows)]
    offset = combine(factors)
    last7 = {(today - timedelta(days=k)).isoformat() for k in range(1, 8)}
    why = gates(profile, [r for r in habit_rows if r["day"] in last7], runs, today)
    return {"chrono_age": chrono, "offset_y": round(offset, 2),
            "health_age": round(chrono + offset, 1) if chrono is not None else None,
            "factors": [{**f, "years": None if f["years"] is None else round(f["years"], 2)} for f in factors], "why": why}


# ------------------------------------------------------------------------------------------------- storage
def _inputs(c, uid: str, today: date, zone_id: str, now: datetime):
    prof = c.execute("SELECT birth_year, sex, vo2, vo2_method, vo2_as_of FROM overlay_profile WHERE user_id=?", (uid,)).fetchone()
    lo, hi = (today - timedelta(days=WINDOW_DAYS)).isoformat(), (today - timedelta(days=1)).isoformat()
    rows = [dict(r) for r in c.execute("SELECT day, row, value FROM daily_habits WHERE user_id=? AND day>=? AND day<=? AND value<>'cleared'",
                                       (uid, lo, hi))]
    since = iso(now - timedelta(days=WINDOW_DAYS))
    # every real run in the window, a late upload (stale=1) included; a run the coach replay created (real_upload=0) is not one
    runs = [dict(r) for r in c.execute("SELECT type, duration_s, zone_min, start_utc, zone_id FROM runs WHERE user_id=? AND start_utc>=? "
                                       "AND start_utc<=? AND COALESCE(real_upload, 1)=1", (uid, since, iso(now)))]
    return (dict(prof) if prof else None), rows, runs


def ensure_today(db_path: str, uid: str, now: datetime) -> dict | None:
    """Compute and store today's snapshot once, if the first-number gates pass. Returns the computed result (stored or not)."""
    with db.tx(db_path) as c:
        u = c.execute("SELECT zone_id, overlay_optin FROM users WHERE id=?", (uid,)).fetchone()
        if not u or not u["overlay_optin"]:
            return None
        loc = to_local(now, u["zone_id"])
        today = loc.date()
        if c.execute("SELECT 1 FROM health_age_daily WHERE user_id=? AND local_date=? AND formula_v=?",
                     (uid, today.isoformat(), FORMULA_V)).fetchone():
            return None
        prof, rows, runs = _inputs(c, uid, today, u["zone_id"], now)
        yday = (today - timedelta(days=1)).isoformat()
        if loc.hour * 60 + loc.minute < COMPUTE_AFTER_MIN and len({r["row"] for r in rows if r["day"] == yday}) < 3:
            return None   # yesterday is not complete yet: wait (the tile keeps showing the newest stored snapshot)
        res = compute(prof, rows, runs, today)
        if not res["why"]:
            c.execute("INSERT OR IGNORE INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, "
                      "factors_json, computed_at) VALUES (?,?,?,?,?,?,?,?)",
                      (uid, today.isoformat(), FORMULA_V, res["chrono_age"], res["offset_y"], res["health_age"],
                       json.dumps(res["factors"], separators=(",", ":")), iso(now)))
            log.info("health age stored user=%s v=%s", uid, FORMULA_V)   # never the number
        return res


def tile(c, uid: str, today: date) -> tuple[dict | None, list[str]]:
    """GET /v1/overlay's health_age and why. The newest stored snapshot of this formula (today's when it passed)."""
    snap = c.execute("SELECT * FROM health_age_daily WHERE user_id=? AND formula_v=? AND local_date<=? ORDER BY local_date DESC LIMIT 1",
                     (uid, FORMULA_V, today.isoformat())).fetchone()
    if snap is None:
        u = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()
        prof, rows, runs = _inputs(c, uid, today, u["zone_id"] if u else "UTC",
                                   parse_iso(f"{today.isoformat()}T23:59:59Z"))
        last7 = {(today - timedelta(days=k)).isoformat() for k in range(1, 8)}
        return None, gates(prof, [r for r in rows if r["day"] in last7], runs, today)
    n = c.execute("SELECT COUNT(*) FROM health_age_daily WHERE user_id=? AND formula_v=?", (uid, FORMULA_V)).fetchone()[0]
    back = c.execute("SELECT offset_y FROM health_age_daily WHERE user_id=? AND formula_v=? AND local_date<=? "
                     "ORDER BY local_date DESC LIMIT 1",
                     (uid, FORMULA_V, (date.fromisoformat(snap["local_date"]) - timedelta(days=WINDOW_DAYS)).isoformat())).fetchone()
    return ({"value": snap["health_age"], "chrono_age": snap["chrono_age"], "offset_y": snap["offset_y"], "band_y": BAND_Y,
             "change_28d": round(snap["offset_y"] - back["offset_y"], 2) if back else None, "trend": n >= TREND_AFTER,
             "computed_on": snap["local_date"], "label": LABEL, "factors": json.loads(snap["factors_json"])}, [])


def tick(db_path: str, now: datetime, gate, held: str = "()") -> int:
    """Daily compute for every runner with the overlay on (the outbox loop calls this; once per local day per runner).
    `held`: service.replay_hold(now), so a runner under a coach replay is left alone."""
    with db.ro(db_path) as c:
        uids = [r["id"] for r in c.execute(f"SELECT id FROM users WHERE overlay_optin=1 AND id NOT IN {held}")]
        uids = [u for u in uids if gate(c, u) is None]
    n = 0
    for uid in uids:
        if ensure_today(db_path, uid, now) is not None:
            n += 1
    return n
