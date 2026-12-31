"""Longevity-calibrated Daily Habit Score (0-100), formula_v = 1.

Locked specification (card b_204fd303cd9c + Claude cross-engine review CLEAR):
- Formula: round(Base(Exercise 30 + Sleep 28 + Nutrition 24 + Sugar 18) * M_alcohol)
  with convex alcohol multipliers: none 1.00, few (1-2) 0.85, mod (3-4) 0.58, lot (5+) 0.30.
- 04:00 AM local day rollover; editable window [H-3 .. H] (4 days including current habit day).
- Earned rest neutral: >=3 distinct workout days in [D-6..D-1], <2 neutral rest days in [D-6..D-1],
  <2 consecutive neutral rest days before D. Walking on an earned day is monotonic (walk >= rest).
- Auto-pull Sleep (overlay_measured, judged by coverage_pct >= 60% so very short nights score 0/28)
  and Exercise (runs >= 600s, active overlay_activities, strain >= 10 / steps >= 7500 / strain >= 6),
  with a 1-tap manual override on exercise. A measured night always counts, so days can be compared; the sleep_night
  tap is kept and only counts on a day without a usable night.
- Backward-compatible additive storage (habit_entries, habit_entries_ops, habit_score_daily):
  * Never mutates daily_habits CHECK constraints.
  * Never reads legacy daily_habits.sleep (which means "night after day D").
  * Projects nutrition/alcohol writes into daily_habits with legacy-safe source ('deck' -> 'health').
  * Resolves newer legacy edits/clears by edited_at using coarse-bucket conflict rules.
  * Lazily finalizes past provisional days on read and on the worker tick after 04:00 local.

Health values are never logged and never placed in model prompts.
"""
from __future__ import annotations

import json
import logging
import math
from dataclasses import dataclass
from datetime import date, datetime, timedelta
from statistics import median
from typing import Any, Literal, Mapping, Sequence

from . import db
from .timeutil import iso, now_utc, parse_iso, to_local

log = logging.getLogger("companion")

FORMULA_V = 1
ROLLOVER_HOUR = 4
EDIT_BACK_DAYS_V2 = 3  # editable v2 window: [H-3 .. H]
HISTORY_DEFAULT_DAYS = 30
HISTORY_MAX_DAYS = 183
WARM_MAX_DAYS = 730
STATS_DAYS = 90   # the green streak counts up to this many days
CLEARED = "cleared"

WEIGHTS: dict[str, float] = {
    "exercise": 30.0,
    "sleep": 28.0,
    "nutrition": 24.0,
    "sugar": 18.0,
}

PILLARS: tuple[str, ...] = ("alcohol", "nutrition", "sugar", "sleep_night", "exercise")

PILLAR_VALUES: dict[str, frozenset[str]] = {
    "alcohol": frozenset({"none", "few", "mod", "lot"}),
    "nutrition": frozenset({"clean", "mixed", "poor"}),
    "sugar": frozenset({"none", "little", "lot"}),
    "sleep_night": frozenset({"great", "okay", "poor"}),
    "exercise": frozenset({"workout", "active", "rest", "none"}),
}

NUTRITION_FRAC: dict[str, float] = {
    "clean": 1.00,
    "yes": 1.00,
    "mixed": 14.0 / 24.0,
    "no": 14.0 / 24.0,
    "poor": 0.00,
}
SUGAR_FRAC: dict[str, float] = {
    "none": 1.00,
    "little": 10.0 / 18.0,
    "lot": 0.00,
}
# B2: legacy 'yes'/'no' sleep aliases are strictly forbidden here.
SLEEP_MANUAL_FRAC: dict[str, float] = {
    "great": 1.00,
    "okay": 17.0 / 28.0,
    "poor": 0.00,
}
EXERCISE_FRAC: dict[str, float] = {
    "workout": 1.00,
    "active": 24.0 / 30.0,
    "none": 0.00,
}
ALCOHOL_MULT: dict[str, float] = {
    "none": 1.00,
    "few": 0.85,
    "mod": 0.58,
    "lot": 0.30,
}

GREEN_MIN = 75
AMBER_MIN = 50
MIN_COVERAGE = 60.0
MIN_WORKOUT_DAYS_FOR_REST = 3
MAX_NEUTRAL_REST_PER_7D = 2
MAX_CONSECUTIVE_REST = 2
MIN_RUN_DURATION_S = 600
STRAIN_WORKOUT_MIN = 10.0
STRAIN_ACTIVE_MIN = 6.0
STEPS_ACTIVE_MIN = 7500


# ---------------------------------------------------------------------------
# Pure time, band, projection, and scoring helpers
# ---------------------------------------------------------------------------
def habit_today(zone_id: str | None, now: datetime) -> date:
    """Local habit day with 04:00 AM rollover (so 01:00 AM taps land on the evening that just happened)."""
    return (to_local(now, zone_id) - timedelta(hours=ROLLOVER_HOUR)).date()


def editable_days_v2(h_today: date) -> list[date]:
    """Editable v2 days: [H-3 .. H], oldest first."""
    return [h_today - timedelta(days=k) for k in range(EDIT_BACK_DAYS_V2, -1, -1)]


def band_of(score: int | None) -> str:
    if score is None:
        return "none"
    if score >= GREEN_MIN:
        return "green"
    if score >= AMBER_MIN:
        return "amber"
    return "red"


def project_to_legacy(pillar: str, value: str | None) -> tuple[str, str | None] | None:
    """Map a v2 habit_entries (pillar, value) to legacy daily_habits (row, value), or None if not projected."""
    if pillar == "nutrition":
        if value is None or value == CLEARED:
            return ("food", None)
        return ("food", "yes" if value == "clean" else "no")
    if pillar == "alcohol":
        if value is None or value == CLEARED:
            return ("alcohol", None)
        return ("alcohol", "lot" if value == "mod" else value)
    # sugar, sleep_night, exercise never project into daily_habits (B2: sleep_night stays isolated from sleep).
    return None


def legacy_source_of(source: str) -> str:
    """Project source into daily_habits' CHECK ('run','gym','health','telegram') without violating B1."""
    return "health" if source == "deck" else source


def coarse_bucket(pillar: str, value: str | None) -> str:
    """Coarse legacy bucket for bidirectional conflict resolution (B3)."""
    if value is None or value == CLEARED:
        return CLEARED
    if pillar == "nutrition":
        return "yes" if value in ("clean", "yes") else "no"
    if pillar == "alcohol":
        return "lot" if value in ("mod", "lot") else value
    return value


def resolve_effective_pillar(
    pillar: str,
    v2_row: Mapping[str, Any] | None,
    legacy_row: Mapping[str, Any] | None,
) -> tuple[str | None, str | None, str | None]:
    """Resolve (effective_value, source, edited_at) across habit_entries and daily_habits (B3).

    - Never accepts daily_habits.sleep (callers must only pass legacy_row for nutrition/food and alcohol).
    - A newer legacy edit to a DIFFERENT coarse bucket, or a clear, supersedes habit_entries by edited_at.
    - A legacy edit in the SAME coarse bucket never downgrades a detailed habit_entries value (e.g. mod -> lot, poor -> no).
    """
    if pillar not in ("nutrition", "alcohol"):
        legacy_row = None

    def _norm_legacy(val: str) -> str | None:
        if val == CLEARED:
            return None
        if pillar == "nutrition":
            return "clean" if val == "yes" else ("mixed" if val == "no" else None)
        if pillar == "alcohol":
            return val if val in ("none", "few", "lot") else None
        return None

    if v2_row is None and legacy_row is None:
        return None, None, None

    if v2_row is None:
        assert legacy_row is not None
        val = _norm_legacy(legacy_row["value"])
        return val, legacy_row["source"], legacy_row["edited_at"]

    v2_val = None if v2_row["value"] == CLEARED else v2_row["value"]
    if legacy_row is None:
        return v2_val, v2_row["source"], v2_row["edited_at"]

    if legacy_row["edited_at"] > v2_row["edited_at"]:
        if legacy_row["value"] == CLEARED:
            return None, legacy_row["source"], legacy_row["edited_at"]
        if coarse_bucket(pillar, legacy_row["value"]) != coarse_bucket(pillar, v2_row["value"]):
            return _norm_legacy(legacy_row["value"]), legacy_row["source"], legacy_row["edited_at"]
        # Same coarse bucket: keep the more granular v2 value.
    return v2_val, v2_row["source"], v2_row["edited_at"]


def circular_median_min(mins: Sequence[float]) -> float:
    ang = [m / 1440.0 * 2.0 * math.pi for m in mins]
    mean_a = math.atan2(sum(math.sin(a) for a in ang), sum(math.cos(a) for a in ang))
    diffs = [math.atan2(math.sin(a - mean_a), math.cos(a - mean_a)) for a in ang]
    med_a = mean_a + median(diffs)
    return (med_a / (2.0 * math.pi) * 1440.0) % 1440.0


def circular_diff_min(a: float, b: float) -> float:
    d = abs(a - b) % 1440.0
    return min(d, 1440.0 - d)


def sleep_auto_points(
    sleep_min: float | None,
    midpoint_dev_min: float | None = None,
    coverage_pct: float | None = 100.0,
) -> float | None:
    """Objective sleep score (0..28 pts) from strap/HC night ending morning of day D.

    P1-3: judge validity by coverage_pct >= 60%, NOT a 120-min floor.
    Very short nights (e.g. 90 min at 99% coverage) score 0/28 instead of vanishing.
    """
    if sleep_min is None or coverage_pct is None or coverage_pct < MIN_COVERAGE:
        return None
    if 420.0 <= sleep_min <= 540.0:
        dur_frac = 1.0
    elif sleep_min < 420.0:
        dur_frac = max(0.0, (sleep_min - 255.0) / (420.0 - 255.0))
    else:
        over_h = (sleep_min - 540.0) / 60.0
        dur_frac = max(0.72, 1.0 - 0.10 * over_h)

    if midpoint_dev_min is None or sleep_min < 120.0:
        return WEIGHTS["sleep"] * dur_frac

    reg_frac = 1.0 if midpoint_dev_min <= 30.0 else max(0.0, (90.0 - midpoint_dev_min) / 60.0)
    return 22.0 * dur_frac + 6.0 * reg_frac


def is_earned_rest(
    distinct_workout_days_6d: int,
    neutral_rest_days_6d: int,
    consecutive_rest_days: int,
) -> bool:
    """D3 & P0-4: >=3 distinct workout days in prior 6d, <2 neutral rest days in prior 6d, <2 consecutive rest days."""
    return (
        distinct_workout_days_6d >= MIN_WORKOUT_DAYS_FOR_REST
        and neutral_rest_days_6d < MAX_NEUTRAL_REST_PER_7D
        and consecutive_rest_days < MAX_CONSECUTIVE_REST
    )


def resolve_auto_exercise(
    *,
    has_logged_workout: bool,
    strain: float | None,
    steps: int | None,
    day_closed: bool,
    earned_rest_ok: bool,
) -> str | None:
    """Deterministic Exercise auto-resolver (P0-4 & P0-5)."""
    if has_logged_workout or (strain is not None and strain >= STRAIN_WORKOUT_MIN):
        return "workout"
    if (steps is not None and steps >= STEPS_ACTIVE_MIN) or (strain is not None and strain >= STRAIN_ACTIVE_MIN):
        return "active"
    if not day_closed:
        return None
    return "rest" if earned_rest_ok else "none"


@dataclass(frozen=True)
class DayInput:
    nutrition: str | None = None
    sugar: str | None = None
    alcohol: str | None = None
    sleep_manual: str | None = None  # great | okay | poor | None (NEVER daily_habits.sleep)
    sleep_min: float | None = None
    sleep_mid_dev: float | None = None
    sleep_cov: float | None = None
    exercise: str | None = None      # workout | active | rest | none | None
    distinct_workout_days_6d: int = 0
    neutral_rest_days_6d: int = 0
    consecutive_rest_days: int = 0
    day_closed: bool = True


@dataclass(frozen=True)
class ScoreResult:
    score: int | None
    band: str
    status: Literal["final", "provisional", "incomplete", "unlogged"]
    base_score: float | None
    alcohol_mult: float
    logged_pillars: int
    total_pillars: int
    used_neutral_rest: bool
    parts: dict[str, float | None]


def score_day(inp: DayInput) -> ScoreResult:
    """Compute 0-100 Daily Habit Score satisfying all locked D1-D4 + P0/P1 invariants."""
    manual_logged = sum(x is not None for x in (inp.nutrition, inp.sugar, inp.alcohol))

    if inp.sleep_manual is not None and inp.sleep_manual not in SLEEP_MANUAL_FRAC:
        raise ValueError(f"unsupported sleep_night value: {inp.sleep_manual}")
    sleep_pts = sleep_auto_points(inp.sleep_min, inp.sleep_mid_dev, inp.sleep_cov)
    if sleep_pts is None and inp.sleep_manual is not None:   # no usable night: his own answer, never a silent zero
        sleep_pts = WEIGHTS["sleep"] * SLEEP_MANUAL_FRAC[inp.sleep_manual]

    nut_pts = None if inp.nutrition is None else WEIGHTS["nutrition"] * NUTRITION_FRAC[inp.nutrition]
    sug_pts = None if inp.sugar is None else WEIGHTS["sugar"] * SUGAR_FRAC[inp.sugar]

    earned = is_earned_rest(
        inp.distinct_workout_days_6d,
        inp.neutral_rest_days_6d,
        inp.consecutive_rest_days,
    )

    if manual_logged == 0:
        return ScoreResult(
            score=None,
            band="none",
            status="unlogged",
            base_score=None,
            alcohol_mult=1.0,
            logged_pillars=(1 if sleep_pts is not None else 0) + (1 if inp.exercise is not None else 0),
            total_pillars=5,
            used_neutral_rest=False,
            parts={
                "exercise": None,
                "sleep": None if sleep_pts is None else round(sleep_pts, 1),
                "nutrition": None,
                "sugar": None,
            },
        )

    non_alc_present = any(x is not None for x in (sleep_pts, nut_pts, sug_pts, inp.exercise))
    if not non_alc_present and inp.alcohol == "none":
        return ScoreResult(
            score=None,
            band="none",
            status="unlogged",
            base_score=None,
            alcohol_mult=1.0,
            logged_pillars=1,
            total_pillars=5,
            used_neutral_rest=False,
            parts={"exercise": None, "sleep": None, "nutrition": None, "sugar": None},
        )

    ex_pts: float | None = None
    ex_excluded = False
    used_neutral_rest = False

    def compute_base(include_ex: bool, ex_val: float | None) -> float:
        items = (
            (ex_val, WEIGHTS["exercise"], include_ex),
            (sleep_pts, WEIGHTS["sleep"], True),
            (nut_pts, WEIGHTS["nutrition"], True),
            (sug_pts, WEIGHTS["sugar"], True),
        )
        p_sum = sum(v for v, _w, act in items if act and v is not None)
        w_sum = sum(w for v, w, act in items if act and v is not None)
        return 80.0 if w_sum == 0.0 else 100.0 * (p_sum / w_sum)

    if inp.exercise == "workout":
        ex_pts = WEIGHTS["exercise"]
        base_100 = compute_base(True, ex_pts)
    elif inp.exercise == "active":
        ex_pts = WEIGHTS["exercise"] * EXERCISE_FRAC["active"]
        with_ex = compute_base(True, ex_pts)
        if earned:
            without_ex = compute_base(False, None)
            if without_ex > with_ex:
                base_100 = without_ex
                ex_excluded = True
                used_neutral_rest = True
            else:
                base_100 = with_ex
        else:
            base_100 = with_ex
    elif inp.exercise == "rest":
        if earned:
            ex_excluded = True
            used_neutral_rest = True
            base_100 = compute_base(False, None)
        else:
            ex_pts = 0.0
            base_100 = compute_base(True, ex_pts)
    elif inp.exercise == "none":
        ex_pts = 0.0
        base_100 = compute_base(True, ex_pts)
    else:
        base_100 = compute_base(False, None)

    mult = ALCOHOL_MULT[inp.alcohol] if inp.alcohol is not None else 1.0
    raw = base_100 * mult
    score = max(0, min(100, math.floor(raw + 0.5)))

    all_present = (manual_logged == 3) and (sleep_pts is not None) and (ex_pts is not None or ex_excluded)
    if not inp.day_closed:
        status: Literal["final", "provisional", "incomplete", "unlogged"] = "provisional"
    elif all_present:
        status = "final"
    else:
        status = "incomplete"

    logged_n = manual_logged + (1 if sleep_pts is not None else 0) + (1 if (ex_pts is not None and not ex_excluded) else 0)
    total_n = 4 if ex_excluded else 5

    return ScoreResult(
        score=score,
        band=band_of(score),
        status=status,
        base_score=round(base_100, 1),
        alcohol_mult=mult,
        logged_pillars=logged_n,
        total_pillars=total_n,
        used_neutral_rest=used_neutral_rest,
        parts={
            "exercise": None if ex_pts is None else round(ex_pts, 1),
            "sleep": None if sleep_pts is None else round(sleep_pts, 1),
            "nutrition": None if nut_pts is None else round(nut_pts, 1),
            "sugar": None if sug_pts is None else round(sug_pts, 1),
        },
    )


# ---------------------------------------------------------------------------
# Database read / compute / write helpers (single source of truth)
# ---------------------------------------------------------------------------
def _fmt_sleep(sleep_min: float | None) -> str | None:
    if sleep_min is None:
        return None
    m = max(0, math.floor(sleep_min + 0.5))
    return f"{m // 60}h{m % 60:02d}"


def _load_measured(c: Any, uid: str, lo: date, hi: date) -> dict[str, dict[str, Any]]:
    """Load overlay_measured rows for [lo..hi], preferring valid strap rows (>=60% coverage) over health_connect."""
    by_day: dict[str, list[dict[str, Any]]] = {}
    for r in c.execute(
        "SELECT day, source, sleep_min, sleep_mid_min, steps, coverage_pct "
        "FROM overlay_measured WHERE user_id=? AND day>=? AND day<=?",
        (uid, lo.isoformat(), hi.isoformat()),
    ):
        by_day.setdefault(r["day"], []).append(dict(r))

    out: dict[str, dict[str, Any]] = {}
    for d, rows in by_day.items():
        # Pick best sleep row (strap with cov>=60 beats health_connect beats low-cov strap)
        def _sleep_rank(r: dict[str, Any]) -> int:
            if r["sleep_min"] is None:
                return -1
            cov = r["coverage_pct"] if r["coverage_pct"] is not None else 0.0
            if r["source"] == "strap" and cov >= MIN_COVERAGE:
                return 3
            if r["source"] == "health_connect" and cov >= MIN_COVERAGE:
                return 2
            return 1

        sleep_best = max(rows, key=_sleep_rank)
        steps_rows = [r for r in rows if r["steps"] is not None]
        steps_best = max(steps_rows, key=lambda r: 2 if r["source"] == "strap" else 1) if steps_rows else None
        out[d] = {
            "sleep_min": sleep_best["sleep_min"] if _sleep_rank(sleep_best) >= 1 else None,
            "sleep_mid_min": sleep_best["sleep_mid_min"] if _sleep_rank(sleep_best) >= 1 else None,
            "coverage_pct": sleep_best["coverage_pct"] if _sleep_rank(sleep_best) >= 1 else None,
            "sleep_source": sleep_best["source"] if _sleep_rank(sleep_best) >= 1 else None,
            "steps": steps_best["steps"] if steps_best else None,
        }
    return out


def _load_vitals(c: Any, uid: str, lo: date, hi: date) -> dict[str, dict[str, float]]:
    out: dict[str, dict[str, float]] = {}
    for r in c.execute(
        "SELECT day, metric, value FROM overlay_vitals "
        "WHERE user_id=? AND day>=? AND day<=? AND metric='strain' AND value IS NOT NULL",
        (uid, lo.isoformat(), hi.isoformat()),
    ):
        out.setdefault(r["day"], {})[r["metric"]] = float(r["value"])
    return out


def _load_workouts(c: Any, uid: str, zone_id: str | None, lo: date, hi: date) -> dict[str, list[str]]:
    """Map day ISO -> list of workout labels ('Run', 'Gym', activity kind) for logged workouts in [lo..hi]."""
    out: dict[str, list[str]] = {}
    # Buffer UTC window by +/-1 day to cover all IANA timezones cleanly.
    since_utc = f"{(lo - timedelta(days=1)).isoformat()}T00:00:00Z"
    until_utc = f"{(hi + timedelta(days=2)).isoformat()}T00:00:00Z"

    for r in c.execute(
        "SELECT start_utc, zone_id, duration_s, type, session_name FROM runs "
        "WHERE user_id=? AND start_utc>=? AND start_utc<=? AND COALESCE(real_upload, 1)=1",
        (uid, since_utc, until_utc),
    ):
        if (r["duration_s"] or 0) < MIN_RUN_DURATION_S:
            continue
        try:
            d = habit_today(r["zone_id"] or zone_id, parse_iso(r["start_utc"]))   # 01:00 belongs to the evening before
        except (TypeError, ValueError):
            continue
        if lo <= d <= hi:
            mins = max(1, round((r["duration_s"] or 0) / 60))
            label = r["session_name"] or (f"{r['type'].title()} {mins}m" if r["type"] else f"Run {mins}m")
            out.setdefault(d.isoformat(), []).append(label)

    for r in c.execute(
        "SELECT start_utc, end_utc, kind FROM overlay_activities "
        "WHERE user_id=? AND deleted_at IS NULL AND start_utc IS NOT NULL "
        "AND start_utc>=? AND start_utc<=?",
        (uid, since_utc, until_utc),
    ):
        try:
            d = habit_today(zone_id, parse_iso(r["start_utc"]))
        except (TypeError, ValueError):
            continue
        if lo <= d <= hi:
            kind = (r["kind"] or "workout").title()
            out.setdefault(d.isoformat(), []).append(kind)
    return out


def _load_entries(c: Any, uid: str, lo: date, hi: date) -> tuple[dict[str, dict[str, dict[str, Any]]], dict[str, dict[str, dict[str, Any]]]]:
    v2: dict[str, dict[str, dict[str, Any]]] = {}
    for r in c.execute(
        "SELECT day, pillar, value, edited_at, source FROM habit_entries "
        "WHERE user_id=? AND day>=? AND day<=?",
        (uid, lo.isoformat(), hi.isoformat()),
    ):
        v2.setdefault(r["day"], {})[r["pillar"]] = dict(r)

    legacy: dict[str, dict[str, dict[str, Any]]] = {}
    # B2: deliberately exclude row='sleep' (night-after offset).
    for r in c.execute(
        "SELECT day, row, value, edited_at, source FROM daily_habits "
        "WHERE user_id=? AND day>=? AND day<=? AND row IN ('food','alcohol')",
        (uid, lo.isoformat(), hi.isoformat()),
    ):
        pillar = "nutrition" if r["row"] == "food" else "alcohol"
        legacy.setdefault(r["day"], {})[pillar] = dict(r)
    return v2, legacy


@dataclass
class ComputedDay:
    day: date
    result: ScoreResult
    pillars: dict[str, dict[str, Any]]
    earned_rest_eligible: bool
    distinct_workout_days_6d: int
    neutral_rest_days_6d: int
    day_closed: bool


def compute_days_window(
    c: Any,
    uid: str,
    zone_id: str | None,
    start_day: date,
    end_day: date,
    now: datetime,
) -> list[ComputedDay]:
    """Chronologically compute daily habit scores for [start_day .. end_day] . The same day comes out the same whatever the window.

    Which rests are neutral depends on the neutral rests before them, so a fixed warm-up is never enough. A day without any
    answer has no score and no neutral rest, so the first answered day is the exact place to start."""
    h_today = habit_today(zone_id, now)
    first = c.execute(
        "SELECT MIN(d) AS d FROM (SELECT MIN(day) AS d FROM habit_entries WHERE user_id=? "
        "UNION ALL SELECT MIN(day) FROM daily_habits WHERE user_id=?)", (uid, uid)).fetchone()["d"]
    warm_lo = start_day - timedelta(days=14)
    if first is not None:
        # its own rest can be earned by the workouts of the six days before it
        warm_lo = max(min(warm_lo, date.fromisoformat(first) - timedelta(days=6)), start_day - timedelta(days=WARM_MAX_DAYS))
    meas_lo = warm_lo - timedelta(days=14)  # extra 14d for sleep midpoint regularity

    measured = _load_measured(c, uid, meas_lo, end_day)
    vitals = _load_vitals(c, uid, warm_lo, end_day)
    workouts = _load_workouts(c, uid, zone_id, warm_lo, end_day)
    v2_map, legacy_map = _load_entries(c, uid, warm_lo, end_day)

    workout_days: set[date] = set()
    neutral_rest_days: set[date] = set()
    out: list[ComputedDay] = []

    cur = warm_lo
    while cur <= end_day:
        d_str = cur.isoformat()
        v2_d = v2_map.get(d_str, {})
        leg_d = legacy_map.get(d_str, {})
        m = measured.get(d_str, {})
        v = vitals.get(d_str, {})
        wo_labels = workouts.get(d_str, [])

        alc_val, alc_src, alc_at = resolve_effective_pillar("alcohol", v2_d.get("alcohol"), leg_d.get("alcohol"))
        nut_val, nut_src, nut_at = resolve_effective_pillar("nutrition", v2_d.get("nutrition"), leg_d.get("nutrition"))
        sug_val, sug_src, sug_at = resolve_effective_pillar("sugar", v2_d.get("sugar"), None)
        slp_man, slp_src, slp_at = resolve_effective_pillar("sleep_night", v2_d.get("sleep_night"), None)
        ex_man, ex_src, ex_at = resolve_effective_pillar("exercise", v2_d.get("exercise"), None)

        # Sleep midpoint deviation from prior 14 days
        prior_mids: list[float] = []
        for k in range(1, 15):
            pm = measured.get((cur - timedelta(days=k)).isoformat(), {})
            if pm.get("sleep_mid_min") is not None and (pm.get("coverage_pct") or 0.0) >= MIN_COVERAGE:
                prior_mids.append(float(pm["sleep_mid_min"]))
        mid_dev: float | None = None
        if len(prior_mids) >= 5 and m.get("sleep_mid_min") is not None and (m.get("coverage_pct") or 0.0) >= MIN_COVERAGE:
            mid_dev = circular_diff_min(float(m["sleep_mid_min"]), circular_median_min(prior_mids))

        w6 = sum(1 for k in range(1, 7) if (cur - timedelta(days=k)) in workout_days)
        nr6 = sum(1 for k in range(1, 7) if (cur - timedelta(days=k)) in neutral_rest_days)
        consec_nr = 0
        k = 1
        while (cur - timedelta(days=k)) in neutral_rest_days:
            consec_nr += 1
            k += 1

        day_closed = cur < h_today
        earned_ok = is_earned_rest(w6, nr6, consec_nr)

        has_wo = bool(wo_labels)
        strain = v.get("strain")
        steps = m.get("steps")
        ex_auto = resolve_auto_exercise(
            has_logged_workout=has_wo,
            strain=strain,
            steps=steps,
            day_closed=day_closed,
            earned_rest_ok=earned_ok,
        )
        ex_eff = ex_man if ex_man is not None else ex_auto

        res = score_day(
            DayInput(
                nutrition=nut_val,
                sugar=sug_val,
                alcohol=alc_val,
                sleep_manual=slp_man,
                sleep_min=m.get("sleep_min"),
                sleep_mid_dev=mid_dev,
                sleep_cov=m.get("coverage_pct"),
                exercise=ex_eff,
                distinct_workout_days_6d=w6,
                neutral_rest_days_6d=nr6,
                consecutive_rest_days=consec_nr,
                day_closed=day_closed,
            )
        )

        # Update rolling histories for subsequent days
        if ex_eff == "workout":
            workout_days.add(cur)
        if res.used_neutral_rest:
            neutral_rest_days.add(cur)

        if cur >= start_day:
            # Build auto-source display metadata (no sensitive text logged)
            slp_auto_pts = sleep_auto_points(m.get("sleep_min"), mid_dev, m.get("coverage_pct"))
            if slp_auto_pts is not None:
                slp_man = slp_src = slp_at = None   # kept in the store, but not what this day shows or counts
                sleep_mode = "auto"
                dur_txt = _fmt_sleep(m.get("sleep_min")) or ""
                reg_txt = f" · ±{round(mid_dev)}m reg" if mid_dev is not None and (m.get("sleep_min") or 0) >= 120 else ""
                sleep_detail = f"{dur_txt}{reg_txt} · strap auto"
            elif slp_man is not None:
                sleep_mode = "manual"
                sleep_detail = f"{slp_man.title()} · set by you, no strap night"
            else:
                sleep_mode = "missing"
                sleep_detail = "No strap night yet"

            if ex_man is not None:
                ex_mode = "override"
                ex_detail = {
                    "workout": "Workout (override)",
                    "active": "Active (override)",
                    "rest": "Earned rest (override)" if earned_ok else "Rest cap hit (override)",
                    "none": "None (override)",
                }[ex_man]
            elif ex_auto == "workout":
                ex_mode = "auto"
                ex_detail = f"{wo_labels[0]} · auto" if wo_labels else f"Auto (strain {strain:.1f})"
            elif ex_auto == "active":
                ex_mode = "auto"
                ex_detail = f"{int(steps):,} steps · auto" if steps and steps >= STEPS_ACTIVE_MIN else f"Active (strain {strain:.1f})"
            elif ex_auto == "rest":
                ex_mode = "auto"
                ex_detail = f"Earned rest ({w6}d/6d) · auto"
            elif ex_auto == "none":
                ex_mode = "auto"
                ex_detail = "No workout logged"
            else:
                ex_mode = "pending"
                ex_detail = "Pending until 04:00"

            pillars_info = {
                "alcohol": {
                    "value": alc_val,
                    "mode": "manual" if alc_val is not None else "unlogged",
                    "source": alc_src,
                    "edited_at": alc_at,
                    "multiplier": res.alcohol_mult,
                },
                "nutrition": {
                    "value": nut_val,
                    "mode": "manual" if nut_val is not None else "unlogged",
                    "source": nut_src,
                    "edited_at": nut_at,
                    "points": res.parts["nutrition"],
                    "max_points": WEIGHTS["nutrition"],
                },
                "sugar": {
                    "value": sug_val,
                    "mode": "manual" if sug_val is not None else "unlogged",
                    "source": sug_src,
                    "edited_at": sug_at,
                    "points": res.parts["sugar"],
                    "max_points": WEIGHTS["sugar"],
                },
                "sleep_night": {
                    "value": slp_man,
                    "can_set": slp_auto_pts is None,   # false: a measured night counts and a tap changes nothing
                    "auto_sleep_min": m.get("sleep_min") if slp_auto_pts is not None else None,
                    "auto_mid_dev_min": round(mid_dev, 1) if mid_dev is not None and slp_auto_pts is not None else None,
                    "mode": sleep_mode,
                    "detail": sleep_detail,
                    "source": slp_src if slp_man is not None else m.get("sleep_source"),
                    "edited_at": slp_at,
                    "points": res.parts["sleep"],
                    "max_points": WEIGHTS["sleep"],
                },
                "exercise": {
                    "value": ex_man,
                    "effective": ex_eff,
                    "auto_value": ex_auto,
                    "mode": ex_mode,
                    "detail": ex_detail,
                    "source": ex_src if ex_man is not None else ("auto" if ex_auto is not None else None),
                    "edited_at": ex_at,
                    "points": res.parts["exercise"],
                    "max_points": WEIGHTS["exercise"],
                    "neutral_rest": res.used_neutral_rest,
                },
            }
            out.append(
                ComputedDay(
                    day=cur,
                    result=res,
                    pillars=pillars_info,
                    earned_rest_eligible=earned_ok,
                    distinct_workout_days_6d=w6,
                    neutral_rest_days_6d=nr6,
                    day_closed=day_closed,
                )
            )
        cur += timedelta(days=1)

    return out


def _persist_computed(c: Any, uid: str, computed: Sequence[ComputedDay], now: datetime) -> None:
    stamp = iso(now)
    for cd in computed:
        r = cd.result
        d_str = cd.day.isoformat()
        if r.status == "unlogged" and r.logged_pillars == 0:
            c.execute(
                "DELETE FROM habit_score_daily WHERE user_id=? AND day=? AND formula_v=?",
                (uid, d_str, FORMULA_V),
            )
            continue
        c.execute(
            "INSERT INTO habit_score_daily "
            "(user_id, day, formula_v, score, band, status, base_score, alcohol_mult, "
            "logged_n, total_n, used_neutral_rest, parts_json, computed_at) "
            "VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?) "
            "ON CONFLICT(user_id, day, formula_v) DO UPDATE SET "
            "score=excluded.score, band=excluded.band, status=excluded.status, "
            "base_score=excluded.base_score, alcohol_mult=excluded.alcohol_mult, "
            "logged_n=excluded.logged_n, total_n=excluded.total_n, "
            "used_neutral_rest=excluded.used_neutral_rest, parts_json=excluded.parts_json, "
            "computed_at=excluded.computed_at",
            (
                uid,
                d_str,
                FORMULA_V,
                r.score,
                r.band,
                r.status,
                r.base_score,
                r.alcohol_mult,
                r.logged_pillars,
                r.total_pillars,
                int(r.used_neutral_rest),
                json.dumps(r.parts, separators=(",", ":")),
                stamp,
            ),
        )


def recompute_from(c: Any, uid: str, start_day: date, now: datetime, zone_id: str | None = None) -> list[ComputedDay]:
    """Recompute [start_day .. today] and store it. A change can move earned rests for longer than two weeks, and several
    days can change in one request, so it always runs to today."""
    if zone_id is None:
        u = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()
        if u is None:
            return []
        zone_id = u["zone_id"]
    h_today = habit_today(zone_id, now)
    end_day = h_today
    if start_day > end_day:
        start_day = end_day
    computed = compute_days_window(c, uid, zone_id, start_day, end_day, now)
    _persist_computed(c, uid, computed, now)
    return computed


def ensure_finalized(db_path: str, uid: str, now: datetime) -> int:
    """B4: Lazily finalize any stored 'provisional' days whose day < habit_today(now) (past 04:00 cutoff)."""
    with db.ro(db_path) as c:
        u = c.execute("SELECT zone_id, overlay_optin FROM users WHERE id=?", (uid,)).fetchone()
        if not u or not u["overlay_optin"]:
            return 0
        zone_id = u["zone_id"]
        h_today = habit_today(zone_id, now)
        row = c.execute(
            "SELECT MIN(day) AS first_day FROM habit_score_daily "
            "WHERE user_id=? AND formula_v=? AND status='provisional' AND day<?",
            (uid, FORMULA_V, h_today.isoformat()),
        ).fetchone()
        first_day = row["first_day"] if row else None
    if not first_day:
        return 0
    start = date.fromisoformat(first_day)
    with db.tx(db_path) as c:
        u = c.execute("SELECT zone_id, overlay_optin FROM users WHERE id=?", (uid,)).fetchone()
        if not u or not u["overlay_optin"]:
            return 0
        h_today = habit_today(u["zone_id"], now)
        # Recompute from the oldest unfinalized provisional day up through h_today so earned-rest cascades cleanly.
        computed = compute_days_window(c, uid, u["zone_id"], start, h_today, now)
        _persist_computed(c, uid, computed, now)
        return len(computed)


def tick(db_path: str, now: datetime, gate: Any, held: str = "()") -> int:
    """Worker tick (B4): finalize any past provisional habit days for overlay-opted-in runners."""
    with db.ro(db_path) as c:
        uids = [
            r["id"]
            for r in c.execute(
                f"SELECT id FROM users WHERE overlay_optin=1 AND id NOT IN {held}"
            )
            if gate(c, r["id"]) is None
        ]
    n = 0
    for uid in uids:
        if ensure_finalized(db_path, uid, now) > 0:
            n += 1
    return n


def upsert_entry(
    c: Any,
    uid: str,
    day: date,
    pillar: str,
    value: str | None,
    edited_at: datetime,
    source: str,
    op_id: str | None,
    now: datetime,
) -> str:
    """Write one habit_entries row with op_id dedupe + LWW edited_at + dual-write projection into daily_habits (B1, B3)."""
    if pillar not in PILLAR_VALUES:
        raise ValueError(f"unknown pillar: {pillar}")
    if value is not None and value not in PILLAR_VALUES[pillar]:
        raise ValueError(f"invalid value for {pillar}")

    if op_id is not None and c.execute(
        "SELECT 1 FROM habit_entries_ops WHERE user_id=? AND op_id=?",
        (uid, op_id),
    ).fetchone():
        return "applied"

    stored = CLEARED if value is None else value
    at = iso(edited_at)
    cur = c.execute(
        "SELECT edited_at FROM habit_entries WHERE user_id=? AND day=? AND pillar=?",
        (uid, day.isoformat(), pillar),
    ).fetchone()
    if cur is not None and cur["edited_at"] > at:
        return "stale"

    seq = c.execute(
        "SELECT COALESCE(MAX(seq), 0) + 1 FROM habit_entries WHERE user_id=?",
        (uid,),
    ).fetchone()[0]
    c.execute(
        "INSERT INTO habit_entries (user_id, day, pillar, value, edited_at, source, op_id, seq) "
        "VALUES (?,?,?,?,?,?,?,?) "
        "ON CONFLICT(user_id, day, pillar) DO UPDATE SET "
        "value=excluded.value, edited_at=excluded.edited_at, source=excluded.source, "
        "op_id=excluded.op_id, seq=excluded.seq WHERE excluded.edited_at >= habit_entries.edited_at",
        (uid, day.isoformat(), pillar, stored, at, source, op_id, seq),
    )
    if op_id is not None:
        c.execute(
            "INSERT OR IGNORE INTO habit_entries_ops (user_id, op_id, day, pillar, applied_at) VALUES (?,?,?,?,?)",
            (uid, op_id, day.isoformat(), pillar, iso(now)),
        )

    # Dual-write coarse projection into daily_habits (B1: 'deck' projects as 'health')
    proj = project_to_legacy(pillar, value)
    if proj is not None:
        leg_row, leg_val = proj
        leg_stored = CLEARED if leg_val is None else leg_val
        leg_src = legacy_source_of(source)
        leg_cur = c.execute(
            "SELECT edited_at FROM daily_habits WHERE user_id=? AND day=? AND row=?",
            (uid, day.isoformat(), leg_row),
        ).fetchone()
        if leg_cur is None or at >= leg_cur["edited_at"]:
            leg_seq = c.execute(
                "SELECT COALESCE(MAX(seq), 0) + 1 FROM daily_habits WHERE user_id=?",
                (uid,),
            ).fetchone()[0]
            c.execute(
                "INSERT INTO daily_habits (user_id, day, row, value, edited_at, source, op_id, seq) "
                "VALUES (?,?,?,?,?,?,?,?) "
                "ON CONFLICT(user_id, day, row) DO UPDATE SET "
                "value=excluded.value, edited_at=excluded.edited_at, source=excluded.source, "
                "op_id=excluded.op_id, seq=excluded.seq WHERE excluded.edited_at >= daily_habits.edited_at",
                (uid, day.isoformat(), leg_row, leg_stored, at, leg_src, None, leg_seq),
            )

    c.execute("UPDATE users SET last_overlay_at=? WHERE id=?", (iso(now), uid))
    return "applied"


# ---------------------------------------------------------------------------
# Serializers for Health Supreme (/v1/overlay, /api/habits/*) & Desk Deck
# ---------------------------------------------------------------------------
def _serialize_day(cd: ComputedDay) -> dict[str, Any]:
    r = cd.result
    return {
        "day": cd.day.isoformat(),
        "score": r.score,
        "band": r.band,
        "status": r.status,
        "base_score": r.base_score,
        "alcohol_mult": r.alcohol_mult,
        "logged_n": r.logged_pillars,
        "total_n": r.total_pillars,
        "used_neutral_rest": r.used_neutral_rest,
        "earned_rest_eligible": cd.earned_rest_eligible,
        "workouts_prior_6d": cd.distinct_workout_days_6d,
        "neutral_rests_prior_6d": cd.neutral_rest_days_6d,
        "day_closed": cd.day_closed,
        "parts": r.parts,
        "pillars": cd.pillars,
    }


def average_of(finals: Sequence[tuple[date, float]], h_today: date, days: int) -> tuple[int | None, int]:
    """(average, how many) of the final scores in the `days` days before today; the average is None without any."""
    got = [v for d, v in finals if h_today - timedelta(days=days) <= d < h_today]
    return (round(sum(got) / len(got)) if got else None), len(got)


def _summary_stats(days: Sequence[ComputedDay], h_today: date) -> dict[str, Any]:
    """7d / 30d averages and green streak strictly from 'final' days (P1-2: incomplete/unlogged excluded)."""
    finals = [cd for cd in days if cd.result.status == "final" and cd.result.score is not None]
    scores = [(cd.day, cd.result.score) for cd in finals]
    (avg_7d, n_7d), (avg_30d, n_30d) = average_of(scores, h_today, 7), average_of(scores, h_today, 30)

    by_day = {cd.day: cd for cd in days}
    streak = 0
    # Count consecutive 'final' green days ending at yesterday (plus today if already >=75 provisional? Keep strict final streak from yesterday back).
    cursor = h_today - timedelta(days=1)
    while cursor in by_day and streak < STATS_DAYS:
        cd = by_day[cursor]
        if cd.result.status == "final" and cd.result.score is not None and cd.result.score >= GREEN_MIN:
            streak += 1
            cursor -= timedelta(days=1)
        else:
            break
    return {
        "avg_7d": avg_7d,
        "avg_7d_n": n_7d,
        "avg_30d": avg_30d,
        "avg_30d_n": n_30d,
        "green_streak": streak,
    }


def build_snapshot_c(c: Any, uid: str, now: datetime, history_days: int = 30) -> dict[str, Any] | None:
    """Build complete habit_score snapshot inside an open connection (used by GET /v1/overlay, /api/habits/*, /internal/deck/habits)."""
    u = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()
    if u is None:
        return None
    zone_id = u["zone_id"]
    h_today = habit_today(zone_id, now)
    n_days = max(14, min(HISTORY_MAX_DAYS, int(history_days)))
    # The averages and the streak look at the same days however much history is asked for.
    computed = compute_days_window(c, uid, zone_id, h_today - timedelta(days=max(STATS_DAYS, n_days - 1)), h_today, now)
    by_day = {cd.day: cd for cd in computed}
    today_cd = by_day[h_today]
    yday_cd = by_day[h_today - timedelta(days=1)]
    stats = _summary_stats(computed, h_today)

    history = [
        {
            "day": cd.day.isoformat(),
            "score": cd.result.score,
            "band": cd.result.band,
            "status": cd.result.status,
            "base_score": cd.result.base_score,
            "alcohol_mult": cd.result.alcohol_mult,
            "logged_n": cd.result.logged_pillars,
            "total_n": cd.result.total_pillars,
            "used_neutral_rest": cd.result.used_neutral_rest,
            "parts": cd.result.parts,
        }
        for cd in computed[-n_days:]
    ]
    editable = editable_days_v2(h_today)
    editable_details = {d.isoformat(): _serialize_day(by_day[d]) for d in editable if d in by_day}

    return {
        "v": 1,
        "formula_v": FORMULA_V,
        "generated_at": iso(now),
        "today_day": h_today.isoformat(),
        "yesterday_day": (h_today - timedelta(days=1)).isoformat(),
        "rollover_hour": ROLLOVER_HOUR,
        "bands": {"green_min": GREEN_MIN, "amber_min": AMBER_MIN},
        "editable_days": [d.isoformat() for d in editable],
        "today": _serialize_day(today_cd),
        "yesterday": _serialize_day(yday_cd),
        "days": editable_details,
        **stats,
        "history": history,
    }


def read_snapshot(db_path: str, uid: str, now: datetime | None = None, *, history_days: int = 30) -> dict[str, Any] | None:
    """Lazily finalize past provisional days (B4) and return the full habit score snapshot."""
    now = now or now_utc()
    ensure_finalized(db_path, uid, now)
    with db.ro(db_path) as c:
        return build_snapshot_c(c, uid, now, history_days=history_days)


def read_deck_habits(db_path: str, uid: str, now: datetime | None = None) -> dict[str, Any] | None:
    """Compact payload for GET /internal/deck/habits & POST /internal/deck/habits (<50 ms)."""
    snap = read_snapshot(db_path, uid, now, history_days=30)
    if snap is None:
        return None
    # Strip history to last 14 days for the D200 wide breakdown sparkline
    return {
        "v": 1,
        "formula_v": FORMULA_V,
        "generated_at": snap["generated_at"],
        "today_day": snap["today_day"],
        "yesterday_day": snap["yesterday_day"],
        "editable_days": snap["editable_days"],
        "bands": snap["bands"],
        "today": snap["today"],
        "yesterday": snap["yesterday"],
        "avg_7d": snap["avg_7d"],
        "avg_7d_n": snap["avg_7d_n"],
        "green_streak": snap["green_streak"],
        "history_14d": snap["history"][-14:],
    }


def read_habit_score_points_c(c: Any, uid: str, now: datetime) -> list[tuple[date, float]]:
    """Return daily (day, score) points for deck_fitness / 183d trend.

    Includes all stored 'final' rows (excluding 'incomplete'/'unlogged' so gaps never inflate trends!),
    plus today's live score if logged (provisional) for the main HABITS key!
    """
    u = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()
    if u is None:
        return []
    h_today = habit_today(u["zone_id"], now)
    lo = (h_today - timedelta(days=HISTORY_MAX_DAYS)).isoformat()
    pts: dict[date, float] = {}
    for r in c.execute(
        "SELECT day, score, status FROM habit_score_daily "
        "WHERE user_id=? AND formula_v=? AND day>=? AND score IS NOT NULL",
        (uid, FORMULA_V, lo),
    ):
        try:
            d = date.fromisoformat(r["day"])
        except (TypeError, ValueError):
            continue
        if r["status"] == "final" or (d == h_today and r["status"] == "provisional"):
            pts[d] = float(r["score"])
    return sorted(pts.items())
