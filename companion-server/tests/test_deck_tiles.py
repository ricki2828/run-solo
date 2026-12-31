"""GET /v1/overlay/tiles. Invented figures only. deck_face_cases.json is written from the plug-in and shared with its tests."""
import json
import os
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

import pytest

from companion import db, deck_tiles as dt
from companion.timeutil import to_local
from tests.test_deck_fitness import auth, dc, oc, today_of, vital_item  # noqa: F401

CASES = json.loads((Path(__file__).parent / "fixtures/deck_face_cases.json").read_text())


@pytest.mark.parametrize("c", CASES, ids=lambda c: f"{c['metric']}-{c['value']}")
def test_same_figure_and_colour_as_the_deck(c):
    assert dt.big(c["metric"], c["value"]) == c["big"].removesuffix(" kg")
    assert dt.colour(c["metric"], c) == c["face"]


def test_every_tile_metric_has_cases():
    assert {c["metric"] for c in CASES} == {row[0] for row in dt.LAYOUT}


T = date(2030, 5, 30)


def p(n, v):
    return [(T - timedelta(days=n)).isoformat(), v]


def test_usual_is_a_90_day_average():
    # 184 days, the older half at 40 and the newer at 80: each day averages itself and the 89 before it.
    got = dict(dt.averages("recovery", [p(n, 40 if n >= 90 else 80) for n in range(183, -1, -1)], T, 90))
    assert len(got) == 90 and got[T] == 80 and got[T - timedelta(days=45)] == pytest.approx((45 * 80 + 45 * 40) / 90)
    assert dt.averages("recovery", [p(n, 60) for n in range(20, -1, -1)] + [p(-1, 0)], T, 90)[-1] == (T, 60)     # not tomorrow


def test_daily_line_is_a_7_day_average_with_gaps():
    vals = [p(n, 50 if n >= 40 else 80) for n in range(120, -1, -1)]
    got = dt.trend("recovery", vals, T, 30)
    assert (got["period"], got["change"], got["dir"]) == ("30d", "steady", "")
    assert len(got["line"]) == 1 and len(got["line"][0]) == 30 and got["line"][0][-1][0] == 1.0 and 0 <= got["line"][0][0][0] < 0.05
    assert len({y for _, y in got["line"][0]}) == 1 and got["usual"][0][0][1] < got["usual"][0][-1][1] < got["line"][0][0][1]
    # Ten days without a reading: two pieces, and the usual runs on through.
    gap = dt.trend("recovery", [v for n, v in zip(range(120, -1, -1), vals) if not 10 <= n < 20], T, 30)
    assert len(gap["line"]) == 2 and len(gap["usual"]) == 1 and len(gap["usual"][0]) == 30
    for piece in gap["line"] + gap["usual"]:
        assert all(0 <= x <= 1 and 0 <= y <= 1 for x, y in piece)


def test_a_line_that_starts_late_says_so():
    """Old readings, a month off, then two weeks: the change is over the two weeks, so the label is too."""
    got = dt.trend("recovery", [p(n, 60) for n in range(120, 60, -1)] + [p(n, 60) for n in range(14, -1, -1)], T, 30)
    assert (got["period"], got["line"][0][0][0]) == ("12d", 0.0)


def test_change_in_words():
    ramp = lambda m, a, b: dt.trend(m, [p(n, a if n > 29 else b if n < 7 else (a + b) / 2) for n in range(60, -1, -1)], T, 30)  # noqa: E731
    w = lambda r: (r["period"], r["change"], r["dir"])  # noqa: E731
    assert w(ramp("sleep_min", 400, 435)) == ("30d", "33 min", "up")     # day 29 back already holds one middle day
    assert w(ramp("recovery", 60, 50)) == ("30d", "9 pts", "down")
    assert dt._change("recovery", 1.2) == ("1 pt", "up")
    assert dt._change("strain", -1.24) == ("1.2", "down") and dt._change("strain", 0.04) == ("steady", "")
    assert dt._change("run_5k_s", -60) == ("12s faster", "up") and dt._change("run_8k_s", 48) == ("6s slower", "down")
    assert dt._change("x4_pace_s", -0.4) == ("steady", "")


def test_strain_line_stops_yesterday():
    """The day's strain is still growing: a morning's 1.0 must not pull the line down."""
    got = dt.trend("strain", [p(n, 12) for n in range(60, 0, -1)] + [p(0, 1)], T, 30)
    assert (got["change"], got["dir"]) == ("steady", "") and got["line"][0][-1][0] < 1


def test_line_of_runs():
    runs = [p(100, 1500), p(80, 1500), p(20, 1400), p(10, 1300), p(0, 1200)]
    assert dt.recent("run_5k_s", runs[::-1], T, 90) == [[(T - timedelta(days=80), 1500), (T - timedelta(days=20), pytest.approx(4400 / 3)),
                                                       (T - timedelta(days=10), 1400), (T, 1300)]]
    got = dt.trend("run_5k_s", runs, T, 90)
    assert (got["period"], got["change"], got["dir"]) == ("90d", "40s faster", "up")
    ys = [y for _, y in got["line"][0]]
    assert ys == sorted(ys) and ys[-1] == 1.0                                          # faster is up
    assert dt.trend("run_5k_s", runs[3:], T, 90) == dt._NO_TREND
    # A short history says how short, and still fills the tile.
    young = dt.trend("x4_pace_s", [p(28, 250), p(14, 247), p(2, 244)], T, 90)
    assert (young["period"], young["line"][0][0][0]) == ("28d", 0.0)
    assert dt.trend("x4_pace_s", [p(50, 250), p(30, 247), p(10, 244)], T, 90)["period"] == "50d"


def get(dc, tok=None):  # noqa: F811
    return dc.get("/v1/overlay/tiles", headers=auth(tok or dc.hub))


def test_route(dc):  # noqa: F811
    t = today_of(dc)
    r = get(dc)
    assert r.status_code == 200 and r.headers["cache-control"] == "no-store"
    empty = r.json()
    assert [x["key"] for x in empty["tiles"]] == [row[0] for row in dt.LAYOUT]
    assert {(x["big"], x["colour"], x["as_of"]) for x in empty["tiles"]} == {("?", "dark", None)}
    items = [vital_item(t - timedelta(days=n), "recovery", 60.0 + n) for n in range(20)] + [
        vital_item(t, "strain", 9.0, low=7.6, high=11.4), vital_item(t - timedelta(days=9), "body_fat_pct", 17.5)]
    assert dc.post("/v1/overlay/vitals", json={"items": items}, headers=auth(dc.hub)).status_code == 200
    j = get(dc).json()
    by = {x["key"]: x for x in j["tiles"]}
    assert (j["v"], j["day"]) == (1, t.isoformat()) and abs(j["made_at"]) > 1_000_000_000
    assert by["recovery"] == {"key": "recovery", "title": "Recovery", "app": "health", "big": "60%", "colour": "amber", "as_of": t.isoformat(),
                              "words": "today", "with_day": False, "day_only": True, "line": by["recovery"]["line"],
                              "usual": by["recovery"]["usual"], "period": "17d", "change": by["recovery"]["change"], "dir": "down"}
    assert len(by["recovery"]["line"][0]) == 18 and len(by["recovery"]["usual"][0]) == 7      # from the 3rd reading on; from the 14th
    assert (by["strain"]["words"], by["strain"]["colour"]) == ("target 8-11", "green")
    assert (by["body_fat_pct"]["big"], by["body_fat_pct"]["with_day"], by["body_fat_pct"]["as_of"]) == ("17.5%", True, (t - timedelta(days=9)).isoformat())
    assert len(json.dumps(j)) < 20_000


def test_who_may_read(dc):  # noqa: F811
    assert dc.get("/v1/overlay/tiles").status_code == 401
    assert get(dc, dc.gym).status_code == 404 and get(dc, dc.token).status_code == 404
    object.__setattr__(dc.svc.s, "deck_fitness", False)
    assert get(dc).status_code == 404


def test_own_limit(dc):  # noqa: F811
    codes = [get(dc).status_code for _ in range(400)]
    assert codes[0] == 200 and codes[-1] == 429
    assert dc.get("/v1/overlay", headers=auth(dc.hub)).status_code == 200       # the hub's own calls are not spent


def test_sample_reply(monkeypatch):
    """fixtures/deck_tiles_reply.json is what the phone's own tests read (Health Supreme, test/hs/fixtures): change both together.
    07:00 in Singapore, still the day before in UTC. Invented figures."""
    now = datetime(2030, 1, 4, 23, 0, tzinfo=timezone.utc)
    t = to_local(now, "Asia/Singapore").date()
    values = {"recovery": 81, "strain": 12.3, "sleep_min": 648, "fitness_age": 38.8, "vo2": 48.8, "weight_kg": 108.8, "body_fat_pct": 28.8,
              "run_5k_s": 1728, "run_8k_s": 2928, "x4_pace_s": None, "chin_ups": 18}
    ago = {"vo2": 8, "body_fat_pct": 3, "run_5k_s": 8, "run_8k_s": 3, "chin_ups": 8}
    real = dt.df.summarize_metric
    metrics = {k: real(k, [] if v is None else [(t - timedelta(days=ago.get(k, 0) + n), v) for n in range(7 if k == "sleep_min" else 1)][::-1], t, low=14.0 if k == "strain" else None,
                       high=17.0 if k == "strain" else None) for k, v in values.items()}
    monkeypatch.setattr(dt, "now_utc", lambda: now)
    monkeypatch.setattr(dt.df, "x4_is_true_pace", lambda *a: False)
    monkeypatch.setattr(dt.df, "read_fitness", lambda *a, **k: {"v": 1, "day": t.isoformat(), "metrics": metrics})
    monkeypatch.setattr(dt.df, "read_trend", lambda db_path, uid, m, **k: {
        "points": [] if values[m] is None else [[(t - timedelta(days=n)).isoformat(), values[m] * (1 + (n % 5) / 20)] for n in (range(28, -1, -4) if m in dt._TIME else range(182, -1, -2))]})
    got = json.loads(json.dumps(dt.read_tiles("", "", enabled=True)))
    path = Path(__file__).parent / "fixtures/deck_tiles_reply.json"
    if os.environ.get("WRITE_SAMPLE"):
        path.write_text(json.dumps(got, indent=1) + "\n")
    assert got == json.loads(path.read_text())
    assert got["day"] == "2030-01-05"
    words = {x["key"]: x["words"] for x in got["tiles"]}
    assert (words["run_5k_s"], words["run_8k_s"], words["x4_pace_s"]) == ("28:48, ", "48:48, ", "none in 30 days")
    assert [x["big"] for x in got["tiles"] if x["app"] == "run"][:2] == ["5:46", "6:06"]      # 1728 s / 5, 2928 s / 8
