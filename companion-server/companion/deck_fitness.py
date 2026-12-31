"""Deck fitness: reading and pure metric summaries (contract v1, sections 1, 3 and 4).

All metric math (value, base, colour, direction) lives in pure functions here. Health values and chat text are never
logged.
"""
from __future__ import annotations

import json
import math
from datetime import date, datetime, timedelta
from typing import Any, Sequence

from . import db
from . import habit_score as hs
from .coach import validator
from .health_age import merge_nights
from .timeutil import iso, now_utc, parse_iso, to_local

METRICS: tuple[str, ...] = (
    "recovery",
    "strain",
    "weight_kg",
    "body_fat_pct",
    "bench_1rm_kg",
    "chin_ups",
    "vo2",
    "fitness_age",
    "run_5k_s",
    "run_8k_s",
    "x4_pace_s",
    "sleep_min",
    "habit_score",
)

HEALTH_METRICS: frozenset[str] = frozenset({"recovery", "strain", "weight_kg", "body_fat_pct"})
GYM_METRICS: frozenset[str] = frozenset({"bench_1rm_kg", "chin_ups"})
OWNER_METRICS: dict[str, frozenset[str]] = {"health": HEALTH_METRICS, "gym": GYM_METRICS}

# metric -> (lo, hi, whole_only)
METRIC_BOUNDS: dict[str, tuple[float, float, bool]] = {
    "recovery": (0.0, 100.0, False),
    "strain": (0.0, 21.0, False),
    "weight_kg": (20.0, 400.0, False),
    "body_fat_pct": (2.0, 70.0, False),
    "bench_1rm_kg": (1.0, 500.0, False),
    "chin_ups": (1.0, 100.0, True),
    "vo2": (10.0, 90.0, False),
}

BASE_DAYS = 183
RUN_METRICS = frozenset({"run_5k_s", "run_8k_s", "x4_pace_s"})   # from the runs table, not the overlay's
TREND_DAYS = 183
VO2_MAX_AGE_DAYS = 183
VITALS_WINDOW_DAYS = 183
FLAT_EPS = 0.05

BASE_MIN: dict[str, int] = {
    "recovery": 14,
    "strain": 14,
    "fitness_age": 14,
    "weight_kg": 14,
    "body_fat_pct": 14,
    "bench_1rm_kg": 3,
    "chin_ups": 3,
    "vo2": 1,
    "habit_score": 14,
}

DAY_METRICS = frozenset({"recovery", "strain", "fitness_age"})
AVG_WINDOW_METRICS = frozenset({"weight_kg", "body_fat_pct"})
BEST_WINDOW_METRICS = frozenset({"bench_1rm_kg", "chin_ups"})
# Raw best times and the Norwegian 4x4 pace (seconds per km, fast parts only), over the last 30 days.
RUN_BEST_DAYS = 30
RUN_BEST_KM = {"run_5k_s": 5, "run_8k_s": 8}
X4_NAME, X4_REPS = "Norwegian 4x4", 4
# (green to, amber to) in whole seconds as the key shows them; slower is red
TIME_LIMITS_S = {"run_5k_s": (22 * 60, 23 * 60), "run_8k_s": (40 * 60, 43 * 60), "x4_pace_s": (4 * 60, 4 * 60 + 10)}
# Sleep: mean of the last 7 nights, at least 4 of them; under 2 hours is a night the band missed, not a night.
SLEEP_NIGHTS, SLEEP_NIGHTS_NEEDED, SLEEP_REAL_MIN = 7, 4, 120
SLEEP_GREEN_MIN, SLEEP_AMBER_MIN = 7 * 60, 6 * 60
RUN_TYPES = ("tempo", "interval", "race")
VO2_SEED_KEY = "vo2_vitals_seeded"
DECK_MSG_PREFIX = "deck:"


def _is_finite_num(v: Any) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)


def fastest_5k_from_splits(splits_json: str | None) -> float | None:
    return fastest_from_splits(splits_json, 5)


def fastest_from_splits(splits_json: str | None, n: int) -> float | None:
    """Fastest `n` neighbouring whole-kilometre splits (seconds), or None if bad JSON or fewer than `n` consecutive whole km."""
    if not splits_json or not isinstance(splits_json, str):
        return None
    try:
        raw = json.loads(splits_json)
    except (TypeError, ValueError):
        return None
    if not isinstance(raw, list) or len(raw) < n:
        return None
    parsed: list[tuple[bool, float]] = []
    for item in raw:
        if not isinstance(item, dict):
            return None
        km = item.get("km")
        pace_s = item.get("pace_s")
        if not (_is_finite_num(km) and _is_finite_num(pace_s) and pace_s > 0):
            return None
        whole = abs(float(km) - 1.0) <= 1e-3
        parsed.append((whole, float(pace_s)))
    best: float | None = None
    for i in range(len(parsed) - n + 1):
        window = parsed[i : i + n]
        if all(whole for whole, _ in window):
            total = sum(pace for _, pace in window)
            if best is None or total < best:
                best = total
    return best


def compute_value(
    metric: str,
    points: Sequence[tuple[date, float]],
    today: date,
) -> tuple[float | None, date | None, str | None, date | None]:
    """Return (value, as_of, window, win_start) for one metric on `today`."""
    valid = [(d, float(v)) for d, v in points if d <= today]
    if metric in DAY_METRICS:
        todays = [v for d, v in valid if d == today]
        if not todays:
            return None, None, "day", today
        return todays[-1], today, "day", today

    if metric in AVG_WINDOW_METRICS:
        for days, label in ((7, "7d"), (28, "28d")):
            start = today - timedelta(days=days - 1)
            win = [(d, v) for d, v in valid if start <= d <= today]
            if win:
                avg = sum(v for _, v in win) / len(win)
                return avg, max(d for d, _ in win), label, start
        return None, None, "28d", today - timedelta(days=27)

    if metric in BEST_WINDOW_METRICS:
        for days, label in ((7, "7d"), (28, "28d")):
            start = today - timedelta(days=days - 1)
            win = [(d, v) for d, v in valid if start <= d <= today]
            if win:
                best_day, best_val = max(win, key=lambda p: (p[1], p[0]))
                return best_val, best_day, label, start
        return None, None, "28d", today - timedelta(days=27)

    if metric == "sleep_min":
        start = today - timedelta(days=SLEEP_NIGHTS - 1)
        win = [(d, v) for d, v in valid if start <= d]
        if len(win) < SLEEP_NIGHTS_NEEDED:
            return None, None, "7d", start
        return sum(v for _, v in win) / len(win), max(d for d, _ in win), "7d", start

    if metric == "x4_pace_s":
        recent = [(d, v) for d, v in valid if d > today - timedelta(days=RUN_BEST_DAYS)]
        if not recent:
            return None, None, None, None
        day = max(d for d, _ in recent)
        return [v for d, v in recent if d == day][-1], day, None, None

    if metric in RUN_BEST_KM:
        # The best of the last 30 days, today included (window None: the deck names the day); the newest day if run twice.
        recent = [(d, v) for d, v in valid if d > today - timedelta(days=RUN_BEST_DAYS)]
        if not recent:
            return None, None, None, None
        best_day, best_val = min(recent, key=lambda p: (p[1], -p[0].toordinal()))
        return best_val, best_day, None, None

    if metric == "habit_score":
        # Show today's score if logged, else fall back to yesterday's final score (never red morning 0)
        todays = [v for d, v in valid if d == today]
        if todays:
            return todays[-1], today, "day", today
        yday = today - timedelta(days=1)
        ydays = [v for d, v in valid if d == yday]
        if ydays:
            return ydays[-1], yday, "day", yday
        return None, None, "day", today

    if metric == "vo2":
        if not valid:
            return None, None, "latest", None
        latest_day, latest_val = max(valid, key=lambda p: p[0])
        if (today - latest_day).days > VO2_MAX_AGE_DAYS:
            return None, None, "latest", None
        return latest_val, latest_day, "latest", latest_day

    raise ValueError(f"unknown metric: {metric}")


def compute_base(
    points: Sequence[tuple[date, float]],
    win_start: date | None,
) -> tuple[float | None, int, date | None]:
    """Average of values in the 183 days strictly before `win_start`: [win_start-183, win_start-1]."""
    if win_start is None:
        return None, 0, None
    lo = win_start - timedelta(days=BASE_DAYS)
    hi = win_start - timedelta(days=1)
    base_pts = [(d, float(v)) for d, v in points if lo <= d <= hi]
    if not base_pts:
        return None, 0, None
    avg = sum(v for _, v in base_pts) / len(base_pts)
    return avg, len(base_pts), min(d for d, _ in base_pts)


_EPS = 1e-9


def compute_colour(
    metric: str,
    value: float | None,
    base: float | None,
    base_n: int,
    low: float | None = None,
    high: float | None = None,
) -> tuple[str, str]:
    """Return (state, colour) for one metric according to section 3 of the contract."""
    if value is None:
        return "missing", "none"
    if metric == "strain":
        if low is not None and high is not None:
            return "ok", "green" if value >= low - _EPS else "amber"  # over the target is green too (Ricki, 29-Dec-2026)
        return "ok", "none"

    if metric in TIME_LIMITS_S:
        green, amber = TIME_LIMITS_S[metric]
        shown = math.floor(value + 0.5)
        return "ok", "green" if shown <= green else "amber" if shown <= amber else "red"
    if metric == "sleep_min":
        shown = math.floor(value + 0.5)
        return "ok", "green" if shown >= SLEEP_GREEN_MIN else "amber" if shown >= SLEEP_AMBER_MIN else "red"
    if metric == "habit_score":
        shown = math.floor(value + 0.5)
        return "ok", hs.band_of(shown)

    if base is None or base_n < BASE_MIN[metric]:
        return "building", "none"

    if metric == "recovery":
        if value > base + 5 + _EPS:
            return "ok", "green"
        if value < base - 5 - _EPS:
            return "ok", "red"
        return "ok", "amber"
    if metric == "fitness_age":
        if value <= base - 0.5 + _EPS:
            return "ok", "green"
        if value >= base + 0.5 - _EPS:
            return "ok", "red"
        return "ok", "amber"

    if metric == "vo2":
        if value > base + 0.5 + _EPS:
            return "ok", "green"
        if value < base - 0.5 - _EPS:
            return "ok", "red"
        return "ok", "amber"
    if metric == "bench_1rm_kg":
        if value > base * 1.025 + _EPS:
            return "ok", "green"
        if value < base * 0.975 - _EPS:
            return "ok", "red"
        return "ok", "amber"
    if metric == "chin_ups":
        if value >= base + 1 - _EPS:
            return "ok", "green"
        if value <= base - 1 + _EPS:
            return "ok", "red"
        return "ok", "amber"
    if metric == "weight_kg":
        diff = abs(value - base)
        if diff <= 1.0 + _EPS:
            return "ok", "green"
        if diff <= 2.0 + _EPS:
            return "ok", "amber"
        return "ok", "red"
    if metric == "body_fat_pct":
        if value < base - 0.5 - _EPS:
            return "ok", "green"
        if value > base + 0.5 + _EPS:
            return "ok", "red"
        return "ok", "amber"

    raise ValueError(f"unknown metric: {metric}")


def compute_dir(metric: str, value: float | None, base: float | None, base_n: int) -> str | None:
    """Direction of value against base: up | down | flat | None."""
    if value is None or base is None or base_n < BASE_MIN[metric]:
        return None
    diff = value - base
    if abs(diff) < FLAT_EPS:
        return "flat"
    return "up" if diff > 0 else "down"


def _round_out(metric: str, v: float | None, *, is_value: bool = False) -> int | float | None:
    if v is None:
        return None
    if is_value and metric in ("chin_ups", "habit_score"):
        return int(round(v))
    return round(float(v), 2)


def summarize_metric(
    metric: str,
    points: Sequence[tuple[date, float]],
    today: date,
    *,
    low: float | None = None,
    high: float | None = None,
) -> dict[str, Any]:
    value, as_of, window, win_start = compute_value(metric, points, today)
    base, base_n, base_from = (None, 0, None) if metric == "sleep_min" else compute_base(points, win_start)
    use_low = low if (metric == "strain" and value is not None) else None
    use_high = high if (metric == "strain" and value is not None) else None
    state, colour = compute_colour(metric, value, base, base_n, use_low, use_high)
    direction = compute_dir(metric, value, base, base_n)
    return {
        "value": _round_out(metric, value, is_value=True),
        "base": _round_out(metric, base),
        "base_n": base_n,
        "base_from": base_from.isoformat() if base_from is not None else None,
        "as_of": as_of.isoformat() if as_of is not None else None,
        "window": window,
        "state": state,
        "colour": colour,
        "dir": direction,
        "low": _round_out("strain", use_low),
        "high": _round_out("strain", use_high),
    }


def compute_trend(
    metric: str,
    points: Sequence[tuple[date, float]],
    today: date,
) -> list[list[Any]]:
    """Build oldest-first [day_iso, rounded_value] points in [today-183, today], at most one per local day."""
    if metric not in METRICS:
        raise ValueError(f"unknown metric: {metric}")
    lo = today - timedelta(days=TREND_DAYS)
    by_day: dict[date, float] = {}
    for d, raw_v in points:
        if not (lo <= d <= today):
            continue
        if not _is_finite_num(raw_v):
            continue
        v = float(raw_v)
        if d not in by_day:
            by_day[d] = v
        elif metric in RUN_BEST_KM:
            if v < by_day[d]:
                by_day[d] = v
        elif metric in BEST_WINDOW_METRICS:
            if v > by_day[d]:
                by_day[d] = v
        else:
            by_day[d] = v
    return [[d.isoformat(), _round_out(metric, v, is_value=True)] for d, v in sorted(by_day.items())]


def seed_vo2_once(db_path: str, *, enabled: bool, now: datetime | None = None) -> int:
    """Seed overlay_vitals vo2 rows once from complete overlay_profile rows. Idempotent; never runs when disabled."""
    if not enabled:
        return 0
    now = now or now_utc()
    with db.ro(db_path) as c:
        if c.execute("SELECT 1 FROM settings WHERE key=?", (VO2_SEED_KEY,)).fetchone():
            return 0
        if c.execute("SELECT 1 FROM overlay_profile LIMIT 1").fetchone() is None:
            return 0
    with db.tx(db_path) as c:
        if c.execute("SELECT 1 FROM settings WHERE key=?", (VO2_SEED_KEY,)).fetchone():
            return 0
        rows = c.execute(
            "SELECT user_id, vo2, vo2_as_of, updated_at FROM overlay_profile "
            "WHERE birth_year IS NOT NULL AND sex IS NOT NULL "
            "AND vo2 IS NOT NULL AND vo2_method IS NOT NULL AND vo2_as_of IS NOT NULL"
        ).fetchall()
        inserted = 0
        for r in rows:
            val = r["vo2"]
            as_of = r["vo2_as_of"]
            if not (_is_finite_num(val) and 10.0 <= float(val) <= 90.0):
                continue
            try:
                date.fromisoformat(as_of)
            except (TypeError, ValueError):
                continue
            inserted += c.execute(
                "INSERT OR IGNORE INTO overlay_vitals "
                "(user_id, day, metric, owner_app, value, low, high, computed_at) "
                "VALUES (?, ?, 'vo2', 'server', ?, NULL, NULL, ?)",
                (r["user_id"], as_of, float(val), r["updated_at"] or iso(now)),
            ).rowcount
        c.execute("INSERT INTO settings (key, value) VALUES (?, '1')", (VO2_SEED_KEY,))
        return inserted


def _read_source_rows_c(
    c: Any,
    uid: str,
    now: datetime,
    *,
    metrics: Sequence[str] = METRICS,
    all_runs: bool = False,
) -> tuple[date, dict[str, list[tuple[date, float]]], float | None, float | None, int | None] | None:
    """Read raw (local_day, value) points for `metrics` (5 km from every run with `all_runs`, else hard runs that arrived in time; plus today's strain target and fitness_age max_v) on an open connection."""
    wanted = frozenset(metrics)
    u = c.execute("SELECT zone_id, overlay_optin FROM users WHERE id=?", (uid,)).fetchone()
    if u is None:
        return None
    if not u["overlay_optin"]:   # switched off: the rows are kept but not shown; the runner's own runs still are
        wanted &= RUN_METRICS
    zone_id = u["zone_id"]
    today = to_local(now, zone_id).date()

    vital_points: dict[str, list[tuple[date, float]]] = {m: [] for m in metrics}
    strain_low: float | None = None
    strain_high: float | None = None
    max_v: int | None = None

    if wanted - {"fitness_age", "run_5k_s", "run_8k_s", "x4_pace_s", "sleep_min", "habit_score"}:
        for r in c.execute(
            "SELECT day, metric, value, low, high FROM overlay_vitals WHERE user_id=? AND value IS NOT NULL",
            (uid,),
        ):
            m = r["metric"]
            if m not in vital_points:
                continue
            try:
                d = date.fromisoformat(r["day"])
            except (TypeError, ValueError):
                continue
            vital_points[m].append((d, float(r["value"])))
            if m == "strain" and d == today:
                strain_low = float(r["low"]) if r["low"] is not None else None
                strain_high = float(r["high"]) if r["high"] is not None else None

    if "fitness_age" in wanted:
        max_v = c.execute("SELECT MAX(formula_v) FROM health_age_daily WHERE user_id=?", (uid,)).fetchone()[0]
        if max_v is not None:
            for r in c.execute(
                "SELECT local_date, health_age FROM health_age_daily "
                "WHERE user_id=? AND formula_v=? AND estimated=0 AND health_age IS NOT NULL",
                (uid, max_v),
            ):
                try:
                    d = date.fromisoformat(r["local_date"])
                except (TypeError, ValueError):
                    continue
                vital_points["fitness_age"].append((d, float(r["health_age"])))

    if "sleep_min" in wanted:
        nights = merge_nights(c.execute(
            "SELECT day, source, rhr, hrv_ms, sleep_min, sleep_mid_min, steps, coverage_pct FROM overlay_measured WHERE user_id=?",
            (uid,),
        ).fetchall())
        for day, n in sorted(nights.items()):
            if (n.get("sleep_min") or 0) >= SLEEP_REAL_MIN:
                vital_points["sleep_min"].append((date.fromisoformat(day), float(n["sleep_min"])))

    if "x4_pace_s" in wanted:
        rows = c.execute(
            "SELECT start_utc, zone_id, work_pace_actual_s_per_km AS actual, work_pace_s_per_km AS true_pace FROM runs "
            "WHERE user_id=? AND session_name=? AND reps_done>=? ORDER BY start_utc",
            (uid, X4_NAME, X4_REPS),
        ).fetchall()
        # The pace as run. True pace (hills and heat out) only while the app has sent no pace as run at all: never both in one line.
        col = "actual" if any(r["actual"] for r in rows) else "true_pace"
        for r in rows:
            if r[col] and r[col] > 0:
                vital_points["x4_pace_s"].append((to_local(parse_iso(r["start_utc"]), r["zone_id"] or zone_id).date(), float(r[col])))

    if wanted & RUN_BEST_KM.keys():
        for r in c.execute(
            "SELECT r.start_utc, r.zone_id, r.type, r.stale, s.splits_json FROM runs r "
            "JOIN run_shape s ON s.user_id = r.user_id AND s.run_id = r.run_id "
            "WHERE r.user_id=? AND r.distance_m>=5000 "
            "AND s.splits_json IS NOT NULL",
            (uid,),
        ):
            try:
                run_day = to_local(parse_iso(r["start_utc"]), r["zone_id"] or zone_id).date()
            except (TypeError, ValueError):
                continue
            for m, km in RUN_BEST_KM.items():
                # The 5 km trend keeps to hard runs that arrived in time (stale = arrived late, still a real run)
                if m not in wanted or (m == "run_5k_s" and not all_runs and (r["stale"] or r["type"] not in RUN_TYPES)):
                    continue
                best = fastest_from_splits(r["splits_json"], km)
                if best is not None:
                    vital_points[m].append((run_day, best))

    if "habit_score" in wanted:
        # Final days plus today's live score, for the key and for the trend alike. A day without a score has no point.
        vital_points["habit_score"] = hs.read_habit_score_points_c(c, uid, now)

    return today, vital_points, strain_low, strain_high, max_v


def _read_source_rows(
    db_path: str,
    uid: str,
    now: datetime,
    *,
    enabled: bool = True,
    metrics: Sequence[str] = METRICS,
) -> tuple[date, dict[str, list[tuple[date, float]]], float | None, float | None] | None:
    """Read raw (local_day, value) points for `metrics` (plus today's strain target), or None if `uid` does not exist."""
    seed_vo2_once(db_path, enabled=enabled, now=now)
    if "habit_score" in metrics:
        hs.ensure_finalized(db_path, uid, now)
    with db.ro(db_path) as c:
        loaded = _read_source_rows_c(c, uid, now, metrics=metrics, all_runs=True)
    if loaded is None:
        return None
    today, vital_points, strain_low, strain_high, _ = loaded
    return today, vital_points, strain_low, strain_high


def read_fitness(db_path: str, uid: str, now: datetime | None = None, *, enabled: bool = True) -> dict[str, Any] | None:
    """Read all nine deck fitness metrics for `uid` on their local day, or None if the runner does not exist."""
    now = now or now_utc()
    loaded = _read_source_rows(db_path, uid, now, enabled=enabled)
    if loaded is None:
        return None
    today, vital_points, strain_low, strain_high = loaded
    with db.ro(db_path) as c:
        u = c.execute("SELECT zone_id FROM users WHERE id=?", (uid,)).fetchone()
    habit_day = hs.habit_today(u["zone_id"], now) if u else today   # a habit day runs to 04:00, the others to midnight
    metrics = {
        m: summarize_metric(
            m,
            vital_points[m],
            habit_day if m == "habit_score" else today,
            low=strain_low if m == "strain" else None,
            high=strain_high if m == "strain" else None,
        )
        for m in METRICS
    }
    return {"v": 1, "day": today.isoformat(), "metrics": metrics}


def _read_older_points(
    c: Any,
    uid: str,
    metric: str,
    today: date,
    own_points: Sequence[tuple[date, float]],
    point_days: frozenset[str],
    *,
    max_v: int | None = None,
) -> dict[str, Any] | None:
    """Read section-6 older points for trend inside an existing read transaction: estimated rows for fitness_age
    (using the caller's `max_v`), whoop_daily before first own reading for recovery, strain and sleep, never for other metrics.
    Returns None when empty."""
    if metric not in ("fitness_age", "recovery", "strain", "sleep_min"):
        return None
    raw: list[tuple[date, float]] = []
    if metric == "fitness_age":
        label = "estimated"
        if max_v is None:
            return None
        for r in c.execute(
            "SELECT local_date, health_age FROM health_age_daily "
            "WHERE user_id=? AND formula_v=? AND estimated=1 AND health_age IS NOT NULL",
            (uid, max_v),
        ):
            try:
                d = date.fromisoformat(r["local_date"])
            except (TypeError, ValueError):
                continue
            if d.isoformat() in point_days:
                continue
            raw.append((d, float(r["health_age"])))
    else:
        label = "WHOOP"
        first_own = min((d for d, _ in own_points if d <= today), default=None)
        col = {"recovery": "recovery", "strain": "strain", "sleep_min": "sleep_min"}[metric]
        for r in c.execute(
            f"SELECT day, {col} AS val FROM whoop_daily WHERE user_id=? AND {col} IS NOT NULL",
            (uid,),
        ):
            try:
                d = date.fromisoformat(r["day"])
            except (TypeError, ValueError):
                continue
            if first_own is not None and d >= first_own:
                continue
            if metric == "sleep_min" and r["val"] < SLEEP_REAL_MIN:
                continue
            if d.isoformat() in point_days:
                continue
            raw.append((d, float(r["val"])))
    pts = compute_trend(metric, raw, today)
    if not pts:
        return None
    return {"label": label, "points": pts}


def x4_is_true_pace(db_path: str, uid: str) -> bool:
    """Whether the 4x4 figure still stands on true pace, because no run has its pace as run yet."""
    with db.ro(db_path) as c:
        return c.execute("SELECT 1 FROM runs WHERE user_id=? AND session_name=? AND reps_done>=? AND work_pace_actual_s_per_km>0 LIMIT 1",
                         (uid, X4_NAME, X4_REPS)).fetchone() is None


def read_trend(
    db_path: str,
    uid: str,
    metric: str,
    now: datetime | None = None,
    *,
    enabled: bool = True,
) -> dict[str, Any] | None:
    """Read up to 184 daily points in [today-183, today] for one deck fitness metric, or None if `uid` does not exist."""
    if metric not in METRICS:
        raise ValueError(f"unknown metric: {metric}")
    now = now or now_utc()
    seed_vo2_once(db_path, enabled=enabled, now=now)
    if metric == "habit_score":
        hs.ensure_finalized(db_path, uid, now)
    with db.ro(db_path) as c:
        c.execute("BEGIN")
        try:
            loaded = _read_source_rows_c(c, uid, now, metrics=(metric,))
            if loaded is None:
                return None
            today, vital_points, _, _, max_v = loaded
            u = c.execute("SELECT zone_id, overlay_optin FROM users WHERE id=?", (uid,)).fetchone()
            if metric == "habit_score":
                today = hs.habit_today(u["zone_id"], now)   # a habit day runs to 04:00
            points = compute_trend(metric, vital_points[metric], today)
            shown = metric in RUN_METRICS or u["overlay_optin"]
            older = None if not shown else _read_older_points(
                c,
                uid,
                metric,
                today,
                vital_points[metric],
                frozenset(p[0] for p in points),
                max_v=max_v,
            )
        finally:
            if c.in_transaction:
                c.rollback()
    out: dict[str, Any] = {
        "v": 1,
        "day": today.isoformat(),
        "metric": metric,
        "points": points,
    }
    if older is not None:
        out["older"] = older
    if metric == "habit_score":
        # What Health Supreme's 30-day trend shows beside the bars. Today can still change and is not in the averages.
        done = [(d, v) for d, v in vital_points[metric] if d < today]
        out["live_day"] = today.isoformat() if points and points[-1][0] == today.isoformat() else None
        out["avg_7d"], out["avg_30d"] = hs.average_of(done, today, 7)[0], hs.average_of(done, today, 30)[0]
    return out


def read_coach_reply(db_path: str, uid: str, msg_mac: str) -> dict[str, Any] | None:
    """Reply status for a job submitted through POST /internal/coach/message.

    Returns None when unknown (404). Never returns a reply before the coach has actually sent it (state='sent'),
    and treats cancelled / failed / missing jobs as failed.
    """
    with db.ro(db_path) as c:
        job = c.execute(
            "SELECT id, state, merged_into FROM coach_jobs WHERE user_id=? AND msg_mac=?",
            (uid, msg_mac),
        ).fetchone()
        if job is None:
            return None
        seen: set[int] = {job["id"]}
        while job["state"] == "merged":
            nxt = job["merged_into"]
            if nxt is None or nxt in seen:
                return {"state": "failed"}
            seen.add(nxt)
            job = c.execute(
                "SELECT id, state, merged_into FROM coach_jobs WHERE user_id=? AND id=?",
                (uid, nxt),
            ).fetchone()
            if job is None:
                return {"state": "failed"}
        st = job["state"]
        if st in ("pending", "running", "replied", "sending"):
            return {"state": "pending"}
        if st == "sent":
            row = c.execute(
                "SELECT text FROM coach_messages WHERE user_id=? AND job_id=? AND role='coach' "
                "ORDER BY id DESC LIMIT 1",
                (uid, job["id"]),
            ).fetchone()
            if row is None or not row["text"]:
                return {"state": "failed"}
            return {"state": "replied", "text": validator.plain(row["text"])}
        return {"state": "failed"}
