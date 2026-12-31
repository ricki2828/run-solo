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
        return "amber" if x < float(_one(m["low"])) else "green"
    return "dark" if m["colour"] == "none" else m["colour"]


# metric, title, app, words under the figure, the day after those words, figure of one day only, days the line covers (0 = no line)
LAYOUT: tuple[tuple[str, str, str, str, bool, bool, int], ...] = (
    ("recovery", "Recovery", "health", "today", False, True, 30),
    ("strain", "Strain", "health", "today", False, True, 30),
    ("sleep_min", "Avg sleep", "health", "7 nights", False, False, 30),
    ("fitness_age", "Fitness age", "health", "today", False, True, 0),
    ("vo2", "VO2 max", "health", "", True, False, 0),
    ("weight_kg", "Weight", "health", "kg, average", False, False, 0),
    ("body_fat_pct", "Body fat", "health", "", True, False, 0),
    ("run_5k_s", "5 km pace", "run", "", True, False, 90),
    ("run_8k_s", "8 km pace", "run", "", True, False, 90),
    ("x4_pace_s", "4x4 pace", "run", "per km, ", True, False, 90),
    ("chin_ups", "Pull-ups", "gym", "best, ", True, False, 0),
)
# The least height of the chart in the metric's own unit, so that a steady average looks steady.
_MIN_SPAN = {"recovery": 36, "strain": 7, "sleep_min": 130, "run_5k_s": 90, "run_8k_s": 120, "x4_pace_s": 12}
_WEEK_NEEDS = 3         # readings in 7 days, or the line has a gap
_NO_TREND: dict[str, Any] = {"line": [], "usual": [], "period": "", "change": "", "dir": ""}
_RUNS = 3               # runs in one point of a run tile's line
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


def recent(metric: str, points: list[list[Any]], last: date, days: int) -> list[list[tuple[date, float]]]:
    """The bold line, in pieces: the mean of 7 days for each day (a gap where too few have a reading), of 3 runs for each run."""
    pts = sorted((date.fromisoformat(d), float(v)) for d, v in points)
    pts = [(d, v) for d, v in pts if d <= last]
    if metric in _TIME:
        means = [(d, [v for _, v in pts[max(0, i + 1 - _RUNS):i + 1]]) for i, (d, _) in enumerate(pts)]
        out = [(d, sum(v) / len(v)) for d, v in means if (last - d).days < days]
        return [out] if out else []
    pieces: list[list[tuple[date, float]]] = [[]]
    for n in range(days - 1, -1, -1):
        end = last - timedelta(days=n)
        week = [v for d, v in pts if 0 <= (end - d).days < 7]
        if len(week) >= _WEEK_NEEDS:
            pieces[-1].append((end, sum(week) / len(week)))
        elif pieces[-1]:
            pieces.append([])
    return [p for p in pieces if p]


def _change(metric: str, d: float) -> tuple[str, str]:
    """What the line did from end to end, in words, and which way the arrow points (faster is up)."""
    if metric in _TIME:             # per km, like the big figure
        n = _round(abs(d) / _KM.get(metric, 1))
        return (f"{n}s {'faster' if d < 0 else 'slower'}", "up" if d < 0 else "down") if n else ("steady", "")
    way = "up" if d > 0 else "down"
    if metric == "strain":
        return (_one(abs(d)), way) if _one(abs(d)) != "0.0" else ("steady", "")
    n = _round(abs(d))
    unit = "min" if metric == "sleep_min" else "pt" if n == 1 else "pts"
    return (f"{n} {unit}", way) if n else ("steady", "")


def trend(metric: str, points: list[list[Any]], today: date, days: int) -> dict[str, Any]:
    """`line` (recent average) and `usual` (90-day average) on one scale, as pieces of [x, y] in 0..1 (x 1 = today, y 1 = top;
    faster is up), and the words over them. All empty until there are 3 points."""
    last = today - timedelta(days=1) if metric == "strain" else today       # today's strain is still growing
    bold = recent(metric, points, last, days)
    flat = [p for piece in bold for p in piece]
    if len(flat) < 3:
        return _NO_TREND
    first = flat[0][0]
    usual = [p for p in averages(metric, points, last, days) if p[0] >= first]
    # A line that starts later says so. Runs are days apart, so for them an older run is enough to call it the whole period.
    start = min(date.fromisoformat(d) for d, _ in points) if metric in _TIME else first
    span = days if (today - start).days >= days * 0.9 else max(1, (today - first).days)
    every = [v for _, v in flat + usual]
    lo, hi = min(every), max(every)
    pad = max(0.0, (_MIN_SPAN[metric] - (hi - lo)) / 2)
    lo, hi = lo - pad, hi + pad

    def place(piece: list[tuple[date, float]]) -> list[list[float]]:
        out = []
        for d, v in piece:
            y = (v - lo) / (hi - lo)
            out.append([round(1 - (today - d).days / span, 3), round(1 - y if metric in _TIME else y, 3)])
        return out

    words, way = _change(metric, flat[-1][1] - flat[0][1])
    return {"line": [place(p) for p in bold], "usual": [place(usual)] if len(usual) > 1 else [], "period": f"{span}d", "change": words, "dir": way}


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
            tiles.append({**t, "big": "?", "colour": "dark", "as_of": None, "words": none, "with_day": False, "day_only": False, **_NO_TREND})
            continue
        if metric == "strain" and m["low"] is not None and m["high"] is not None:
            words = f"target {_round(m['low'])}-{_round(m['high'])}"
        if metric in _KM:           # the whole time of that run
            words = f"{_minutes(m['value'])}, "
        if metric == "x4_pace_s" and df.x4_is_true_pace(db_path, uid):
            words = "true pace, "
        lines = _NO_TREND
        if days:
            tr = df.read_trend(db_path, uid, metric, enabled=enabled) or {"points": []}
            lines = trend(metric, tr.get("older", {}).get("points", []) + tr["points"], today, days)
        tiles.append({**t, "big": big(metric, m["value"]), "colour": colour(metric, m), "as_of": m["as_of"], "words": words,
                      "with_day": with_day and m["as_of"] is not None, "day_only": day_only, **lines})
    return {"v": 1, "day": fit["day"], "made_at": int(now_utc().timestamp()), "tiles": tiles}
