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


def test_line_is_a_90_day_average():
    t = date(2030, 5, 30)
    p = lambda n, v: [(t - timedelta(days=n)).isoformat(), v]  # noqa: E731
    # 184 days, the older half at 40 and the newer at 80: each day averages itself and the 89 before it.
    got = dict(dt.averages("recovery", [p(n, 40 if n >= 90 else 80) for n in range(183, -1, -1)], t, 90))
    assert len(got) == 90 and got[t] == 80 and got[t - timedelta(days=45)] == pytest.approx((45 * 80 + 45 * 40) / 90)
    assert got[t - timedelta(days=89)] == pytest.approx((80 + 89 * 40) / 90)
    # Weeks without readings do not break it, and one odd day hardly moves it.
    gap = dt.line("recovery", [p(n, 100 if n == 5 else 60) for n in range(183, -1, -1) if not 20 < n < 50], t, 90)
    assert len(gap) == 1 and len(gap[0]) == 90 and all(0.4 < y < 0.6 for _, y in gap[0])
    assert [x for x, _ in gap[0]] == sorted(x for x, _ in gap[0]) and (gap[0][0][0], gap[0][-1][0]) == (0.0, 1.0)
    # Too few readings: no line yet. A reading of tomorrow does not count.
    assert dt.line("recovery", [p(n, 60) for n in range(12, -1, -1)], t, 90) == []
    assert dt.averages("recovery", [p(n, 60) for n in range(20, -1, -1)] + [p(-1, 0)], t, 90)[-1] == (t, 60)


def test_line_of_runs():
    t = date(2030, 5, 30)
    p = lambda n, v: [(t - timedelta(days=n)).isoformat(), v]  # noqa: E731
    runs = [p(100, 1500), p(20, 1400), p(10, 1300), p(0, 1200)]
    assert dt.averages("run_5k_s", runs, t, 90) == [(t - timedelta(days=20), 1450), (t - timedelta(days=10), 1350), (t, 1300)]
    assert dt.line("run_5k_s", runs, t, 90) == [[[0.0, 0.0], [0.5, 0.667], [1.0, 1.0]]]       # faster is up
    assert dt.line("run_5k_s", runs[2:], t, 90) == []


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
                              "words": "today", "with_day": False, "day_only": True, "line": by["recovery"]["line"]}
    assert len(by["recovery"]["line"][0]) == 7          # from the 14th reading on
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
