"""Fitness overlay: Health Age v1 (pure factors, the B2 seam, storage) and the FRIEND port's shared fixture."""
import json
import os
from datetime import date, datetime, timedelta, timezone

import pytest

from companion import db, friend_norms
from companion import health_age as ha
from companion.timeutil import iso

FIX = os.path.join(os.path.dirname(__file__), "fixtures", "friend_norms_cases.json")
TODAY = date(2026, 11, 24)
NOW = datetime(2026, 11, 24, 10, 0, tzinfo=timezone.utc)


# ================================================================= FRIEND port
def test_friend_port_matches_the_shared_fixture():
    doc = json.load(open(FIX))
    assert len(doc["cases"]) == 20
    for k in doc["cases"]:
        got = friend_norms.estimate(k["vdot"], k["age"], female=k["sex"] == "f")
        want = None if k["percentile"] is None else (k["percentile"], k["extrapolated"])
        assert got == want, k
    for k in doc["p50"]:
        assert friend_norms.p50(k["age"], female=k["sex"] == "f") == pytest.approx(k["vo2"], abs=1e-4), k


def test_friend_port_agrees_with_the_dart_tests_expectations():
    """The values run_engine's own friend_fitness_norms_test.dart and percentile_curve_test.dart assert."""
    assert friend_norms.estimate(46.5, 25, female=False) == (50, False)
    assert friend_norms.estimate(36.6, 29, female=True) == (50, False)
    assert friend_norms.estimate(38.35, 35, female=False) == (45, False)
    assert friend_norms.estimate(12, 85, female=False)[1] is True
    assert friend_norms.estimate(80, 85, female=True) == (99, True)
    assert friend_norms.estimate(45, 19, female=True) is None and friend_norms.estimate(45, 90, female=True) is None
    hi = friend_norms.estimate(62, 25, female=False)
    assert hi[1] and 91 <= hi[0] <= 99
    lo = friend_norms.estimate(20, 25, female=False)
    assert lo[1] and lo[0] < 10


def test_p50_interpolates_between_decade_midpoints_and_holds_flat_outside():
    assert friend_norms.p50(25, female=False) == 46.5
    assert friend_norms.p50(30, female=False) == pytest.approx((46.5 + 39.7) / 2)
    assert friend_norms.p50(20, female=False) == 46.5 and friend_norms.p50(95, female=True) == 15.4


# ================================================================= factors
def prof(vo2=None, as_of="2026-11-20", by=1982, sex="m"):
    return {"birth_year": by, "sex": sex, "vo2": vo2, "vo2_method": "vdot" if vo2 else None, "vo2_as_of": as_of if vo2 else None}


def test_b2_seam_none_without_age_or_sex():
    assert ha.chrono_age_and_referent(None, TODAY) is None
    assert ha.chrono_age_and_referent(prof(by=None), TODAY) is None
    assert ha.chrono_age_and_referent(prof(sex=None), TODAY) is None
    age, ref = ha.chrono_age_and_referent(prof(), TODAY)
    assert age == 44 and ref == pytest.approx(friend_norms.p50(44, female=False))


def test_vo2_factor_per_met_clamped_and_an_old_one_still_counts():
    ref = 40.0
    assert ha.vo2_factor(prof(40.0), ref, TODAY)["years"] == 0
    assert ha.vo2_factor(prof(43.5), ref, TODAY)["years"] == pytest.approx(-1.39)
    assert ha.vo2_factor(prof(90.0), ref, TODAY)["years"] == -6.0
    assert ha.vo2_factor(prof(15.0), ref, TODAY)["years"] == 6.0
    fresh = ha.vo2_factor(prof(50.0), ref, TODAY)
    for days, status in ((90, "ok"), (91, "estimated"), (200, "estimated")):
        old = prof(50.0, as_of=(TODAY - timedelta(days=days)).isoformat())
        assert ha.vo2_factor(old, ref, TODAY) == {**fresh, "status": status, "vo2_as_of": old["vo2_as_of"]}
        assert "need_vo2" not in ha.gates(old, [], [], TODAY)
    assert ha.vo2_factor(prof(50.0), None, TODAY)["status"] == "missing"


def run(z=None, typ="easy", dur=1800):
    return {"type": typ, "duration_s": dur, "zone_min": json.dumps(z) if z is not None else None}


def test_zone_factors_follow_the_knots_and_count_all_runs_for_volume():
    # Changed for v3 (FORMULA_V=3): Z13_KNOTS come from Arem 2015 (150 moderate = 75 vigorous min/wk).
    # Running is vigorous (>6 MET), so z13 takes 2 x all running minutes a week across every real run
    # (any type, with or without zones, status "ok"), while z45 stays from runs with zones only.
    z13, z45 = ha.zone_factors([run({"z2": 75 * 4}, dur=75 * 4 * 60)])       # 75 run min/wk -> 150 mod-eq min/wk, 0 Z4-5
    assert z13["years"] == pytest.approx(0.0) and z13["status"] == "ok" and z45["years"] == 1.0 and z45["status"] == "ok"
    z13, _ = ha.zone_factors([run({"z2": 37.5 * 4}, dur=int(37.5 * 4 * 60))])  # 37.5 run min/wk -> 75 mod-eq min/wk
    assert z13["years"] == pytest.approx(1.5)
    z13, z45 = ha.zone_factors([run({"z2": 300 * 4, "z5": 75 * 4}, dur=375 * 4 * 60)])
    assert z13["years"] == -1.2 and z45["years"] == -1.0
    z13, z45 = ha.zone_factors([run(None, "easy", dur=75 * 4 * 60)])        # no zones: z13 ok, z45 missing
    assert z13["years"] == pytest.approx(0.0) and z13["status"] == "ok" and z45 == {"key": "z45", "years": None, "status": "missing"}
    z13, z45 = ha.zone_factors([run(None, "tempo", dur=3600)])              # tempo without zones still counts for z13 (2x60/4=30)
    assert z13["status"] == "ok" and z13["years"] == pytest.approx(ha._interp(ha.Z13_KNOTS, 30.0))
    assert z45 == {"key": "z45", "years": None, "status": "missing"}
    z13, z45 = ha.zone_factors([run(None, "tempo", dur=3600), run({"z2": 0.0}, dur=0)])  # zone-bearing run (even 0) activates z45
    assert z13["status"] == "ok" and z45["status"] == "ok" and z45["years"] == 1.0
    assert ha.zone_factors([]) == ({"key": "z13", "years": None, "status": "missing"},
                                   {"key": "z45", "years": None, "status": "missing"})


def rows(row, *values):
    return [{"day": (TODAY - timedelta(days=i + 1)).isoformat(), "row": row, "value": v} for i, v in enumerate(values)]


def test_habit_factors():
    a, s, f = ha.habit_factors(rows("alcohol", *["few"] * 7))         # 140 g/wk
    assert a["years"] == pytest.approx(0.3)
    a, _, _ = ha.habit_factors(rows("alcohol", *["lot"] * 7))         # 420 g/wk
    assert a["years"] == pytest.approx(2.7)
    a, _, _ = ha.habit_factors(rows("alcohol", "none", "few"))        # 10 g/day = 70 g/wk: below 100
    assert a["years"] == 0
    _, s, _ = ha.habit_factors(rows("sleep", "no", "yes"))
    assert s["years"] == pytest.approx(0.3)
    _, _, f = ha.habit_factors(rows("food", "no", "no"))
    assert f["years"] == 0.5
    _, _, f = ha.habit_factors(rows("food", "yes"))
    assert f["years"] == -0.5
    a, s, f = ha.habit_factors([])
    assert a["years"] is s["years"] is f["years"] is None   # missing, never zero


def test_combine_caps_fitness_at_8_then_overlap_and_total_at_10():
    fac = [{"key": "vo2", "years": -6}, {"key": "z13", "years": -4}, {"key": "z45", "years": -2},
           {"key": "alcohol", "years": 3}, {"key": "sleep", "years": 0.6}, {"key": "food", "years": 0.5}]
    assert ha.combine(fac) == pytest.approx(-8 * 0.75 + 4.1)
    big = [{"key": "vo2", "years": 6}, {"key": "z13", "years": 4}, {"key": "alcohol", "years": 3}, {"key": "sleep", "years": 0.6},
           {"key": "food", "years": 0.5}, {"key": "z45", "years": 2}]
    assert ha.combine(big) == pytest.approx(min(8 * 0.75 + 4.1, 10))
    assert ha.combine([{"key": "vo2", "years": None}]) == 0


def full_week():
    out = []
    for i in range(1, 8):
        d = (TODAY - timedelta(days=i)).isoformat()
        out += [{"day": d, "row": "food", "value": "yes"}, {"day": d, "row": "sleep", "value": "yes"},
                {"day": d, "row": "alcohol", "value": "none"}]
    return out


def test_gates_and_compute_without_age_gives_offset_only():
    r = ha.compute(prof(48.0, by=None), full_week(), [run({"z2": 600})], TODAY)
    assert r["health_age"] is None and r["chrono_age"] is None and isinstance(r["offset_y"], float)
    assert next(f for f in r["factors"] if f["key"] == "vo2")["status"] == "missing"   # VO2 needs the age/sex referent
    assert r["why"] == ["need_profile"]   # review P2-1: no number (and no snapshot) without the referent
    assert ha.compute(prof(48.0, sex=None), full_week(), [run({"z2": 600})], TODAY)["why"] == ["need_profile"]
    r = ha.compute(prof(48.0), full_week(), [run({"z2": 600})], TODAY)
    assert r["health_age"] == pytest.approx(44 + r["offset_y"], abs=0.06) and r["why"] == []
    assert ha.compute(prof(None), full_week()[:9], [], TODAY)["why"] == ["need_vo2", "need_answers", "need_run"]
    assert ha.compute(prof(48.0), full_week()[:12], [run()], TODAY)["why"] == []   # 4 full days of the last 7 are enough
    assert ha.compute(prof(48.0), full_week()[:11], [run()], TODAY)["why"] == ["need_answers"]


def test_years_from_hr():
    assert ha.years_from_hr(1.0) == 0
    assert ha.years_from_hr(2.0) == pytest.approx(6.93, abs=0.01)


# ================================================================= storage: once a day, never backwards
@pytest.fixture
def store(tmp_path):
    p = str(tmp_path / "h.db")
    db.init(p)
    with db.tx(p) as c:
        c.execute("INSERT INTO users (id, channel, chat_ref, created_at, zone_id, overlay_optin) VALUES ('u_x','telegram','1',?, 'UTC', 1)",
                  (iso(NOW - timedelta(days=60)),))
        c.execute("INSERT INTO overlay_profile (user_id, birth_year, sex, vo2, vo2_method, vo2_as_of, updated_at) "
                  "VALUES ('u_x', 1982, 'm', 48.0, 'vdot', '2026-11-20', ?)", (iso(NOW),))
        for r in full_week():
            c.execute("INSERT INTO daily_habits VALUES ('u_x',?,?,?,?, 'run', NULL, 1)", (r["day"], r["row"], r["value"], iso(NOW)))
        c.execute("INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, duration_s, distance_m, "
                  "zone_min, received_at) VALUES ('u_x','r1',?,?,0,'UTC','easy',1800,5000,'{\"z2\":30}',?)",
                  (iso(NOW - timedelta(days=2)), iso(NOW - timedelta(days=2) + timedelta(minutes=30)), iso(NOW)))
    return p


def test_ensure_today_stores_once_and_the_tile_reads_it(store):
    assert ha.ensure_today(store, "u_x", NOW)["why"] == []
    assert ha.ensure_today(store, "u_x", NOW + timedelta(hours=1)) is None        # already stored today
    with db.ro(store) as c:
        rows = c.execute("SELECT * FROM health_age_daily").fetchall()
        assert len(rows) == 1 and rows[0]["formula_v"] == 3 and rows[0]["local_date"] == "2026-11-24" and rows[0]["estimated"] == 0
        tile, why = ha.tile(c, "u_x", TODAY)
    assert why == [] and tile["band_y"] == 3 and tile["change_28d"] is None and tile["trend"] is False
    assert tile["label"] == ha.LABEL and tile["value"] == pytest.approx(44 + tile["offset_y"], abs=0.06)


def test_change_28d_and_trend_after_14_snapshots(store):
    with db.tx(store) as c:
        for i in range(1, 30):
            d = (TODAY - timedelta(days=i)).isoformat()
            c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, factors_json, computed_at) "
                      "VALUES ('u_x',?,3,44,?,?, '[]', ?)", (d, -1.0, 43.0, iso(NOW)))
    ha.ensure_today(store, "u_x", NOW)
    with db.ro(store) as c:
        tile, _ = ha.tile(c, "u_x", TODAY)
        old = c.execute("SELECT offset_y FROM health_age_daily WHERE local_date='2026-11-01'").fetchone()[0]
    assert tile["trend"] is True and tile["change_28d"] == pytest.approx(tile["offset_y"] - (-1.0), abs=0.01)
    assert old == -1.0   # earlier snapshots are never recomputed


def test_no_snapshot_while_a_gate_is_missing_and_why_says_which(store):
    with db.tx(store) as c:
        c.execute("UPDATE overlay_profile SET vo2=NULL, vo2_as_of=NULL")
    assert ha.ensure_today(store, "u_x", NOW)["why"] == ["need_vo2"]
    with db.ro(store) as c:
        assert c.execute("SELECT COUNT(*) FROM health_age_daily").fetchone()[0] == 0
        assert ha.tile(c, "u_x", TODAY) == (None, ["need_vo2"])


def test_overlay_off_computes_nothing(store):
    with db.tx(store) as c:
        c.execute("UPDATE users SET overlay_optin=0")
    assert ha.ensure_today(store, "u_x", NOW) is None


def test_a_late_upload_counts_and_a_replay_run_does_not(store):
    with db.tx(store) as c:
        c.execute("DELETE FROM runs")
        c.execute("INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, duration_s, distance_m, "
                  "zone_min, received_at, stale, real_upload) VALUES ('u_x','late',?,?,0,'UTC','easy',1800,5000,'{\"z2\":30}',?,1,1)",
                  (iso(NOW - timedelta(days=3)), iso(NOW - timedelta(days=3) + timedelta(minutes=30)), iso(NOW)))
        c.execute("INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, duration_s, distance_m, "
                  "zone_min, received_at, stale, real_upload) VALUES ('u_x','replay',?,?,0,'UTC','easy',1800,5000,'{\"z2\":600}',?,0,0)",
                  (iso(NOW - timedelta(days=2)), iso(NOW - timedelta(days=2) + timedelta(minutes=30)), iso(NOW)))
    with db.ro(store) as c:
        _p, _r, runs = ha._inputs(c, "u_x", TODAY, "UTC", NOW)
    assert [r["start_utc"] for r in runs] == [iso(NOW - timedelta(days=3))]


def test_the_snapshot_waits_for_yesterday_or_noon(store):
    with db.tx(store) as c:
        c.execute("DELETE FROM daily_habits WHERE day=? AND row='alcohol'", ((TODAY - timedelta(days=1)).isoformat(),))
    early = datetime(2026, 11, 24, 0, 5, tzinfo=timezone.utc)
    assert ha.ensure_today(store, "u_x", early) is None                                 # yesterday incomplete, before noon
    with db.ro(store) as c:
        assert c.execute("SELECT COUNT(*) FROM health_age_daily").fetchone()[0] == 0
    assert ha.ensure_today(store, "u_x", datetime(2026, 11, 24, 12, 0, tzinfo=timezone.utc))["why"] == []
    with db.ro(store) as c:
        assert c.execute("SELECT COUNT(*) FROM health_age_daily").fetchone()[0] == 1


def test_tick_skips_a_runner_held_by_a_replay(store):
    assert ha.tick(store, NOW, lambda c, u: None, "('u_x')") == 0
    assert ha.tick(store, NOW, lambda c, u: None) == 1


def test_no_snapshot_without_birth_year_or_sex(store):
    with db.tx(store) as c:
        c.execute("UPDATE overlay_profile SET sex=NULL")
    assert ha.ensure_today(store, "u_x", NOW)["why"] == ["need_profile"]
    with db.ro(store) as c:
        assert c.execute("SELECT COUNT(*) FROM health_age_daily").fetchone()[0] == 0
        assert ha.tile(c, "u_x", TODAY) == (None, ["need_profile"])


def test_z45_is_missing_when_no_run_has_zones_while_z13_counts_all_runs():
    """Changed for v3 (FORMULA_V=3): runs without zones still enter z13 as 2 x running minutes (status ok),
    while z45 stays missing when no run carries zone data."""
    z13, z45 = ha.zone_factors([run(None, "tempo", dur=1800), run(None, "interval", dur=1800)])
    assert z13["status"] == "ok" and z13["years"] == pytest.approx(ha._interp(ha.Z13_KNOTS, 30.0))
    assert z45 == {"key": "z45", "years": None, "status": "missing"}
    z13, z45 = ha.zone_factors([run(None, "tempo", dur=1800), run({"z2": 0.0}, dur=0)])  # one run with zone data (even 0) activates z45
    assert z13["status"] == "ok" and z45["status"] == "ok" and z45["years"] == 1.0
