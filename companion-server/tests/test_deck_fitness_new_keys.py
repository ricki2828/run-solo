"""Deck keys of 28 Dec 2026: best 8 km, Norwegian 4x4 pace, average sleep. Invented figures only."""
import json
from datetime import date, datetime, timedelta, timezone

import pytest

from companion import db
from companion import deck_fitness as df
from companion.timeutil import iso
from tests.test_deck_fitness import auth, dc, deck_auth, oc, today_of  # noqa: F401

T = date(2030, 1, 15)


def ago(n):
    return T - timedelta(days=n)


@pytest.mark.parametrize("metric,cases", [
    ("run_8k_s", [(2399, "green"), (2400.4, "green"), (2400.5, "amber"), (2580.4, "amber"), (2580.5, "red")]),
    ("x4_pace_s", [(230, "green"), (240.4, "green"), (240.5, "amber"), (250.4, "amber"), (250.5, "red")]),
    ("sleep_min", [(480, "green"), (419.5, "green"), (419.4, "amber"), (359.5, "amber"), (359.4, "red")]),
])
def test_limits_on_the_number_shown(metric, cases):
    for v, colour in cases:
        assert df.compute_colour(metric, v, None, 0) == ("ok", colour), v
    assert df.compute_colour(metric, None, None, 0) == ("missing", "none")


def test_windows():
    s = df.summarize_metric("run_8k_s", [(ago(30), 2300.0), (ago(29), 2500.0), (ago(3), 2600.0)], T)
    assert (s["value"], s["as_of"], s["window"], s["dir"]) == (2500.0, ago(29).isoformat(), None, None)
    s = df.summarize_metric("x4_pace_s", [(ago(20), 230.0), (ago(4), 245.0)], T)
    assert (s["value"], s["as_of"], s["window"]) == (245.0, ago(4).isoformat(), None)      # the latest, not the best
    assert df.summarize_metric("x4_pace_s", [(ago(30), 230.0)], T)["state"] == "missing"
    nights = [(ago(7), 100.0), (ago(6), 400.0), (ago(4), 420.0), (ago(1), 380.0), (T, 400.0)]
    s = df.summarize_metric("sleep_min", nights, T)
    assert (s["value"], s["as_of"], s["window"], s["base"], s["colour"]) == (400.0, T.isoformat(), "7d", None, "amber")
    assert df.summarize_metric("sleep_min", nights[:4], T)["state"] == "missing"            # three nights are too few


def test_fastest_from_splits_needs_n_whole_km():
    splits = [{"km": 1.0, "pace_s": p} for p in (400, 300, 300, 300, 300, 300, 300, 300, 310)]
    assert df.fastest_from_splits(json.dumps(splits), 8) == 2410.0
    assert df.fastest_from_splits(json.dumps(splits[:7]), 8) is None
    splits[4]["km"] = 0.7
    assert df.fastest_from_splits(json.dumps(splits), 8) is None


def test_read_from_the_database(dc):  # noqa: F811
    t = today_of(dc)
    now = datetime(t.year, t.month, t.day, 4, tzinfo=timezone.utc)   # the fixture runs on its own clock
    day = lambda n: (t - timedelta(days=n)).isoformat()  # noqa: E731

    def run(c, rid, days, **over):
        r = {"user_id": dc.uid, "run_id": rid, "start_utc": iso(now - timedelta(days=days)), "end_utc": iso(now - timedelta(days=days)),
             "utc_offset_min": 0, "zone_id": "UTC", "type": "interval", "duration_s": 1500, "distance_m": 4900, "received_at": "t", "stale": 0, **over}
        c.execute(f"INSERT INTO runs ({','.join(r)}) VALUES ({','.join('?' * len(r))})", tuple(r.values()))

    with db.tx(dc.svc.s.db_path) as c:
        x4 = {"session_name": "Norwegian 4x4", "reps_done": 4}
        run(c, "x_old", 9, work_pace_s_per_km=241.0, **x4)
        run(c, "x_new", 5, work_pace_s_per_km=244.5, **x4)
        run(c, "x_short", 2, work_pace_s_per_km=235.0, session_name="Norwegian 4x4", reps_done=1)
        run(c, "x_other", 1, work_pace_s_per_km=200.0, session_name="8 x 400 m", reps_done=8)
        run(c, "late_easy", 6, type="easy", distance_m=8100, stale=1)
        c.execute("INSERT INTO run_shape (user_id, run_id, splits_json) VALUES (?,?,?)",
                  (dc.uid, "late_easy", json.dumps([{"km": 1.0, "pace_s": 310.0}] * 8 + [{"km": 0.1, "pace_s": 300.0}])))
        for n, source, mins in ((0, "strap", 400), (1, "strap", 420), (2, "strap", 35), (3, "strap", 0), (4, "strap", 380), (5, "health_connect", 440)):
            c.execute("INSERT INTO overlay_measured (user_id, day, source, sleep_min, coverage_pct) VALUES (?,?,?,?,100)", (dc.uid, day(n), source, mins))
        for n, mins in ((40, 430.0), (39, 60.0), (3, 500.0)):
            c.execute("INSERT INTO whoop_daily (user_id, day, sleep_min) VALUES (?,?,?)", (dc.uid, day(n), mins))
    m = dc.get("/internal/deck/fitness", headers=deck_auth()).json()["metrics"]
    assert (m["x4_pace_s"]["value"], m["x4_pace_s"]["as_of"], m["x4_pace_s"]["colour"]) == (244.5, day(5), "amber")
    assert (m["run_8k_s"]["value"], m["run_8k_s"]["as_of"], m["run_8k_s"]["colour"]) == (2480.0, day(6), "amber")
    assert (m["sleep_min"]["value"], m["sleep_min"]["as_of"]) == (410.0, day(0))             # 35 and 0 minutes are no nights
    trend = lambda k: dc.get(f"/internal/deck/trend?metric={k}", headers=deck_auth()).json()  # noqa: E731
    assert trend("x4_pace_s")["points"] == [[day(9), 241.0], [day(5), 244.5]]
    assert trend("run_8k_s")["points"] == [[day(6), 2480.0]]
    s = trend("sleep_min")
    assert [p[1] for p in s["points"]] == [440.0, 380.0, 420.0, 400.0]
    assert s["older"] == {"label": "WHOOP", "points": [[day(40), 430.0]]}
    # True pace stands in only until the app has sent a pace as run; from then on only paces as run count.
    db_path = dc.svc.s.db_path
    tile = lambda: next((x["big"], x["words"]) for x in dc.get("/v1/overlay/tiles", headers=auth(dc.hub)).json()["tiles"] if x["key"] == "x4_pace_s")  # noqa: E731
    assert df.x4_is_true_pace(db_path, dc.uid) and tile() == ("4:05", "true pace, ")
    with db.tx(db_path) as c:
        c.execute("UPDATE runs SET work_pace_actual_s_per_km=199.0 WHERE run_id IN ('x_short','x_other')")
    assert df.x4_is_true_pace(db_path, dc.uid)          # not a whole 4x4: says nothing
    with db.tx(db_path) as c:
        c.execute("UPDATE runs SET work_pace_actual_s_per_km=252.0 WHERE run_id='x_new'")
    assert trend("x4_pace_s")["points"] == [[day(5), 252.0]] and tile() == ("4:12", "per km, ")
    with db.tx(db_path) as c:
        c.execute("UPDATE runs SET work_pace_actual_s_per_km=249.0 WHERE run_id='x_old'")
    assert trend("x4_pace_s")["points"] == [[day(9), 249.0], [day(5), 252.0]]
