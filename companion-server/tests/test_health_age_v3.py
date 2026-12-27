"""Health Age v3 (FORMULA_V=3): exercise volume (2x running min), strength from gym sessions, same-day correction on
newer measured data, DB migration, export and delete-my-data. All numbers are synthetic."""
from __future__ import annotations

import json
import sqlite3
from datetime import date, datetime, timedelta, timezone

import pytest

from companion import db
from companion import health_age as ha
from companion.timeutil import iso
from conftest import auth
from test_overlay import enrol_app, frozen_clock, now_utc, oc, on, q, today_of  # noqa: F401
from test_overlay_measured import night, post

TODAY = date(2026, 11, 24)
NOW = datetime(2026, 11, 24, 10, 0, tzinfo=timezone.utc)


def by_key(factors):
    return {f["key"]: f for f in factors}


def _prof(vo2=48.0, as_of="2026-11-20", by=1982, sex="m"):
    return {"birth_year": by, "sex": sex, "vo2": vo2, "vo2_method": "vdot", "vo2_as_of": as_of}


def _habits_week(today=TODAY):
    out = []
    for k in range(1, 8):
        d = (today - timedelta(days=k)).isoformat()
        for row, val in (("food", "yes"), ("sleep", "yes"), ("alcohol", "none")):
            out.append({"day": d, "row": row, "value": val})
    return out


# ================================================================= A.1: exercise volume (z13) and z45
def test_v3_volume_is_2x_all_running_minutes_and_z45_is_zones_only():
    assert ha.FORMULA_V == 3

    # 75 running min/wk (300 min over 28 d) -> 150 moderate-eq min/wk -> 0.0 y (Arem 2015 neutral)
    runs = [
        {"type": "easy", "app_type": None, "duration_s": 100 * 60, "zone_min": None},
        {"type": "tempo", "app_type": None, "duration_s": 100 * 60, "zone_min": None},
        {"type": "easy", "app_type": "treadmill", "duration_s": 100 * 60, "zone_min": None},
    ]
    z13, z45 = ha.zone_factors(runs)
    assert z13 == {"key": "z13", "years": pytest.approx(0.0), "status": "ok"}
    assert z45 == {"key": "z45", "years": None, "status": "missing"}

    # Adding a run with HR zones activates z45 from runs with zones only, while z13 sums ALL runs
    runs_mixed = [
        {"type": "interval", "duration_s": 60 * 60, "zone_min": None},
        {"type": "race", "duration_s": 90 * 60, "zone_min": json.dumps({"z2": 50, "z4": 30, "z5": 10})},
    ]
    # Total run min = 150 -> 37.5 min/wk -> 2x = 75 mod-eq min/wk -> +1.5 y; z45 = 40/4 = 10 min/wk -> 0.0 y
    z13, z45 = ha.zone_factors(runs_mixed)
    assert z13 == {"key": "z13", "years": pytest.approx(1.5), "status": "ok"}
    assert z45 == {"key": "z45", "years": pytest.approx(0.0), "status": "ok"}

    # No runs at all -> both missing
    assert ha.zone_factors([]) == (
        {"key": "z13", "years": None, "status": "missing"},
        {"key": "z45", "years": None, "status": "missing"},
    )


def test_v3_treadmill_and_non_easy_runs_without_zones_score_in_ensure_today(tmp_path):
    p = str(tmp_path / "v3.db")
    db.init(p)
    with db.tx(p) as c:
        c.execute("INSERT INTO users (id, channel, chat_ref, created_at, zone_id, overlay_optin) "
                  "VALUES ('u_tm','telegram','1',?,'UTC',1)", (iso(NOW - timedelta(days=40)),))
        c.execute("INSERT INTO overlay_profile (user_id, birth_year, sex, vo2, vo2_method, vo2_as_of, updated_at) "
                  "VALUES ('u_tm', 1982, 'm', 48.0, 'vdot', '2026-11-20', ?)", (iso(NOW),))
        for r in _habits_week():
            c.execute("INSERT INTO daily_habits VALUES ('u_tm',?,?,?,?, 'run', NULL, 1)",
                      (r["day"], r["row"], r["value"], iso(NOW)))
        # One treadmill run without zones + one replay run (real_upload=0, must be ignored)
        s1 = NOW - timedelta(days=2)
        c.execute("INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, app_type, "
                  "duration_s, distance_m, zone_min, received_at, real_upload) "
                  "VALUES ('u_tm','tm1',?,?,0,'UTC','easy','treadmill',?,10000,NULL,?,1)",
                  (iso(s1), iso(s1 + timedelta(minutes=150)), 150 * 60, iso(NOW)))
        s2 = NOW - timedelta(days=1)
        c.execute("INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, "
                  "duration_s, distance_m, zone_min, received_at, real_upload) "
                  "VALUES ('u_tm','rep1',?,?,0,'UTC','easy',?,10000,'{\"z4\":100}',?,0)",
                  (iso(s2), iso(s2 + timedelta(minutes=60)), 60 * 60, iso(NOW)))

    res = ha.ensure_today(p, "u_tm", NOW)
    fac = by_key(res["factors"])
    # 150 min / 4 wk * 2 = 75 mod-eq min/wk -> +1.5 y, status ok; replay run excluded so z45 is missing
    assert fac["z13"]["years"] == pytest.approx(1.5) and fac["z13"]["status"] == "ok"
    assert fac["z45"]["status"] == "missing"


# ================================================================= A.2: strength from overlay_activities
def test_v3_strength_rate_rules_and_boundaries():
    # No sessions ever -> missing
    assert ha.strength_rate([], NOW) is None

    # First session < 7 days back -> missing (6d 23h 59m back)
    just_under = NOW - timedelta(days=7) + timedelta(minutes=1)
    assert ha.strength_rate([just_under, NOW - timedelta(days=2)], NOW) is None

    # First session exactly 7 days back -> weeks = 1.0; 2 sessions -> 2.0/wk
    exact_7 = NOW - timedelta(days=7)
    assert ha.strength_rate([exact_7, NOW - timedelta(days=2)], NOW) == pytest.approx(2.0)

    # First session 14 days back -> weeks = 2.0; 3 sessions -> 1.5/wk
    assert ha.strength_rate([NOW - timedelta(days=14), NOW - timedelta(days=8), NOW - timedelta(days=2)], NOW) == pytest.approx(1.5)

    # First session 60 days back -> denominator capped at 4.0 weeks; 4 sessions in last 28d -> 1.0/wk
    starts = [NOW - timedelta(days=60), NOW - timedelta(days=20), NOW - timedelta(days=15),
              NOW - timedelta(days=10), NOW - timedelta(days=3)]
    assert ha.strength_rate(starts, NOW) == pytest.approx(1.0)

    # Sessions exist on record (>= 7d back) but NONE in the 28-day window -> 0.0/wk (NOT missing)
    assert ha.strength_rate([NOW - timedelta(days=40), NOW - timedelta(days=35)], NOW) == pytest.approx(0.0)

    # Future sessions (> now) are ignored
    assert ha.strength_rate([NOW + timedelta(days=1)], NOW) is None


def test_v3_strength_reads_overlay_activities_ignoring_deleted_and_non_gym(tmp_path):
    p = str(tmp_path / "str.db")
    db.init(p)
    with db.tx(p) as c:
        c.execute("INSERT INTO users (id, channel, chat_ref, created_at, zone_id, overlay_optin) "
                  "VALUES ('u_g','telegram','1',?,'UTC',1)", (iso(NOW - timedelta(days=90)),))
        c.execute("INSERT INTO overlay_profile (user_id, birth_year, sex, vo2, vo2_method, vo2_as_of, updated_at) "
                  "VALUES ('u_g', 1982, 'm', 48.0, 'vdot', '2026-11-20', ?)", (iso(NOW),))
        for r in _habits_week():
            c.execute("INSERT INTO daily_habits VALUES ('u_g',?,?,?,?, 'run', NULL, 1)",
                      (r["day"], r["row"], r["value"], iso(NOW)))
        c.execute("INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, "
                  "duration_s, distance_m, received_at) VALUES ('u_g','r1',?,?,0,'UTC','easy',1800,5000,?)",
                  (iso(NOW - timedelta(days=2)), iso(NOW - timedelta(days=2) + timedelta(minutes=30)), iso(NOW)))

        def add_act(op, days_ago, kind="gym", deleted=False, owner="gym"):
            st = NOW - timedelta(days=days_ago)
            en = st + timedelta(hours=1)
            if deleted:
                c.execute("INSERT INTO overlay_activities (user_id, op_id, deleted_at, created_at, owner_app) "
                          "VALUES ('u_g',?,?,?,?)", (op, iso(NOW), iso(st), owner))
            else:
                c.execute("INSERT INTO overlay_activities (user_id, op_id, start_utc, end_utc, kind, source, strain, "
                          "estimated, created_at, owner_app) VALUES ('u_g',?,?,?,?,?,8.0,1,?,?)",
                          (op, iso(st), iso(en), kind, "gym" if owner == "gym" else "manual", iso(st), owner))

        # Deleted gym row and non-gym activity must NOT count
        add_act("op-del-01", 40, kind="gym", deleted=True)
        add_act("op-hck-01", 30, kind="hockey", owner="health")
        # 1st live gym session 14d ago, 2nd 7d ago, 3rd 2d ago (mix of gym & health owners) -> 3 / 2 wk = 1.5/wk -> +0.425 y
        add_act("op-gym-01", 14, kind="gym", owner="gym")
        add_act("op-gym-02", 7, kind="gym", owner="health")
        add_act("op-gym-03", 2, kind="gym", owner="gym")

    res = ha.ensure_today(p, "u_g", NOW)
    fac = by_key(res["factors"])
    assert fac["strength"]["status"] == "ok" and fac["strength"]["years"] == pytest.approx(0.43, abs=0.005)


def test_v3_strength_zero_when_old_session_exists_but_none_in_window(tmp_path):
    p = str(tmp_path / "str0.db")
    db.init(p)
    with db.tx(p) as c:
        c.execute("INSERT INTO users (id, channel, chat_ref, created_at, zone_id, overlay_optin) "
                  "VALUES ('u_g0','telegram','1',?,'UTC',1)", (iso(NOW - timedelta(days=90)),))
        c.execute("INSERT INTO overlay_profile (user_id, birth_year, sex, vo2, vo2_method, vo2_as_of, updated_at) "
                  "VALUES ('u_g0', 1982, 'm', 48.0, 'vdot', '2026-11-20', ?)", (iso(NOW),))
        for r in _habits_week():
            c.execute("INSERT INTO daily_habits VALUES ('u_g0',?,?,?,?, 'run', NULL, 1)",
                      (r["day"], r["row"], r["value"], iso(NOW)))
        c.execute("INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, "
                  "duration_s, distance_m, received_at) VALUES ('u_g0','r1',?,?,0,'UTC','easy',1800,5000,?)",
                  (iso(NOW - timedelta(days=2)), iso(NOW - timedelta(days=2) + timedelta(minutes=30)), iso(NOW)))
        old_st = NOW - timedelta(days=45)
        c.execute("INSERT INTO overlay_activities (user_id, op_id, start_utc, end_utc, kind, source, strain, "
                  "estimated, created_at, owner_app) VALUES ('u_g0','op-old-1',?,?,'gym','gym',8.0,1,?,'gym')",
                  (iso(old_st), iso(old_st + timedelta(hours=1)), iso(old_st)))

    res = ha.ensure_today(p, "u_g0", NOW)
    fac = by_key(res["factors"])
    assert fac["strength"]["status"] == "ok" and fac["strength"]["years"] == pytest.approx(1.7)


# ================================================================= A.3: same-day correction on newer measured rows
def _setup_measured_runner(tmp_path):
    p = str(tmp_path / "corr.db")
    db.init(p)
    t_noon = datetime(2026, 11, 24, 13, 0, tzinfo=timezone.utc)
    with db.tx(p) as c:
        c.execute("INSERT INTO users (id, channel, chat_ref, created_at, zone_id, overlay_optin) "
                  "VALUES ('u_c','telegram','1',?,'UTC',1)", (iso(t_noon - timedelta(days=60)),))
        c.execute("INSERT INTO overlay_profile (user_id, birth_year, sex, vo2, vo2_method, vo2_as_of, updated_at) "
                  "VALUES ('u_c', 1982, 'm', 48.0, 'vdot', '2026-11-20', ?)", (iso(t_noon),))
        for r in _habits_week():
            c.execute("INSERT INTO daily_habits VALUES ('u_c',?,?,?,?, 'run', NULL, 1)",
                      (r["day"], r["row"], r["value"], iso(t_noon)))
        c.execute("INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, "
                  "duration_s, distance_m, received_at) VALUES ('u_c','r1',?,?,0,'UTC','easy',1800,5000,?)",
                  (iso(t_noon - timedelta(days=2)), iso(t_noon - timedelta(days=2) + timedelta(minutes=30)), iso(t_noon)))
        # Seed 3 prior nights (not yet enough for rhr's 4-night minimum) and 3 prior steps days
        for k in (1, 2, 3):
            d = (TODAY - timedelta(days=k)).isoformat()
            c.execute("INSERT INTO overlay_measured (user_id, day, source, rhr, steps, coverage_pct, night_at, steps_at) "
                      "VALUES ('u_c',?,'strap',60,8000,90,?,?)",
                      (d, iso(t_noon - timedelta(hours=4)), iso(t_noon - timedelta(hours=4))))
        # Older day (yesterday) v3 row AND today's v2 row: neither must ever be touched
        c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, "
                  "factors_json, computed_at, estimated) VALUES ('u_c','2026-11-23',3,44.0,-1.0,43.0,'[]',?,0)",
                  (iso(t_noon - timedelta(days=1)),))
        c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, "
                  "factors_json, computed_at, estimated) VALUES ('u_c','2026-11-24',2,44.0,-2.0,42.0,'[]',?,0)",
                  (iso(t_noon - timedelta(hours=1)),))
    return p, t_noon


def test_v3_recomputes_today_on_newer_night_at_and_steps_at_but_never_older_days_or_v2(tmp_path):
    p, t_noon = _setup_measured_runner(tmp_path)

    # First compute at 13:00: rhr and steps are missing (only 3 nights / 3 days)
    first = ha.ensure_today(p, "u_c", t_noon)
    assert first is not None and by_key(first["factors"])["rhr"]["status"] == "missing"
    assert by_key(first["factors"])["steps"]["status"] == "missing"

    # Re-calling with no newer measured row returns None
    assert ha.ensure_today(p, "u_c", t_noon + timedelta(minutes=10)) is None

    # Upload a measured row for today-35 (outside entering window) with newer night_at -> must NOT recompute
    with db.tx(p) as c:
        c.execute("INSERT INTO overlay_measured (user_id, day, source, rhr, coverage_pct, night_at) "
                  "VALUES ('u_c',?,'strap',75,90,?)",
                  ((TODAY - timedelta(days=35)).isoformat(), iso(t_noon + timedelta(minutes=15))))
    assert ha.ensure_today(p, "u_c", t_noon + timedelta(minutes=20)) is None

    # Upload steps for TODAY (day 0, outside [today-7, today-1] steps window) with newer steps_at -> must NOT recompute
    with db.tx(p) as c:
        c.execute("INSERT INTO overlay_measured (user_id, day, source, steps, steps_at) "
                  "VALUES ('u_c',?,'strap',12000,?)",
                  (TODAY.isoformat(), iso(t_noon + timedelta(minutes=25))))
    assert ha.ensure_today(p, "u_c", t_noon + timedelta(minutes=30)) is None

    # Upload today's night with night_at NEWER than computed_at -> MUST recompute today's v3 row (now 4 nights -> rhr ok)
    with db.tx(p) as c:
        c.execute("UPDATE overlay_measured SET rhr=80, coverage_pct=90, night_at=? WHERE user_id='u_c' AND day=?",
                  (iso(t_noon + timedelta(minutes=40)), TODAY.isoformat()))
    second = ha.ensure_today(p, "u_c", t_noon + timedelta(minutes=45))
    assert second is not None and by_key(second["factors"])["rhr"]["status"] == "ok"
    # Next call without newer upload returns None
    assert ha.ensure_today(p, "u_c", t_noon + timedelta(minutes=50)) is None

    # Upload yesterday-3 (today-4) steps with steps_at NEWER than updated computed_at -> MUST recompute (now 4 days -> steps ok)
    with db.tx(p) as c:
        c.execute("INSERT INTO overlay_measured (user_id, day, source, steps, steps_at) "
                  "VALUES ('u_c',?,'strap',12000,?)",
                  ((TODAY - timedelta(days=4)).isoformat(), iso(t_noon + timedelta(minutes=55))))
    third = ha.ensure_today(p, "u_c", t_noon + timedelta(hours=1))
    assert third is not None and by_key(third["factors"])["steps"]["status"] == "ok"

    # Older day's v3 row and today's v2 row MUST remain completely untouched
    with db.ro(p) as c:
        yday = c.execute("SELECT offset_y, health_age, computed_at FROM health_age_daily "
                         "WHERE user_id='u_c' AND local_date='2026-11-23' AND formula_v=3").fetchone()
        v2 = c.execute("SELECT offset_y, health_age, computed_at FROM health_age_daily "
                       "WHERE user_id='u_c' AND local_date='2026-11-24' AND formula_v=2").fetchone()
    assert (yday["offset_y"], yday["health_age"], yday["computed_at"]) == (-1.0, 43.0, iso(t_noon - timedelta(days=1)))
    assert (v2["offset_y"], v2["health_age"], v2["computed_at"]) == (-2.0, 42.0, iso(t_noon - timedelta(hours=1)))


# ================================================================= Migration, tile, export, delete-my-data
def test_migration_adds_estimated_column_and_whoop_tables(tmp_path):
    p = str(tmp_path / "old.db")
    # Build a legacy database missing health_age_daily.estimated and whoop_* tables
    db.init(p)
    con = sqlite3.connect(p)
    con.executescript("""
        DROP TABLE whoop_daily;
        DROP TABLE whoop_runs;
        CREATE TABLE health_age_daily_old (
          user_id TEXT NOT NULL,
          local_date TEXT NOT NULL,
          formula_v INTEGER NOT NULL,
          chrono_age REAL,
          offset_y REAL NOT NULL,
          health_age REAL,
          factors_json TEXT NOT NULL,
          computed_at TEXT NOT NULL,
          PRIMARY KEY (user_id, local_date, formula_v)
        );
        INSERT INTO users (id, channel, chat_ref, created_at) VALUES ('u_m','telegram','1','2026-01-01T00:00:00Z');
        INSERT INTO health_age_daily_old VALUES ('u_m','2026-11-20',2,44.0,-1.0,43.0,'[]','2026-11-20T10:00:00Z');
        DROP TABLE health_age_daily;
        ALTER TABLE health_age_daily_old RENAME TO health_age_daily;
    """)
    con.commit()
    con.close()

    # Running db.init migrates cleanly and is idempotent
    db.init(p)
    db.init(p)
    with db.ro(p) as c:
        cols = {r["name"] for r in c.execute("PRAGMA table_info(health_age_daily)")}
        assert "estimated" in cols
        row = c.execute("SELECT estimated FROM health_age_daily WHERE user_id='u_m'").fetchone()
        assert row["estimated"] == 0
        tables = {r[0] for r in c.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        assert {"whoop_daily", "whoop_runs"} <= tables


def test_tile_ignores_estimated_rows_and_stays_inside_formula_v3(tmp_path):
    p = str(tmp_path / "tile.db")
    db.init(p)
    with db.tx(p) as c:
        c.execute("INSERT INTO users (id, channel, chat_ref, created_at, zone_id, overlay_optin) "
                  "VALUES ('u_t','telegram','1',?,'UTC',1)", (iso(NOW - timedelta(days=60)),))
        # 20 estimated v3 rows + 20 non-estimated v2 rows -> tile must still see NO v3 snapshot
        for i in range(1, 21):
            d = (TODAY - timedelta(days=i)).isoformat()
            c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, "
                      "factors_json, computed_at, estimated) VALUES ('u_t',?,3,44.0,-3.0,41.0,'[]',?,1)", (d, iso(NOW)))
            c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, "
                      "factors_json, computed_at, estimated) VALUES ('u_t',?,2,44.0,-2.0,42.0,'[]',?,0)", (d, iso(NOW)))
    with db.ro(p) as c:
        snap, why = ha.tile(c, "u_t", TODAY)
        assert snap is None and "need_profile" in why

    # Add 1 non-estimated v3 row today -> trend MUST still be False (only 1 non-estimated row, not 21)
    with db.tx(p) as c:
        c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, "
                  "factors_json, computed_at, estimated) VALUES ('u_t',?,3,44.0,-1.5,42.5,'[]',?,0)",
                  (TODAY.isoformat(), iso(NOW)))
    with db.ro(p) as c:
        snap, why = ha.tile(c, "u_t", TODAY)
        assert why == [] and snap["value"] == 42.5 and snap["trend"] is False and snap["change_28d"] is None


def test_whoop_tables_in_export_and_delete_my_data(oc):
    on(oc)
    h = auth(oc.token)
    with db.tx(oc.svc.s.db_path) as c:
        c.execute("INSERT INTO whoop_daily VALUES (?,'2026-09-01',62.0,11.4,54.0,68.5,430.0,190.0)", (oc.uid,))
        c.execute("INSERT INTO whoop_runs VALUES (?,'2026-09-01T06:30:00Z',2700.0,8.5)", (oc.uid,))
        c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, "
                  "factors_json, computed_at, estimated) VALUES (?,'2026-09-01',3,44.0,-1.2,42.8,'[]','2026-09-01T10:00:00Z',1)",
                  (oc.uid,))

    me = oc.get("/v1/me", headers=h).json()
    assert me["whoop_daily"] == [{
        "day": "2026-09-01", "recovery": 62.0, "strain": 11.4, "rhr": 54.0,
        "hrv_ms": 68.5, "sleep_min": 430.0, "sleep_mid_min": 190.0,
    }]
    assert me["whoop_runs"] == [{"start_utc": "2026-09-01T06:30:00Z", "duration_s": 2700.0, "z45_min": 8.5}]
    assert me["health_age"][0]["estimated"] == 1

    # DELETE /v1/me removes whoop_daily, whoop_runs, health_age_daily
    assert oc.delete("/v1/me", headers=h).status_code == 200
    for tbl in ("whoop_daily", "whoop_runs", "health_age_daily"):
        assert q(oc, f"SELECT COUNT(*) n FROM {tbl}")[0]["n"] == 0, tbl
