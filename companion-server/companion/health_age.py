"""Health Age v3 (formula_v=3). v1 is eng-review fitness-overlay-p1 "Health Age v1"; v2 is health-supreme-build S1, B1 and B2;
v3 repairs exercise volume (z13 = 2 x all running minutes a week, vigorous >6 MET per Arem 2015), wires strength from gym
sessions in overlay_activities, and allows today's row to recompute when an entering measured row has a newer night_at or
steps_at.

A lifestyle score against a population-median referent, NOT a clinical age. Each factor maps an input to years and is
clamped; a factor without input is MISSING, never zero. The fitness block is capped at |8| and multiplied by the 0.75 overlap
factor; habits are added without it; the total is clamped to +-10.

Factor table (v3). "7 nights" ends with the night that ended this morning; "7 days" (steps) ends yesterday.

  key        block    clamp (y)   minimum data
  vo2        fitness  -6 .. +6    the last VO2 sent, plus age and sex (`estimated` once it is over 90 days old)
  z13        fitness  -4 .. +4    any real run in 28 d (every type, treadmill included, with or without zones); 2 x run min/wk
  z45        fitness  -2 .. +2    a real run in 28 d with HR zones
  rhr        fitness  -2 .. +2    4 of 7 nights, each with coverage >= 60%
  steps      fitness  -1 .. +1    4 of 7 days
  strength   fitness  -2.5 .. 2.5 gym sessions in 28 d from overlay_activities, divided by weeks since first gym session on
                                  record (capped at 4 wk); missing until the first session is at least 7 d back or with none
  alcohol    habit     0 .. +3    one answer in 28 d
  sleep      habit     0 .. +0.6  one answer in 28 d; dropped when sleep_dur counts
  food       habit    -0.5 .. 0.5 one answer in 28 d
  hrv        habit    -1 .. +1    as rhr, plus 14 qualifying nights in the 28 before them (own baseline)
  sleep_dur  habit    -1.5 .. 1.5 4 of 7 nights, each with coverage >= 60%; sleep_min 0 = no night
  sleep_reg  habit    -3 .. +3    14 of 28 nights, each with coverage >= 60%

The v1 factors use years = 10*ln(HR); the v2/v3 measured ones use years = ln(HR)/0.085 (body-age-research.md).
The six measured keys appear in a reply only when measured rows or strength history exist: without them, the factors are the
six core keys.

Computed per local day and stored in health_age_daily (today's row of the current formula is recomputed if an entering
measured row has a newer night_at or steps_at; older days are never touched by the daily job). A new FORMULA_V starts a new
series and nothing is recomputed backwards by the daily job. Age and sex (B2, pending Ricki) are used ONLY through
`chrono_age_and_referent`: if it returns None the result is `health_age: null` and `offset_y` only (and VO2, which needs the
age/sex referent, is missing).
"""
from __future__ import annotations

import json
import logging
import math
from datetime import date, datetime, timedelta
from statistics import median
from typing import Any, Mapping, Sequence

from . import db, friend_norms
from .timeutil import iso, parse_iso, to_local

log = logging.getLogger("companion")

FORMULA_V = 3
LABEL = "lifestyle score, population-median referent"
BAND_Y = 3
WINDOW_DAYS = 28
VO2_FRESH_DAYS = 90   # older than this the VO2 still counts, marked `estimated`: it never drops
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
ALCOHOL_G = {"none": 0.0, "few": 20.0, "mod": 49.0, "lot": 60.0}

# (input, years) knots, linear between them, flat past the ends
Z13_KNOTS = ((0.0, 3.7), (75.0, 1.5), (150.0, 0.0), (450.0, -1.2))        # Arem 2015; moderate-eq min/wk (running = 2x vigorous)
Z45_KNOTS = ((0.0, 1.0), (10.0, 0.0), (30.0, -0.5), (75.0, -1.0))         # min/wk
ALC_KNOTS = ((0.0, 0.0), (100.0, 0.0), (200.0, 0.75), (350.0, 2.0), (450.0, 3.0))   # Wood; g/wk
# THE factor list: key -> (block, lowest years, highest years). Block membership and clamps are defined only here.
# v3 notes: z13 = exercise volume (2 x all running min/wk, any real run); z45 = Z4-5 min/wk from runs with zones only;
# strength = gym sessions/wk from overlay_activities (divided by weeks since first gym session, max 4, missing < 7 d).
FACTORS = {
    "vo2": ("fitness", -6.0, 6.0), "z13": ("fitness", -4.0, 4.0), "z45": ("fitness", -2.0, 2.0),
    "rhr": ("fitness", -2.0, 2.0), "steps": ("fitness", -1.0, 1.0), "strength": ("fitness", -2.5, 2.5),
    "alcohol": ("habit", 0.0, 3.0), "sleep": ("habit", 0.0, 0.6), "food": ("habit", -0.5, 0.5),
    "hrv": ("habit", -1.0, 1.0), "sleep_dur": ("habit", -1.5, 1.5), "sleep_reg": ("habit", -3.0, 3.0),
}
CLAMP = {k: (lo, hi) for k, (_, lo, hi) in FACTORS.items()}
FITNESS_KEYS = tuple(k for k, f in FACTORS.items() if f[0] == "fitness")
HABIT_KEYS = tuple(k for k, f in FACTORS.items() if f[0] == "habit")


def _years(hr: float) -> float:
    """The v2 conversion: ln(HR) / 0.085 (Gompertz slope)."""
    return math.log(hr) / 0.085


# PROVISIONAL: for review. (input, years) knots for the v2 measured factors. Sources are body-age-research.md (abstract-level
# only, nothing checked against full papers). Where it gives no number the knots just span the clamp.
PROVISIONAL_KNOTS = {
    # bpm, 7-night mean. Zhang CMAJ 2016: HR 1.09 per +10 bpm; 60 bpm neutral (WHOOP, men).
    "rhr": ((40.0, -2 * _years(1.09)), (60.0, 0.0), (80.0, 2 * _years(1.09))),
    # 7-night mean / own median before it. NO SOURCE: no wearable rMSSD norms exist ("use as trend only").
    "hrv": ((0.8, 1.0), (1.0, 0.0), (1.2, -1.0)),
    # minutes, 7-night mean. Cappuccio 2010: short sleep HR 1.12; neutral from 7 h; long sleep ignored.
    "sleep_dur": ((360.0, _years(1.12)), (420.0, 0.0)),
    # SD of the sleep midpoint in minutes. Clamp +-3: Windred, Sleep 2024 (UK Biobank, n=61k), all-cause HR 0.52-0.80 for the
    # four more regular quintiles against the least regular. The KNOTS have no source: it measures SRI, which midpoints
    # cannot give.
    "sleep_reg": ((0.0, -3.0), (60.0, 0.0), (120.0, 3.0)),
    # steps a day. Neutral 8,000 (WHOOP, younger adults). NO SOURCE for the slope.
    "steps": ((4000.0, 1.0), (8000.0, 0.0), (12000.0, -1.0)),
    # sessions a week. Momma BJSM 2022: HR 0.83-0.90, about -1.2 to -2.2 y; no extra credit above the neutral.
    "strength": ((0.0, 1.7), (2.0, 0.0)),
}
MEASURED_KEYS = ("rhr", "hrv", "sleep_dur", "sleep_reg", "steps", "strength")
MIN_COVERAGE = 60.0
HRV_BASELINE_MIN = 14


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
    mets = (float(vo2) - referent) / MET
    status = "ok" if (today - date.fromisoformat(as_of)).days <= VO2_FRESH_DAYS else "estimated"
    return {"key": "vo2", "years": _clamp("vo2", VO2_Y_PER_MET * mets), "status": status, "vo2_as_of": as_of}


def zone_factors(runs: Sequence[Mapping[str, Any]]) -> tuple[dict, dict]:
    """Exercise volume (z13) and high-intensity zone minutes (z45) per week over the 28-d window.
    Z13_KNOTS come from Arem 2015 (150 moderate = 75 vigorous = 7.5 MET-h/wk). Running is vigorous (>6 MET), so z13 takes
    2 x all running minutes a week across every real run in the window (every type, treadmill included, with or without zones).
    z45 stays as before: Z4-5 minutes a week from runs with zones only."""
    if not runs:
        return ({"key": "z13", "years": None, "status": "missing"}, {"key": "z45", "years": None, "status": "missing"})
    from .convo.touches import _zone_minutes
    weeks = WINDOW_DAYS / 7
    run_min = sum((r.get("duration_s") or 0) / 60.0 for r in runs)
    z13_f = {"key": "z13", "years": _clamp("z13", _interp(Z13_KNOTS, 2.0 * run_min / weeks)), "status": "ok"}
    z45 = 0.0
    has_zones = False
    for r in runs:
        z = _zone_minutes(r)
        if z:
            z45 += sum(v for k, v in z.items() if k >= 4)
            has_zones = True
    z45_f = ({"key": "z45", "years": _clamp("z45", _interp(Z45_KNOTS, z45 / weeks)), "status": "ok"}
             if has_zones else {"key": "z45", "years": None, "status": "missing"})
    return z13_f, z45_f


def strength_rate(starts: Sequence[datetime | str], now: datetime) -> float | None:
    """Gym sessions a week in the 28 days before `now`. Divided by weeks since the first gym session on record
    (capped at 4 weeks), and missing until that first session is at least 7 days back or with none on record.
    Returns 0.0 when sessions exist on record (>= 7 days back) but none fall in the 28-day window."""
    ts = [s if isinstance(s, datetime) else parse_iso(s) for s in starts if s is not None]
    ts = [t for t in ts if t <= now]
    if not ts:
        return None
    elapsed_days = (now - min(ts)).total_seconds() / 86400.0
    if elapsed_days < 7.0:
        return None
    weeks = min(elapsed_days / 7.0, WINDOW_DAYS / 7.0)
    since = now - timedelta(days=WINDOW_DAYS)
    in_window = sum(1 for t in ts if t >= since)
    return in_window / weeks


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


def merge_nights(rows: Sequence[Mapping[str, Any]]) -> dict[str, dict]:
    """overlay_measured rows -> day -> {field: value}, plus <field>_cov for the night values (the coverage of the row that
    supplied it). Field by field: a strap night value with coverage >= 60% beats Health Connect, a thinner one gives way to
    it (B3). Steps have no coverage, so the strap's always win. sleep_min 0 means no night: its sleep values are null."""
    def rank(r, night: bool) -> int:
        if r["source"] != "strap":
            return 1
        return 2 if not night or (r["coverage_pct"] or 0) >= MIN_COVERAGE else 0

    out: dict[str, dict] = {}
    for k in ("rhr", "hrv_ms", "sleep_min", "sleep_mid_min", "steps"):
        night = k != "steps"
        for r in sorted(rows, key=lambda r: rank(r, night)):   # the best comes last and wins
            if r[k] is None or (k in ("sleep_min", "sleep_mid_min") and r["sleep_min"] == 0):
                continue
            d = out.setdefault(r["day"], {})
            d[k] = r[k]
            if night:
                d[f"{k}_cov"] = r["coverage_pct"]
    return out


def _circular_sd_min(mins: Sequence[float]) -> float:
    """SD of clock times in minutes, so 23:50 and 00:10 are 20 minutes apart."""
    ang = [m / 1440 * 2 * math.pi for m in mins]
    mean = math.atan2(sum(map(math.sin, ang)), sum(map(math.cos, ang)))
    dev = [math.atan2(math.sin(a - mean), math.cos(a - mean)) for a in ang]
    return math.sqrt(sum(d * d for d in dev) / len(dev)) * 1440 / (2 * math.pi)


def _measured(key: str, x: float | None) -> dict:
    if x is None:
        return {"key": key, "years": None, "status": "missing"}
    return {"key": key, "years": _clamp(key, _interp(PROVISIONAL_KNOTS[key], x)), "status": "ok"}


def measured_factors(rows: Sequence[Mapping[str, Any]], today: date, strength_per_week: float | None = None) -> list[dict]:
    """The six measured factors (rhr, hrv, sleep_dur, sleep_reg, steps, strength)."""
    days = merge_nights(rows)

    def window(field: str, first: int, last: int, covered: bool = False) -> list[float]:
        out = []
        for k in range(first, last + 1):   # k = days before today
            d = days.get((today - timedelta(days=k)).isoformat(), {})
            if field in d and (not covered or (d.get(f"{field}_cov") or 0) >= MIN_COVERAGE):
                out.append(d[field])
        return out

    def mean(v: list[float], need: int = 4) -> float | None:
        return sum(v) / len(v) if len(v) >= need else None

    hrv = mean(window("hrv_ms", 0, 6, covered=True))
    base = window("hrv_ms", 7, 34, covered=True)
    ratio = hrv / median(base) if hrv is not None and len(base) >= HRV_BASELINE_MIN else None
    mids = window("sleep_mid_min", 0, 27, covered=True)
    return [_measured("rhr", mean(window("rhr", 0, 6, covered=True))),
            _measured("hrv", ratio),
            _measured("sleep_dur", mean(window("sleep_min", 0, 6, covered=True))),
            _measured("sleep_reg", _circular_sd_min(mids) if len(mids) >= 14 else None),
            _measured("steps", mean(window("steps", 1, 7))),
            _measured("strength", strength_per_week)]


def with_source(f: Mapping[str, Any]) -> dict:
    """B1: status stays ok | estimated | missing; where the value came from is the additive `source`."""
    if f["years"] is None:
        return dict(f)
    if f["key"] in HABIT_KEYS and f["key"] not in MEASURED_KEYS:
        src = "self"
    elif f["key"] == "vo2" or f["status"] == "estimated":
        src = "estimate"
    else:
        src = "measured"
    return {**f, "source": src}


def combine(factors: Sequence[Mapping[str, Any]]) -> float:
    fit = sum(f["years"] for f in factors if f["key"] in FITNESS_KEYS and f["years"] is not None)
    fit = min(max(fit, -FITNESS_CAP), FITNESS_CAP) * OVERLAP
    hab = sum(f["years"] for f in factors if f["key"] in HABIT_KEYS and f["years"] is not None)
    return min(max(fit + hab, -TOTAL_CAP), TOTAL_CAP)


def _valid_measured_sleep_days(measured: Sequence[Mapping[str, Any]]) -> set[str]:
    """Days where a measured night (coverage >= 60%) satisfies the sleep gate (P0-2)."""
    days: set[str] = set()
    for n in measured:
        if n.get("sleep_min") is not None and (n.get("coverage_pct") or 0) >= MIN_COVERAGE:
            days.add(n["day"])
    return days


def gates(profile: Mapping[str, Any] | None, habit_rows_7: Sequence[Mapping[str, Any]], runs_28: Sequence[Any],
          today: date, measured: Sequence[Mapping[str, Any]] = (),
          sleep_night_days: set[str] | frozenset[str] = frozenset()) -> list[str]:
    """What still blocks the first number: need_profile, need_vo2, need_answers, need_run. [] = a number may be shown."""
    why = []
    p = profile or {}
    if chrono_age_and_referent(profile, today) is None:
        why.append("need_profile")   # no birth year or sex: no referent, so no VO2 term; the series must not start without it
    if p.get("vo2") is None or p.get("vo2_as_of") is None:
        why.append("need_vo2")
    by_day: dict[str, set[str]] = {}
    for r in habit_rows_7:
        by_day.setdefault(r["day"], set()).add(r["row"])
    measured_sleep = _valid_measured_sleep_days(measured)
    answered_days = 0
    for d_str, rows in by_day.items():
        has_food = "food" in rows
        has_alc = "alcohol" in rows
        # The sleep answer of day D is the night after it, so the night that ENDS on D+1 stands in for it. One night, one day.
        next_day = (date.fromisoformat(d_str) + timedelta(days=1)).isoformat()
        has_sleep = ("sleep" in rows) or (next_day in measured_sleep) or (next_day in sleep_night_days)
        if has_food and has_alc and has_sleep:
            answered_days += 1
    if answered_days < MIN_ANSWERED_OF_7:
        why.append("need_answers")
    if not runs_28:
        why.append("need_run")
    return why


def compute(profile: Mapping[str, Any] | None, habit_rows: Sequence[Mapping[str, Any]], runs: Sequence[Mapping[str, Any]],
            today: date, measured: Sequence[Mapping[str, Any]] = (),
            strength_per_week: float | None = None,
            sleep_night_days: set[str] | frozenset[str] = frozenset()) -> dict:
    """Pure: everything one day's snapshot needs. habit_rows: the 28 days [today-28, today-1], cleared dropped. measured:
    overlay_measured rows [today-34, today]. strength_per_week: gym sessions/wk from strength_rate(), or None."""
    ref = chrono_age_and_referent(profile, today)
    chrono, referent = (ref if ref is not None else (None, None))
    z13, z45 = zone_factors(runs)
    factors = [vo2_factor(profile, referent, today), z13, z45, *habit_factors(habit_rows)]
    if measured or strength_per_week is not None:
        extra = measured_factors(measured, today, strength_per_week=strength_per_week)
        if any(f["key"] == "sleep_dur" and f["years"] is not None for f in extra):
            factors = [f for f in factors if f["key"] != "sleep"]   # a measured night replaces the self-report
        factors += extra
    offset = combine(factors)
    last7 = {(today - timedelta(days=k)).isoformat() for k in range(1, 8)}
    why = gates(profile, [r for r in habit_rows if r["day"] in last7], runs, today,
                measured=measured, sleep_night_days=sleep_night_days)
    return {"chrono_age": chrono, "offset_y": round(offset, 2),
            "health_age": round(chrono + offset, 1) if chrono is not None else None,
            "factors": [with_source({**f, "years": None if f["years"] is None else round(f["years"], 2)}) for f in factors],
            "why": why}


# ------------------------------------------------------------------------------------------------- storage
def _merge_habit_rows(c, uid: str, lo: str, hi: str) -> tuple[list[dict], set[str]]:
    """Merge daily_habits with habit_entries using the B3 same-bucket conflict rule (preserves 'mod' 49g over coarse 'lot')."""
    from . import habit_score as hs

    leg_by_key: dict[tuple[str, str], dict] = {}
    for r in c.execute(
        "SELECT day, row, value, edited_at, source FROM daily_habits WHERE user_id=? AND day>=? AND day<=?",
        (uid, lo, hi),
    ):
        leg_by_key[(r["day"], r["row"])] = dict(r)

    v2_by_key: dict[tuple[str, str], dict] = {}
    sleep_night_days: set[str] = set()
    if c.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='habit_entries'").fetchone():
        for r in c.execute(
            "SELECT day, pillar, value, edited_at, source FROM habit_entries WHERE user_id=? AND day>=? AND day<=?",
            (uid, lo, hi),
        ):
            if r["pillar"] == "sleep_night" and r["value"] != hs.CLEARED:
                sleep_night_days.add(r["day"])
            elif r["pillar"] in ("nutrition", "alcohol"):
                v2_by_key[(r["day"], r["pillar"])] = dict(r)

    out: list[dict] = []
    # Legacy sleep rows stay untouched for self-report sleep factor when no strap data exists
    for (d, row), r in leg_by_key.items():
        if row == "sleep" and r["value"] != "cleared":
            out.append({"day": d, "row": "sleep", "value": r["value"]})

    # Nutrition / food and alcohol resolved across habit_entries and daily_habits
    all_days = {d for d, _ in leg_by_key} | {d for d, _ in v2_by_key}
    for d in sorted(all_days):
        nut_val, _, _ = hs.resolve_effective_pillar("nutrition", v2_by_key.get((d, "nutrition")), leg_by_key.get((d, "food")))
        if nut_val is not None:
            out.append({"day": d, "row": "food", "value": "yes" if nut_val == "clean" else "no"})
        alc_val, _, _ = hs.resolve_effective_pillar("alcohol", v2_by_key.get((d, "alcohol")), leg_by_key.get((d, "alcohol")))
        if alc_val is not None:
            out.append({"day": d, "row": "alcohol", "value": alc_val})
    return out, sleep_night_days


def _inputs(c, uid: str, today: date, zone_id: str, now: datetime):
    prof = c.execute("SELECT birth_year, sex, vo2, vo2_method, vo2_as_of FROM overlay_profile WHERE user_id=?", (uid,)).fetchone()
    lo, hi = (today - timedelta(days=WINDOW_DAYS)).isoformat(), (today - timedelta(days=1)).isoformat()
    rows, _sleep_night_days = _merge_habit_rows(c, uid, lo, hi)
    since = iso(now - timedelta(days=WINDOW_DAYS))
    # every real run in the window, a late upload (stale=1) included; a run the coach replay created (real_upload=0) is not one
    runs = [dict(r) for r in c.execute("SELECT type, duration_s, zone_min, start_utc, zone_id FROM runs WHERE user_id=? AND start_utc>=? "
                                       "AND start_utc<=? AND COALESCE(real_upload, 1)=1", (uid, since, iso(now)))]
    return (dict(prof) if prof else None), rows, runs


def _gym_starts(c, uid: str, now: datetime) -> list[str]:
    return [r["start_utc"] for r in c.execute(
        "SELECT start_utc FROM overlay_activities "
        "WHERE user_id=? AND kind='gym' AND deleted_at IS NULL AND start_utc IS NOT NULL AND start_utc<=?",
        (uid, iso(now)),
    )]


def _nights(c, uid: str, today: date) -> list[dict]:
    return [dict(r) for r in c.execute(
        "SELECT day, source, rhr, hrv_ms, sleep_min, sleep_mid_min, steps, coverage_pct, night_at, steps_at "
        "FROM overlay_measured WHERE user_id=? AND day>=? AND day<=?",
        (uid, (today - timedelta(days=34)).isoformat(), today.isoformat()),
    )]


def _parse_ts(ts: str | None) -> datetime | None:
    if not ts:
        return None
    try:
        return parse_iso(ts)
    except (TypeError, ValueError):
        return None


def _has_newer_measured(nights: Sequence[Mapping[str, Any]], today: date, computed_at: str) -> tuple[bool, datetime | None]:
    """True when any measured row entering today's snapshot has night_at or steps_at newer than `computed_at`.
    Night values enter from [today-34, today]; steps enter from [today-7, today-1]."""
    base = _parse_ts(computed_at)
    night_lo, night_hi = (today - timedelta(days=34)).isoformat(), today.isoformat()
    steps_lo, steps_hi = (today - timedelta(days=7)).isoformat(), (today - timedelta(days=1)).isoformat()
    found = False
    newest: datetime | None = None
    for n in nights:
        day = n["day"]
        cands = []
        if night_lo <= day <= night_hi and n.get("night_at"):
            cands.append(n["night_at"])
        if steps_lo <= day <= steps_hi and n.get("steps_at"):
            cands.append(n["steps_at"])
        for ts in cands:
            dt = _parse_ts(ts)
            is_newer = (dt > base) if (base is not None and dt is not None) else (ts > computed_at)
            if is_newer:
                found = True
                if dt is not None and (newest is None or dt > newest):
                    newest = dt
    return found, newest


def ensure_today(db_path: str, uid: str, now: datetime) -> dict | None:
    """Compute and store today's snapshot once (or recompute today's row of this formula when an entering measured row has
    night_at or steps_at newer than its computed_at), if the first-number gates pass. Older days are never touched."""
    with db.tx(db_path) as c:
        u = c.execute("SELECT zone_id, overlay_optin FROM users WHERE id=?", (uid,)).fetchone()
        if not u or not u["overlay_optin"]:
            return None
        loc = to_local(now, u["zone_id"])
        today = loc.date()
        existing = c.execute("SELECT computed_at FROM health_age_daily WHERE user_id=? AND local_date=? AND formula_v=?",
                             (uid, today.isoformat(), FORMULA_V)).fetchone()
        nights = _nights(c, uid, today)
        stamp = now
        if existing is not None:
            needs_update, newest = _has_newer_measured(nights, today, existing["computed_at"])
            if not needs_update:
                return None
            if newest is not None and newest > stamp:
                stamp = newest
        prof, rows, runs = _inputs(c, uid, today, u["zone_id"], now)
        lo_m, hi_m = (today - timedelta(days=WINDOW_DAYS)).isoformat(), today.isoformat()   # last night is stored under today
        _, sleep_night_days = _merge_habit_rows(c, uid, lo_m, hi_m)
        if existing is None and loc.hour * 60 + loc.minute < COMPUTE_AFTER_MIN:
            if c.execute("SELECT 1 FROM devices WHERE user_id=? AND app='health' AND instr(token_hash, ':')=0", (uid,)).fetchone():
                # a hub runner waits for last night's upload (B2); the habit rows alone must not freeze the day
                ready = any(n["day"] == today.isoformat() and any(n[k] is not None for k in ("rhr", "hrv_ms", "sleep_min"))
                            for n in nights)
            else:
                yday = (today - timedelta(days=1)).isoformat()
                y_rows = {r["row"] for r in rows if r["day"] == yday}
                meas_days = _valid_measured_sleep_days(nights)
                has_sleep = ("sleep" in y_rows) or (today.isoformat() in meas_days) or (today.isoformat() in sleep_night_days)
                ready = ("food" in y_rows) and ("alcohol" in y_rows) and has_sleep
            if not ready:
                return None   # wait (the tile keeps showing the newest stored snapshot)
        strength = strength_rate(_gym_starts(c, uid, now), now)
        res = compute(prof, rows, runs, today, nights, strength_per_week=strength, sleep_night_days=sleep_night_days)
        if not res["why"]:
            c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, "
                      "factors_json, computed_at, estimated) VALUES (?,?,?,?,?,?,?,?,0) "
                      "ON CONFLICT(user_id, local_date, formula_v) DO UPDATE SET "
                      "chrono_age=excluded.chrono_age, offset_y=excluded.offset_y, health_age=excluded.health_age, "
                      "factors_json=excluded.factors_json, computed_at=excluded.computed_at, estimated=0",
                      (uid, today.isoformat(), FORMULA_V, res["chrono_age"], res["offset_y"], res["health_age"],
                       json.dumps(res["factors"], separators=(",", ":")), iso(stamp)))
            log.info("health age stored user=%s v=%s", uid, FORMULA_V)   # never the number
        return res


def tile(c, uid: str, today: date) -> tuple[dict | None, list[str]]:
    """GET /v1/overlay's health_age and why. The newest stored non-estimated snapshot of this formula."""
    snap = c.execute("SELECT * FROM health_age_daily WHERE user_id=? AND formula_v=? AND estimated=0 AND local_date<=? "
                     "ORDER BY local_date DESC LIMIT 1",
                     (uid, FORMULA_V, today.isoformat())).fetchone()
    if snap is None:
        u = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()
        prof, rows, runs = _inputs(c, uid, today, u["zone_id"] if u else "UTC",
                                   parse_iso(f"{today.isoformat()}T23:59:59Z"))
        nights = _nights(c, uid, today)
        lo_m, hi_m = (today - timedelta(days=WINDOW_DAYS)).isoformat(), today.isoformat()   # last night is stored under today
        _, sleep_night_days = _merge_habit_rows(c, uid, lo_m, hi_m)
        last7 = {(today - timedelta(days=k)).isoformat() for k in range(1, 8)}
        return None, gates(prof, [r for r in rows if r["day"] in last7], runs, today,
                           measured=nights, sleep_night_days=sleep_night_days)
    n = c.execute("SELECT COUNT(*) FROM health_age_daily WHERE user_id=? AND formula_v=? AND estimated=0",
                  (uid, FORMULA_V)).fetchone()[0]
    back = c.execute("SELECT offset_y FROM health_age_daily WHERE user_id=? AND formula_v=? AND estimated=0 AND local_date<=? "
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
