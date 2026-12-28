"""Ready-made tiles for the phone's home-screen widget (GET /v1/overlay/tiles).

The figures, limits and number formats are the desk deck's own (plug-in `keys.js`, `trend.js`): both sides are held to
tests/fixtures/deck_face_cases.json. The phone draws what it gets, so a new limit needs no new app. Words that depend on the
phone's day ("today", a date) are left to the phone: it may show this reply long after it was made."""
from __future__ import annotations

import math
from datetime import date, timedelta
from decimal import ROUND_HALF_UP, Decimal
from typing import Any

from . import deck_fitness as df
from .timeutil import now_utc


def _round(v: float) -> int:            # Math.round
    return math.floor(v + 0.5)


def _one(v: float) -> str:              # toFixed(1): half up on the exact value, where Python's own format is half to even
    return str(Decimal(v).quantize(Decimal("0.1"), ROUND_HALF_UP))


def _minutes(v: float) -> str:
    s = max(0, _round(v))
    return f"{s // 60}:{s % 60:02d}"


# Seconds, faster is better: green up to the first, amber up to the second.
_TIME = {"run_5k_s": (22 * 60, 23 * 60), "run_8k_s": (40 * 60, 43 * 60), "x4_pace_s": (4 * 60, 4 * 60 + 10)}

_KM = {"run_5k_s": 5, "run_8k_s": 8}


def big(metric: str, v: float) -> str:
    if metric == "recovery":
        return f"{_round(v)}%"
    if metric in _TIME:             # minutes per km on all three, so that they compare
        return _minutes(v / _KM.get(metric, 1))
    if metric == "sleep_min":
        return f"{_round(v) // 60}h{_round(v) % 60:02d}"
    if metric == "chin_ups":
        return str(_round(v))
    return _one(v) + ("%" if metric == "body_fat_pct" else "")


def _up(v: float, green: float, amber: float) -> str:
    return "green" if v >= green else "amber" if v >= amber else "red"


def colour(metric: str, m: dict[str, Any]) -> str:
    v = m["value"]
    if metric == "recovery":
        return _up(_round(v), 67, 34)
    if metric == "sleep_min":
        return _up(_round(v), 7 * 60, 6 * 60)
    if metric == "chin_ups":
        return _up(_round(v), 15, 10)
    if metric in _TIME:
        green, amber = _TIME[metric]
        return "green" if _round(v) <= green else "amber" if _round(v) <= amber else "red"
    x = float(_one(v))
    if metric == "vo2":
        return _up(x, 53, 50)
    if metric == "body_fat_pct":
        return "green" if x < 13 else "amber" if x < 17 else "red"
    if metric == "weight_kg":
        return "green" if 76 <= x <= 78 else "amber" if 74 <= x <= 80 else "red"
    if metric == "strain":
        if m["low"] is None or m["high"] is None:
            return "dark"
        return "amber" if x < float(_one(m["low"])) else "green" if x <= float(_one(m["high"])) else "red"
    return "dark" if m["colour"] == "none" else m["colour"]


# metric, title, app, words under the figure, the day after those words, figure of one day only, days of trend (0 = none)
LAYOUT: tuple[tuple[str, str, str, str, bool, bool, int], ...] = (
    ("recovery", "Recovery", "health", "today", False, True, 90),
    ("strain", "Strain", "health", "today", False, True, 90),
    ("sleep_min", "Avg sleep", "health", "7 nights", False, False, 90),
    ("fitness_age", "Fitness age", "health", "today", False, True, 0),
    ("vo2", "VO2 max", "health", "", True, False, 0),
    ("weight_kg", "Weight", "health", "kg, average", False, False, 0),
    ("body_fat_pct", "Body fat", "health", "", True, False, 0),
    ("run_5k_s", "5 km pace", "run", "", True, False, 90),
    ("run_8k_s", "8 km pace", "run", "", True, False, 90),
    ("x4_pace_s", "4x4 pace", "run", "per km, ", True, False, 90),
    ("chin_ups", "Chin-ups", "gym", "best, ", True, False, 0),
)
# The least height of the chart in the metric's own unit, so that a steady average looks steady.
_MIN_SPAN = {"recovery": 12, "strain": 2, "sleep_min": 40, "run_5k_s": 90, "run_8k_s": 120, "x4_pace_s": 12}
AVERAGE_DAYS = 90
_ENOUGH = 14            # readings before a daily figure has an average worth drawing


def averages(metric: str, points: list[list[Any]], today: date, days: int) -> list[tuple[date, float]]:
    """The mean of the 90 days up to and including each day: for each of the last `days` days, or for runs each day with a run."""
    pts = [(date.fromisoformat(d), float(v)) for d, v in points]
    pts = [(d, v) for d, v in pts if d <= today]
    run = metric in _TIME
    ends = sorted({d for d, _ in pts}) if run else [today - timedelta(days=n) for n in range(days - 1, -1, -1)]
    out = []
    for end in ends:
        if (today - end).days >= days:
            continue
        window = [v for d, v in pts if 0 <= (end - d).days < AVERAGE_DAYS]
        if len(window) >= (1 if run else _ENOUGH):
            out.append((end, sum(window) / len(window)))
    return out


def line(metric: str, points: list[list[Any]], today: date, days: int) -> list[list[list[float]]]:
    """The 90-day rolling average as one piece of [x, y] in 0..1 (x 1 = today, y 1 = top; faster is up)."""
    pts = averages(metric, points, today, days)
    if len(pts) < 3:
        return []
    lo, hi = min(v for _, v in pts), max(v for _, v in pts)
    pad = max(0.0, (_MIN_SPAN[metric] - (hi - lo)) / 2)
    lo, hi = lo - pad, hi + pad
    span = max(1, (today - pts[0][0]).days)
    up = [(1 - (today - d).days / span, (v - lo) / (hi - lo)) for d, v in pts]
    return [[[round(x, 3), round(1 - y if metric in _TIME else y, 3)] for x, y in up]]


def read_tiles(db_path: str, uid: str, *, enabled: bool) -> dict[str, Any] | None:
    fit = df.read_fitness(db_path, uid, enabled=enabled)
    if fit is None:
        return None
    today = date.fromisoformat(fit["day"])
    tiles = []
    for metric, title, app, words, with_day, day_only, days in LAYOUT:
        m = fit["metrics"][metric]
        t: dict[str, Any] = {"key": metric, "title": title, "app": app}
        if m["state"] == "missing" or m["value"] is None:
            none = "none in 30 days" if metric in _TIME else "no reading"
            tiles.append({**t, "big": "?", "colour": "dark", "as_of": None, "words": none, "with_day": False, "day_only": False, "line": []})
            continue
        if metric == "strain" and m["low"] is not None and m["high"] is not None:
            words = f"target {_round(m['low'])}-{_round(m['high'])}"
        if metric in _KM:           # the whole time of that run
            words = f"{_minutes(m['value'])}, "
        pieces: list[list[list[float]]] = []
        if days:
            tr = df.read_trend(db_path, uid, metric, enabled=enabled) or {"points": []}
            pieces = line(metric, tr.get("older", {}).get("points", []) + tr["points"], today, days)
        tiles.append({**t, "big": big(metric, m["value"]), "colour": colour(metric, m), "as_of": m["as_of"], "words": words,
                      "with_day": with_day and m["as_of"] is not None, "day_only": day_only, "line": pieces})
    return {"v": 1, "day": fit["day"], "made_at": int(now_utc().timestamp()), "tiles": tiles}
