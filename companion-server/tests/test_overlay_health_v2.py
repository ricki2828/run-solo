"""Health Age v2 (FORMULA_V 2): the measured factors, B1's `source`, B2's block table and snapshot wait. Synthetic values."""
import json
from datetime import date, timedelta

import pytest

from companion import db
from companion import health_age as ha
from conftest import auth
from test_overlay import edit, enrol_app, frozen_clock, now_utc, oc, on, q, today_of  # noqa: F401  (fixtures)
from test_overlay_measured import night, post

TODAY = date(2026, 11, 24)


def nights(ago, source="strap", coverage_pct=90, **values):
    """overlay_measured rows for the days `ago` days before TODAY."""
    empty = dict.fromkeys(("rhr", "hrv_ms", "sleep_min", "sleep_mid_min", "steps"))
    return [{**empty, **values, "day": (TODAY - timedelta(days=k)).isoformat(), "source": source,
             "coverage_pct": coverage_pct} for k in ago]


def by_key(factors):
    return {f["key"]: f for f in factors}


def test_factor_table_blocks_and_clamps():
    assert ha.FITNESS_KEYS == ("vo2", "z13", "z45", "rhr", "steps", "strength")
    assert ha.HABIT_KEYS == ("alcohol", "sleep", "food", "hrv", "sleep_dur", "sleep_reg")
    assert {k: ha.CLAMP[k] for k in ha.MEASURED_KEYS} == {
        "rhr": (-2, 2), "hrv": (-1, 1), "sleep_dur": (-1.5, 1.5), "sleep_reg": (-3, 3), "steps": (-1, 1),
        "strength": (-2.5, 2.5)}
    assert ha.FORMULA_V == 2


@pytest.mark.parametrize("key,x,years", [
    ("rhr", 60, 0.0), ("rhr", 70, 1.01), ("rhr", 50, -1.01), ("rhr", 120, 2.0), ("rhr", 30, -2.0),
    ("hrv", 1.0, 0.0), ("hrv", 0.5, 1.0), ("hrv", 2.0, -1.0),
    ("sleep_dur", 480, 0.0), ("sleep_dur", 360, 1.33), ("sleep_dur", 390, 0.67), ("sleep_dur", 0, 1.33),
    ("sleep_reg", 60, 0.0), ("sleep_reg", 0, -3.0), ("sleep_reg", 300, 3.0),
    ("steps", 8000, 0.0), ("steps", 0, 1.0), ("steps", 30000, -1.0),
    ("strength", 0, 1.7), ("strength", 2, 0.0), ("strength", 6, 0.0)])
def test_knots_and_clamps(key, x, years):
    assert ha._measured(key, x)["years"] == pytest.approx(years, abs=0.01)


def test_minimum_nights_and_coverage():
    f = by_key(ha.measured_factors(nights(range(0, 3), rhr=70, sleep_min=400, steps=5000), TODAY))
    assert all(f[k]["status"] == "missing" for k in ha.MEASURED_KEYS)
    f = by_key(ha.measured_factors(nights(range(0, 5), rhr=70, sleep_min=400, steps=5000), TODAY))
    assert f["rhr"]["status"] == f["sleep_dur"]["status"] == f["steps"]["status"] == "ok"
    f = by_key(ha.measured_factors(nights(range(0, 7), rhr=70, hrv_ms=40, coverage_pct=59), TODAY))
    assert f["rhr"]["status"] == f["hrv"]["status"] == "missing"
    f = by_key(ha.measured_factors(nights(range(0, 7), rhr=70, coverage_pct=None), TODAY))
    assert f["rhr"]["status"] == "missing"
    # steps are calendar days ending yesterday: today's partial count and day -8 do not qualify
    f = by_key(ha.measured_factors(nights((0, 1, 2, 3, 8), steps=5000), TODAY))
    assert f["steps"]["status"] == "missing"


def test_hrv_needs_its_own_baseline_and_regularity_14_nights():
    week = nights(range(0, 7), hrv_ms=40)
    assert by_key(ha.measured_factors(week, TODAY))["hrv"]["status"] == "missing"
    f = by_key(ha.measured_factors(week + nights(range(7, 21), hrv_ms=50), TODAY))
    assert f["hrv"]["years"] == pytest.approx(1.0)
    assert by_key(ha.measured_factors(nights(range(0, 13), sleep_mid_min=200), TODAY))["sleep_reg"]["status"] == "missing"
    # either side of midnight is close together, not a day apart
    rows = nights(range(0, 7), sleep_mid_min=1430) + nights(range(7, 14), sleep_mid_min=10)
    assert by_key(ha.measured_factors(rows, TODAY))["sleep_reg"]["years"] == pytest.approx(-2.5, abs=0.01)


def test_strength_is_missing_never_zero():
    f = by_key(ha.measured_factors(nights(range(0, 7), rhr=60), TODAY))
    assert f["strength"] == {"key": "strength", "years": None, "status": "missing"}


@pytest.mark.parametrize("coverage", [59, None])
def test_thin_sleep_nights_do_not_count(coverage):
    f = by_key(ha.measured_factors(nights(range(0, 14), sleep_min=400, sleep_mid_min=200, coverage_pct=coverage), TODAY))
    assert f["sleep_dur"]["status"] == f["sleep_reg"]["status"] == "missing"


def test_a_zero_minute_night_is_no_night():
    rows = nights(range(0, 14), sleep_min=0, sleep_mid_min=200)
    f = by_key(ha.measured_factors(rows, TODAY))
    assert f["sleep_dur"]["status"] == f["sleep_reg"]["status"] == "missing"
    merged = ha.merge_nights(rows + nights((0,), source="health_connect", sleep_min=420))
    assert merged[TODAY.isoformat()]["sleep_min"] == 420


def test_a_thin_strap_night_gives_way_to_health_connect_field_by_field():
    hc = nights((0,), source="health_connect", rhr=80, sleep_min=400, steps=1000)
    merged = ha.merge_nights(nights((0,), rhr=50, hrv_ms=40, steps=3000, coverage_pct=30) + hc)[TODAY.isoformat()]
    assert (merged["rhr"], merged["rhr_cov"], merged["sleep_min"]) == (80, 90, 400)
    assert merged["hrv_ms"] == 40 and merged["steps"] == 3000          # HC has no hrv; steps have no coverage


def test_strap_beats_health_connect_field_by_field():
    rows = nights(range(0, 4), source="health_connect", rhr=80, steps=1000) + nights(range(0, 4), rhr=50)
    merged = ha.merge_nights(rows)[TODAY.isoformat()]
    assert merged["rhr"] == 50 and merged["steps"] == 1000


def offset(measured):
    return ha.compute(None, [], [], TODAY, measured)["offset_y"]


@pytest.mark.parametrize("key,rows", [
    ("rhr", nights(range(0, 7), rhr=70)),
    ("hrv", nights(range(0, 7), hrv_ms=40) + nights(range(7, 21), hrv_ms=50)),
    ("sleep_dur", nights(range(0, 7), sleep_min=330)),
    ("sleep_reg", nights(range(0, 14), sleep_mid_min=200)),
    ("steps", nights(range(1, 8), steps=2000))])
def test_each_new_key_moves_the_offset(key, rows):
    assert by_key(ha.compute(None, [], [], TODAY, rows)["factors"])[key]["source"] == "measured"
    assert offset(rows) != 0 and offset([]) == 0


def test_strength_moves_the_offset_when_given():
    assert ha.combine([ha._measured("strength", 0)]) == pytest.approx(1.7 * ha.OVERLAP)


def test_fitness_cap_still_binds_with_the_new_factors():
    big = [{"key": k, "years": ha.CLAMP[k][1], "status": "ok"} for k in ha.FITNESS_KEYS]
    assert ha.combine(big) == pytest.approx(8.0 * 0.75)


def test_without_the_hub_the_factors_are_v1s_plus_source():
    habits = [{"day": "2026-11-23", "row": r, "value": v} for r, v in (("alcohol", "lot"), ("sleep", "no"), ("food", "yes"))]
    out = ha.compute(None, habits, [], TODAY)
    assert [f["key"] for f in out["factors"]] == ["vo2", "z13", "z45", "alcohol", "sleep", "food"]
    assert by_key(out["factors"])["sleep"]["source"] == "self" and "source" not in by_key(out["factors"])["vo2"]


def test_measured_sleep_replaces_the_self_report_only_when_it_counts():
    habits = [{"day": "2026-11-23", "row": "sleep", "value": "no"}]
    few = by_key(ha.compute(None, habits, [], TODAY, nights(range(0, 3), sleep_min=400))["factors"])
    assert "sleep" in few and few["sleep_dur"]["status"] == "missing"
    full = by_key(ha.compute(None, habits, [], TODAY, nights(range(0, 7), sleep_min=400))["factors"])
    assert "sleep" not in full and full["sleep_dur"]["status"] == "ok"
    assert {f["status"] for f in full.values()} <= {"ok", "estimated", "missing"}


# ------------------------------------------------------------------------------------------------- the stored snapshot
def ready_runner(c):
    """Profile, VO2, 4 answered days and a run: only the clock and the upload decide when today is stored."""
    on(c)
    today = today_of(c)
    with db.tx(c.svc.s.db_path) as con:
        con.execute("INSERT INTO overlay_profile (user_id, birth_year, sex, vo2, vo2_method, vo2_as_of, updated_at) "
                    "VALUES (?,1982,'m',45,'vdot',?,'t')", (c.uid, today.isoformat()))
        for k in range(1, 5):
            for row, v in (("food", "yes"), ("sleep", "yes"), ("alcohol", "none")):
                con.execute("INSERT INTO daily_habits (user_id, day, row, value, edited_at, source, seq) VALUES (?,?,?,?,'t','run',?)",
                            (c.uid, (today - timedelta(days=k)).isoformat(), row, v, k * 3 + len(row)))
        start = now_utc() - timedelta(days=2)
        con.execute("INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, "
                    "duration_s, distance_m, received_at) VALUES (?,'r1',?,?,0,'UTC','easy',1800,5000,'t')",
                    (c.uid, start.strftime("%Y-%m-%dT%H:%M:%SZ"), start.strftime("%Y-%m-%dT%H:%M:%SZ")))


def stored(c):
    return q(c, "SELECT formula_v, factors_json FROM health_age_daily ORDER BY formula_v")


def at_hour(c, hour):
    z = q(c, "SELECT zone_id FROM users WHERE id=?", c.uid)[0]["zone_id"]
    from zoneinfo import ZoneInfo
    return now_utc().astimezone(ZoneInfo(z)).replace(hour=hour, minute=0)


def test_hub_runner_waits_for_last_nights_upload_or_noon(oc):
    ready_runner(oc)
    hub = enrol_app(oc, "health")
    early = at_hour(oc, 8)
    ha.ensure_today(oc.svc.s.db_path, oc.uid, early)
    assert stored(oc) == []                                   # habits complete, but no night yet
    post(oc, night(today_of(oc) - timedelta(days=1)), hub)
    ha.ensure_today(oc.svc.s.db_path, oc.uid, early)
    assert stored(oc) == []                                   # a backfilled night is not today's
    for k in range(0, 4):
        post(oc, night(today_of(oc) - timedelta(days=k), rhr=70), hub)
    ha.ensure_today(oc.svc.s.db_path, oc.uid, early)
    rows = stored(oc)
    assert [r["formula_v"] for r in rows] == [2]
    assert by_key(json.loads(rows[0]["factors_json"]))["rhr"]["status"] == "ok"


def test_noon_fallback_and_a_later_upload_does_not_recompute(oc):
    ready_runner(oc)
    hub = enrol_app(oc, "health")
    ha.ensure_today(oc.svc.s.db_path, oc.uid, at_hour(oc, 13))
    before = stored(oc)
    assert len(before) == 1
    post(oc, night(today_of(oc), rhr=100), hub)
    ha.ensure_today(oc.svc.s.db_path, oc.uid, at_hour(oc, 14))
    assert stored(oc) == before


@pytest.mark.parametrize("age_days, status", [(70, "ok"), (100, "estimated")])
def test_an_old_vo2_still_gives_the_card_a_number(oc, age_days, status):
    ready_runner(oc)
    with db.tx(oc.svc.s.db_path) as con:
        con.execute("UPDATE overlay_profile SET vo2_as_of=? WHERE user_id=?",
                    ((today_of(oc) - timedelta(days=age_days)).isoformat(), oc.uid))
    res = ha.ensure_today(oc.svc.s.db_path, oc.uid, at_hour(oc, 8))
    assert res["why"] == []
    [row] = stored(oc)
    vo2 = by_key(json.loads(row["factors_json"]))["vo2"]
    assert vo2["status"] == status and vo2["vo2_as_of"] == (today_of(oc) - timedelta(days=age_days)).isoformat()
    served = by_key(oc.get("/v1/overlay", headers=auth(oc.token)).json()["health_age"]["factors"])["vo2"]
    assert served["vo2_as_of"] == vo2["vo2_as_of"]


@pytest.mark.parametrize("call", [("delete", "/v1/overlay/app"), ("post", "/v1/devices/self/revoke")])
def test_a_revoked_hub_no_longer_holds_the_day_for_its_upload(oc, call):
    ready_runner(oc)
    hub = enrol_app(oc, "health")
    ha.ensure_today(oc.svc.s.db_path, oc.uid, at_hour(oc, 8))
    assert stored(oc) == []                                   # a live hub token: waiting
    assert getattr(oc, call[0])(call[1], headers=auth(hub)).status_code == 200
    ha.ensure_today(oc.svc.s.db_path, oc.uid, at_hour(oc, 8))
    assert len(stored(oc)) == 1


def test_a_runner_without_the_hub_is_stored_as_soon_as_yesterday_is_complete(oc):
    ready_runner(oc)
    ha.ensure_today(oc.svc.s.db_path, oc.uid, at_hour(oc, 8))
    assert len(stored(oc)) == 1


def test_v1_rows_are_left_alone_and_not_shown(oc):
    on(oc)
    with db.tx(oc.svc.s.db_path) as con:
        con.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, offset_y, health_age, factors_json, computed_at) "
                    "VALUES (?,'2026-11-23',1,-1.0,43.0,'[]','t')", (oc.uid,))
    body = oc.get("/v1/overlay", headers=auth(oc.token)).json()
    assert body["health_age"] is None and body["formula_v"] == 2
    assert [r["formula_v"] for r in stored(oc)] == [1]


def test_the_noon_fallback_is_720_local_minutes(oc):
    assert ha.COMPUTE_AFTER_MIN == 12 * 60 == 720
    ready_runner(oc)
    enrol_app(oc, "health")
    ha.ensure_today(oc.svc.s.db_path, oc.uid, at_hour(oc, 11).replace(minute=59))
    assert stored(oc) == []
    ha.ensure_today(oc.svc.s.db_path, oc.uid, at_hour(oc, 12))
    assert len(stored(oc)) == 1
