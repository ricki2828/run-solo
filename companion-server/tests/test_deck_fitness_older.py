"""Deck fitness section 6 ("older" points) and estimated=0 filtering in read_fitness / read_trend.
All numbers are synthetic."""
from __future__ import annotations

import logging
from datetime import timedelta

from companion import db
from companion import deck_fitness as df
from conftest import auth
from test_deck_fitness import DECK_TOKEN, dc, deck_auth, vital_item  # noqa: F401
from test_overlay import frozen_clock, now_utc, oc, today_of  # noqa: F401


def _ins_ha(c, uid, day, v, ha_val, *, estimated=0):
    c.execute(
        "INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, "
        "factors_json, computed_at, estimated) VALUES (?,?,?,40.0,0.0,?,'[]','2026-11-24T09:00:00Z',?)",
        (uid, day.isoformat(), v, ha_val, estimated),
    )


def test_read_fitness_uses_highest_formula_estimated_zero_only_and_never_whoop(dc):
    t = today_of(dc)
    with db.tx(dc.svc.s.db_path) as c:
        # 20 WHOOP days of recovery/strain -> must NEVER enter read_fitness value/base/colour
        for k in range(1, 21):
            c.execute(
                "INSERT INTO whoop_daily VALUES (?,?,72.0,13.5,54.0,65.0,420.0,180.0)",
                (dc.uid, (t - timedelta(days=k)).isoformat()),
            )
        # 20 v2 rows (estimated=0) + 20 v3 estimated=1 rows + 2 v3 estimated=0 rows (t-1, t)
        for k in range(1, 21):
            _ins_ha(c, dc.uid, t - timedelta(days=k), 2, 37.0, estimated=0)
        for k in range(2, 22):
            _ins_ha(c, dc.uid, t - timedelta(days=k), 3, 36.0, estimated=1)
        _ins_ha(c, dc.uid, t - timedelta(days=1), 3, 39.0, estimated=0)
        _ins_ha(c, dc.uid, t, 3, 38.5, estimated=0)

    # Own recovery only on today (so without WHOOP, base_n MUST be 0 -> building/none!)
    assert dc.post("/v1/overlay/vitals", json={"items": [vital_item(t, "recovery", 64.0)]},
                   headers=auth(dc.hub)).status_code == 200

    fit = dc.get("/internal/deck/fitness", headers=deck_auth()).json()["metrics"]
    assert fit["recovery"]["value"] == 64.0 and fit["recovery"]["base_n"] == 0 and fit["recovery"]["state"] == "building"
    assert fit["strain"]["value"] is None and fit["strain"]["state"] == "missing" and fit["strain"]["base_n"] == 0
    # fitness_age takes highest formula (3), estimated=0 only -> value=38.5, base_n=1 (only t-1, NOT the 20 estimated=1 or v2 rows)
    assert fit["fitness_age"]["value"] == 38.5 and fit["fitness_age"]["base_n"] == 1 and fit["fitness_age"]["state"] == "building"


def test_read_fitness_missing_when_highest_formula_has_only_estimated_rows_and_trend_shows_older(dc):
    t = today_of(dc)
    with db.tx(dc.svc.s.db_path) as c:
        _ins_ha(c, dc.uid, t, 2, 38.0, estimated=0)
        _ins_ha(c, dc.uid, t - timedelta(days=5), 3, 39.2, estimated=1)
        _ins_ha(c, dc.uid, t - timedelta(days=1), 3, 38.8, estimated=1)

    fit = dc.get("/internal/deck/fitness", headers=deck_auth()).json()["metrics"]["fitness_age"]
    assert fit["value"] is None and fit["state"] == "missing"

    tr = dc.get("/internal/deck/trend?metric=fitness_age", headers=deck_auth()).json()
    assert tr == {
        "v": 1, "day": t.isoformat(), "metric": "fitness_age",
        "points": [],
        "older": {
            "label": "estimated",
            "points": [
                [(t - timedelta(days=5)).isoformat(), 39.2],
                [(t - timedelta(days=1)).isoformat(), 38.8],
            ],
        },
    }


def test_trend_older_for_fitage_recovery_strain_and_never_other_metrics(dc):
    t = today_of(dc)
    with db.tx(dc.svc.s.db_path) as c:
        # fitness_age: v2 ignored; v3 has estimated=1 on t-184 (out of window!), t-183, t-10 and estimated=0 on t-2, t
        _ins_ha(c, dc.uid, t - timedelta(days=3), 2, 35.0, estimated=1)
        _ins_ha(c, dc.uid, t - timedelta(days=184), 3, 41.0, estimated=1)
        _ins_ha(c, dc.uid, t - timedelta(days=183), 3, 40.5, estimated=1)
        _ins_ha(c, dc.uid, t - timedelta(days=10), 3, 39.4, estimated=1)
        _ins_ha(c, dc.uid, t - timedelta(days=2), 3, 38.9, estimated=0)
        _ins_ha(c, dc.uid, t, 3, 38.6, estimated=0)

        # WHOOP recovery & strain on t-184 (outside window), t-20, t-10, t-5 (gap day after first own recovery!), t-2, t
        for d_ago, rec, st in ((184, 50.0, 8.0), (20, 61.234, 10.123), (10, 65.5, 11.4), (5, 70.0, 12.2), (2, 72.0, 13.0), (0, 75.0, 14.0)):
            c.execute(
                "INSERT INTO whoop_daily VALUES (?,?,?,?,55.0,60.0,420.0,180.0)",
                (dc.uid, (t - timedelta(days=d_ago)).isoformat(), rec, st),
            )

    # Own readings:
    # - recovery: tombstone at t-15 (must NOT count as first own reading!), real readings at t-8 and t
    #   -> WHOOP recovery must stop strictly BEFORE t-8 (so t-20 and t-10 included; t-5 gap day EXCLUDED!)
    # - strain: real reading only at t-3 -> WHOOP strain stops strictly BEFORE t-3 (t-20, t-10, t-5 included!)
    assert dc.post("/v1/overlay/vitals", json={"items": [
        vital_item(t - timedelta(days=15), "recovery", None),
        vital_item(t - timedelta(days=8), "recovery", 68.0),
        vital_item(t, "recovery", 71.0),
        vital_item(t - timedelta(days=3), "strain", 9.5),
    ]}, headers=auth(dc.hub)).status_code == 200

    fa = dc.get("/internal/deck/trend?metric=fitness_age", headers=deck_auth()).json()
    assert fa["points"] == [[(t - timedelta(days=2)).isoformat(), 38.9], [t.isoformat(), 38.6]]
    assert fa["older"] == {
        "label": "estimated",
        "points": [[(t - timedelta(days=183)).isoformat(), 40.5], [(t - timedelta(days=10)).isoformat(), 39.4]],
    }
    assert not ({d for d, _ in fa["points"]} & {d for d, _ in fa["older"]["points"]})

    rec = dc.get("/internal/deck/trend?metric=recovery", headers=deck_auth()).json()
    assert rec["points"] == [[(t - timedelta(days=8)).isoformat(), 68.0], [t.isoformat(), 71.0]]
    assert rec["older"] == {
        "label": "WHOOP",
        "points": [[(t - timedelta(days=20)).isoformat(), 61.23], [(t - timedelta(days=10)).isoformat(), 65.5]],
    }
    # t-5 is after first own recovery (t-8), so WHOOP must NOT fill that gap
    assert (t - timedelta(days=5)).isoformat() not in {d for d, _ in rec["older"]["points"]}

    st = dc.get("/internal/deck/trend?metric=strain", headers=deck_auth()).json()
    assert st["points"] == [[(t - timedelta(days=3)).isoformat(), 9.5]]
    assert st["older"] == {
        "label": "WHOOP",
        "points": [
            [(t - timedelta(days=20)).isoformat(), 10.12],
            [(t - timedelta(days=10)).isoformat(), 11.4],
            [(t - timedelta(days=5)).isoformat(), 12.2],
        ],
    }

    # Other 6 metrics NEVER carry "older"
    for m in ("weight_kg", "body_fat_pct", "bench_1rm_kg", "chin_ups", "vo2", "run_5k_s"):
        body = dc.get(f"/internal/deck/trend?metric={m}", headers=deck_auth()).json()
        assert "older" not in body, m


def test_trend_whoop_only_when_no_own_readings_and_suppressed_by_old_own_reading(dc):
    t = today_of(dc)
    with db.tx(dc.svc.s.db_path) as c:
        c.execute("INSERT INTO whoop_daily VALUES (?,?,66.0,11.5,55.0,60.0,420.0,180.0)",
                  (dc.uid, (t - timedelta(days=10)).isoformat()))
        c.execute("INSERT INTO whoop_daily VALUES (?,?,69.0,12.5,55.0,60.0,420.0,180.0)",
                  (dc.uid, (t - timedelta(days=5)).isoformat()))

    # No own readings at all -> WHOOP points shown in "older", points=[]
    rec = dc.get("/internal/deck/trend?metric=recovery", headers=deck_auth()).json()
    assert rec["points"] == [] and rec["older"] == {
        "label": "WHOOP",
        "points": [[(t - timedelta(days=10)).isoformat(), 66.0], [(t - timedelta(days=5)).isoformat(), 69.0]],
    }

    # Add an own recovery reading OLDER than the 183-day window (200 days ago) -> suppresses all WHOOP recovery points!
    with db.tx(dc.svc.s.db_path) as c:
        c.execute(
            "INSERT INTO overlay_vitals (user_id, day, metric, owner_app, value, low, high, computed_at) "
            "VALUES (?, ?, 'recovery', 'health', 60.0, NULL, NULL, '2026-05-01T09:00:00Z')",
            (dc.uid, (t - timedelta(days=200)).isoformat()),
        )
    rec2 = dc.get("/internal/deck/trend?metric=recovery", headers=deck_auth()).json()
    assert rec2["points"] == [] and "older" not in rec2


def test_trend_older_never_logs_values(dc, caplog):
    t = today_of(dc)
    with db.tx(dc.svc.s.db_path) as c:
        c.execute("INSERT INTO whoop_daily VALUES (?,?,73.81,14.27,52.0,64.0,415.0,185.0)",
                  (dc.uid, (t - timedelta(days=10)).isoformat()))
        _ins_ha(c, dc.uid, t - timedelta(days=10), 3, 37.64, estimated=1)

    caplog.clear()
    caplog.set_level(logging.DEBUG)
    for m in ("recovery", "strain", "fitness_age"):
        r = dc.get(f"/internal/deck/trend?metric={m}", headers=deck_auth())
        assert r.status_code == 200 and "older" in r.json()
    logs = " ".join(rec.getMessage() for rec in caplog.records)
    for secret in ("73.81", "14.27", "37.64", DECK_TOKEN):
        assert secret not in logs


def test_read_trend_uses_single_transaction_and_never_mixes_formula_versions(dc, monkeypatch):
    """A concurrent v3 write landing between reading points and reading older must never mix v2 points with v3 older."""
    t = today_of(dc)
    db_path = dc.svc.s.db_path
    with db.tx(db_path) as c:
        _ins_ha(c, dc.uid, t - timedelta(days=10), 2, 42.1, estimated=1)
        _ins_ha(c, dc.uid, t - timedelta(days=2), 2, 41.2, estimated=0)
        _ins_ha(c, dc.uid, t, 2, 41.0, estimated=0)
    # Skip one-time vo2 seeding so ro_opens counts only read_trend's own db.ro opens
    monkeypatch.setattr(df, "seed_vo2_once", lambda *a, **kw: 0)

    ro_opens = 0
    real_ro = db.ro

    def counting_ro(path):
        nonlocal ro_opens
        ro_opens += 1
        return real_ro(path)

    real_compute_trend = df.compute_trend
    injected = False

    def racing_compute_trend(metric, points, today):
        nonlocal injected
        if not injected:
            injected = True
            with db.tx(db_path) as c:
                _ins_ha(c, dc.uid, t - timedelta(days=5), 3, 37.5, estimated=1)
        return real_compute_trend(metric, points, today)

    monkeypatch.setattr(db, "ro", counting_ro)
    monkeypatch.setattr(df, "compute_trend", racing_compute_trend)

    res = df.read_trend(db_path, dc.uid, "fitness_age", now=now_utc(), enabled=True)
    assert ro_opens == 1
    assert res["points"] == [[(t - timedelta(days=2)).isoformat(), 41.2], [t.isoformat(), 41.0]]
    assert res["older"] == {"label": "estimated", "points": [[(t - timedelta(days=10)).isoformat(), 42.1]]}


def test_switched_off_the_deck_shows_nothing_kept_and_all_of_it_again_when_on(dc):
    """Switching off keeps the rows, so every deck reader has to hide them itself: health and gym figures, sleep, Health Age,
    the habit score and the imported WHOOP days. The runner's own runs are not part of the switch."""
    t = today_of(dc)
    with db.tx(dc.svc.s.db_path) as c:
        for k in range(1, 21):
            c.execute("INSERT INTO whoop_daily VALUES (?,?,72.0,13.5,54.0,65.0,420.0,180.0)", (dc.uid, (t - timedelta(days=k)).isoformat()))
            c.execute("INSERT INTO habit_score_daily (user_id, day, formula_v, score, band, status, base_score, alcohol_mult, "
                      "logged_n, total_n, parts_json, computed_at) VALUES (?,?,?,70,'amber','final',70,1.0,5,5,'{}','t')",
                      (dc.uid, (t - timedelta(days=k)).isoformat(), df.hs.FORMULA_V))
        _ins_ha(c, dc.uid, t - timedelta(days=3), 3, 39.2, estimated=1)
        _ins_ha(c, dc.uid, t, 3, 38.5)
        for k in range(6):
            c.execute("INSERT INTO overlay_measured (user_id, day, source, sleep_min, coverage_pct) VALUES (?,?,'strap',430,100)",
                      (dc.uid, (t - timedelta(days=k)).isoformat()))
        c.execute("INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, duration_s, distance_m, session_name, "
                  "reps_done, work_pace_s_per_km, received_at) SELECT ?, 'r4', ?, ?, 0, zone_id, 'interval', 2400, 6000, ?, ?, 250, 's' FROM users "
                  "WHERE id=?", (dc.uid, *[df.iso(now_utc() - timedelta(days=1))] * 2, df.X4_NAME, df.X4_REPS, dc.uid))
    assert dc.post("/v1/overlay/vitals", json={"items": [vital_item(t, "recovery", 64.0)]}, headers=auth(dc.hub)).status_code == 200

    def look():
        fit = dc.get("/internal/deck/fitness", headers=deck_auth()).json()["metrics"]
        trend = {m: dc.get(f"/internal/deck/trend?metric={m}", headers=deck_auth()).json() for m in df.METRICS}
        return {m for m, v in fit.items() if v["value"] is not None}, {m for m, v in trend.items() if v["points"] or v.get("older")}

    on_now = look()
    assert {"recovery", "fitness_age", "sleep_min", "x4_pace_s"} <= on_now[0]
    assert {"recovery", "strain", "fitness_age", "sleep_min", "habit_score", "x4_pace_s"} <= on_now[1]
    assert dc.delete("/v1/overlay", headers=auth(dc.token)).status_code == 200
    assert look() == ({"x4_pace_s"}, {"x4_pace_s"})
    assert dc.get("/internal/deck/habits", headers=deck_auth()).status_code == 404
    assert dc.put("/v1/overlay", headers=auth(dc.token)).status_code == 200
    assert look() == on_now
