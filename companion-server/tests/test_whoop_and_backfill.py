"""WHOOP importer (scripts/import_whoop.py) and Health Age v3 backfill (scripts/backfill_health_age.py).
All values are synthetic."""
from __future__ import annotations

import json
import os
import sqlite3
import stat
import sys
from datetime import date, datetime, timedelta, timezone

import pytest

SCRIPTS_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "scripts")
if SCRIPTS_DIR not in sys.path:
    sys.path.insert(0, SCRIPTS_DIR)

import backfill_health_age as bf  # noqa: E402
import import_whoop as iw  # noqa: E402
from companion import db  # noqa: E402
from companion import health_age as ha  # noqa: E402
from companion.timeutil import iso  # noqa: E402

UID = "u_whoop_test1"


def _make_companion_db(tmp_path, zone_id="UTC", name="comp.db"):
    p = str(tmp_path / name)
    db.init(p)
    with db.tx(p) as c:
        c.execute(
            "INSERT INTO users (id, channel, chat_ref, created_at, zone_id, overlay_optin) "
            "VALUES (?,'telegram','999',?,?,1)",
            (UID, "2026-01-01T00:00:00Z", zone_id),
        )
    return p


def _make_whoop_db(path: str) -> sqlite3.Connection:
    con = sqlite3.connect(path)
    con.executescript("""
        CREATE TABLE cycles (
            id TEXT,
            cycle_start TEXT,
            cycle_end TEXT,
            timezone TEXT,
            recovery_score REAL,
            day_strain REAL,
            resting_heart_rate REAL,
            hrv_rmssd REAL,
            sleep_onset TEXT,
            wake_onset TEXT,
            asleep_duration_min REAL
        );
        CREATE TABLE sleeps (
            id TEXT,
            cycle_id TEXT,
            sleep_start TEXT,
            sleep_end TEXT,
            timezone TEXT,
            is_nap INTEGER,
            asleep_duration_min REAL
        );
        CREATE TABLE workouts (
            id TEXT,
            workout_start TEXT,
            workout_end TEXT,
            timezone TEXT,
            sport_name TEXT,
            hr_zone_4_pct REAL,
            hr_zone_5_pct REAL,
            zone_four_milli REAL,
            zone_five_milli REAL
        );
    """)
    return con


# ================================================================= Part B: import_whoop.py
def test_parse_tz_handles_api_double_sign_and_iana():
    assert iw.parse_tz("UTC++08:00") == timezone(timedelta(hours=8))
    assert iw.parse_tz("UTC+08:00") == timezone(timedelta(hours=8))
    assert iw.parse_tz("UTC+-05:00") == timezone(timedelta(hours=-5))
    assert iw.parse_tz("UTC-04:00") == timezone(timedelta(hours=-4))
    assert iw.parse_tz("+13:00") == timezone(timedelta(hours=13))
    assert iw.parse_tz("UTC") == timezone.utc


def test_import_whoop_two_eras_naps_dedup_cycle_day_readonly_and_output(tmp_path, capsys):
    whoop_dir = tmp_path / "whoop_ro"
    whoop_dir.mkdir()
    whoop_path = str(whoop_dir / "whoop.db")
    con = _make_whoop_db(whoop_path)
    with con:
        # 1. Old era (naive local time + '+08:00', embedded sleep): sleep-first cycle
        #    bedtime 2026-08-10 23:00 -> wake 2026-08-11 07:00 -> next bedtime 2026-08-11 22:30
        #    wake day = 2026-08-11, strain day = 2026-08-11, sleep_mid_min = 03:00 = 180.0
        con.execute(
            "INSERT INTO cycles VALUES ('old1','2026-08-10 23:00:00','2026-08-11 22:30:00','+08:00',"
            "71.5, 12.3, 53.0, 66.2, '2026-08-10 23:00:00', '2026-08-11 07:00:00', 445.0)"
        )
        # 2. Overlap day (2026-08-12) in BOTH old era AND API era ('UTC++08:00')
        #    Old era has recovery=60, strain=9.0; API has recovery=64, strain=10.5 (no embedded sleep -> uses main sleep!)
        con.execute(
            "INSERT INTO cycles VALUES ('old2','2026-08-11 23:30:00','2026-08-12 22:30:00','+08:00',"
            "60.0, 9.0, 56.0, 61.0, '2026-08-11 23:30:00', '2026-08-12 06:30:00', 390.0)"
        )
        # API cycle for 2026-08-12 (23:30+08 on Aug 11 = 15:30Z on Aug 11; wake 06:30+08 on Aug 12 = 22:30Z on Aug 11)
        con.execute(
            "INSERT INTO cycles VALUES ('api2','2026-08-11T15:30:00.000Z','2026-08-12T14:30:00.000Z','UTC++08:00',"
            "64.0, 10.5, 55.0, 63.4, NULL, NULL, NULL)"
        )
        # Main sleep (is_nap=0) for api2: midpoint 03:00+08 = 180.0
        con.execute(
            "INSERT INTO sleeps VALUES ('s_main','api2','2026-08-11T15:30:00.000Z','2026-08-11T22:30:00.000Z','UTC++08:00',0,402.0)"
        )
        # Nap (is_nap=1) on same cycle MUST be ignored
        con.execute(
            "INSERT INTO sleeps VALUES ('s_nap','api2','2026-08-12T06:00:00.000Z','2026-08-12T07:00:00.000Z','UTC+08:00',1,55.0)"
        )
        # 3. Wake-first cycle (starts by waking at 07:00 on Aug 14, sleep 23:00 Aug 14 -> 07:00 Aug 15):
        #    strain belongs to Aug 14 (cycle_start local day), while recovery/rhr/hrv/sleep belong to Aug 15 (wake day)!
        con.execute(
            "INSERT INTO cycles VALUES ('wf1','2026-08-14 07:00:00','2026-08-15 07:00:00','+08:00',"
            "81.0, 14.2, 51.0, 74.0, '2026-08-14 23:00:00', '2026-08-15 07:00:00', 450.0)"
        )
        # 4. Final (possibly unfinished) cycle on Aug 16: strain MUST be omitted, recovery & night values kept
        con.execute(
            "INSERT INTO cycles VALUES ('last1','2026-08-15T15:00:00.000Z','2026-08-16T04:00:00.000Z','UTC+08:00',"
            "76.0, 5.4, 52.0, 69.0, NULL, NULL, NULL)"
        )
        con.execute(
            "INSERT INTO sleeps VALUES ('s_last','last1','2026-08-15T15:00:00.000Z','2026-08-15T23:00:00.000Z','UTC+08:00',0,432.0)"
        )
        # 5. Workouts:
        #    - Old era run (40 min, z4=20%, z5=5% -> z45 = 10.0 min)
        #    - Overlap API run on same run (within 30 s, zone_four_milli=480000 (8m), zone_five_milli=180000 (3m) -> 11.0 min)
        #    - Non-running workout (Cycling) MUST be ignored
        #    - API run with NULL HR zones -> z45_min is None
        con.execute(
            "INSERT INTO workouts VALUES ('w_old','2026-08-11 08:00:00','2026-08-11 08:40:00','+08:00','Running',20.0,5.0,NULL,NULL)"
        )
        con.execute(
            "INSERT INTO workouts VALUES ('w_api','2026-08-11T00:00:20Z','2026-08-11T00:40:20Z','UTC++08:00','Running',NULL,NULL,480000,180000)"
        )
        con.execute(
            "INSERT INTO workouts VALUES ('w_cyc','2026-08-12T01:00:00Z','2026-08-12T02:00:00Z','UTC+08:00','Cycling',NULL,NULL,600000,0)"
        )
        con.execute(
            "INSERT INTO workouts VALUES ('w_noz','2026-08-13T01:00:00Z','2026-08-13T01:30:00Z','UTC+08:00','Running',NULL,NULL,NULL,NULL)"
        )
    con.close()

    # Make whoop.db and its directory strictly read-only to prove the importer never writes to it
    os.chmod(whoop_path, stat.S_IRUSR | stat.S_IRGRP | stat.S_IROTH)
    os.chmod(whoop_dir, stat.S_IRUSR | stat.S_IXUSR)
    try:
        comp_db = _make_companion_db(tmp_path)

        # --dry-run writes nothing and prints counts + date ranges only (never health values)
        rc = iw.main(["--whoop-db", whoop_path, "--db", comp_db, "--user", UID, "--dry-run"])
        assert rc == 0
        out = capsys.readouterr().out
        assert "whoop_daily: 5 rows (2026-08-11 .. 2026-08-16)" in out and "(dry-run)" in out
        assert "whoop_runs: 2 rows (2026-08-11 .. 2026-08-13)" in out
        for secret in ("71.5", "12.3", "66.2", "445", "63.4", "14.2", "402", "11.0", "76.0", "5.4", "432"):
            assert secret not in out
        with db.ro(comp_db) as c:
            assert c.execute("SELECT COUNT(*) FROM whoop_daily").fetchone()[0] == 0
            assert c.execute("SELECT COUNT(*) FROM whoop_runs").fetchone()[0] == 0

        # Real import, run TWICE to verify repeatable upsert
        assert iw.main(["--whoop-db", whoop_path, "--db", comp_db, "--user", UID]) == 0
        out1 = capsys.readouterr().out
        assert iw.main(["--whoop-db", whoop_path, "--db", comp_db, "--user", UID]) == 0
        out2 = capsys.readouterr().out
        assert out1 == out2
        for secret in ("71.5", "12.3", "66.2", "445", "63.4", "14.2", "402"):
            assert secret not in out1

        with db.ro(comp_db) as c:
            daily = {r["day"]: dict(r) for r in c.execute("SELECT * FROM whoop_daily ORDER BY day")}
            runs = [dict(r) for r in c.execute("SELECT * FROM whoop_runs ORDER BY start_utc")]

        # Old era sleep-first day (Aug 11)
        assert daily["2026-08-11"]["recovery"] == 71.5 and daily["2026-08-11"]["strain"] == 12.3
        assert daily["2026-08-11"]["rhr"] == 53.0 and daily["2026-08-11"]["hrv_ms"] == 66.2
        assert daily["2026-08-11"]["sleep_min"] == 445.0 and daily["2026-08-11"]["sleep_mid_min"] == 180.0

        # Deduplicated overlap day (Aug 12): API values win + main sleep (402, not nap 55 or old 390)
        assert daily["2026-08-12"]["recovery"] == 64.0 and daily["2026-08-12"]["strain"] == 10.5
        assert daily["2026-08-12"]["sleep_min"] == 402.0 and daily["2026-08-12"]["sleep_mid_min"] == 180.0

        # Wake-first cycle: strain on Aug 14, recovery/rhr/hrv/sleep on Aug 15
        assert daily["2026-08-14"]["strain"] == 14.2 and daily["2026-08-14"]["recovery"] is None
        assert daily["2026-08-15"]["recovery"] == 81.0 and daily["2026-08-15"]["rhr"] == 51.0
        assert daily["2026-08-15"]["sleep_min"] == 450.0 and daily["2026-08-15"]["strain"] is None

        # Last cycle (Aug 16): strain left out, recovery/rhr/hrv/sleep kept
        assert daily["2026-08-16"]["strain"] is None
        assert daily["2026-08-16"]["recovery"] == 76.0 and daily["2026-08-16"]["rhr"] == 52.0
        assert daily["2026-08-16"]["hrv_ms"] == 69.0 and daily["2026-08-16"]["sleep_min"] == 432.0

        # Runs: deduplicated overlap -> API run wins (11.0 min z45), cycling skipped, no-zone run has z45_min=None
        assert len(runs) == 2
        assert runs[0]["start_utc"] == "2026-08-11T00:00:20Z" and runs[0]["duration_s"] == 2400.0 and runs[0]["z45_min"] == 11.0
        assert runs[1]["start_utc"] == "2026-08-13T01:00:00Z" and runs[1]["duration_s"] == 1800.0 and runs[1]["z45_min"] is None
    finally:
        os.chmod(whoop_dir, stat.S_IRWXU)
        os.chmod(whoop_path, stat.S_IRUSR | stat.S_IWUSR)


def test_import_whoop_sleepless_cycle_does_not_steal_next_cycles_sleep(tmp_path):
    """A sleepless cycle contiguous with the next cycle must not steal the next cycle's main sleep
    (neither when the next sleep carries its own cycle_id nor when cycle_id is NULL)."""
    whoop_path = str(tmp_path / "whoop_sleepless.db")
    con = _make_whoop_db(whoop_path)
    with con:
        # c0 (Aug 10): normal sleep-first cycle (23:00+08 Aug 09 -> 23:00+08 Aug 10)
        con.execute(
            "INSERT INTO cycles VALUES ('c0','2026-08-09T15:00:00Z','2026-08-10T15:00:00Z','UTC+08:00',"
            "70.0, 10.1, 54.0, 65.0, NULL, NULL, NULL)"
        )
        con.execute(
            "INSERT INTO sleeps VALUES ('s0','c0','2026-08-09T15:00:00Z','2026-08-09T23:00:00Z','UTC+08:00',0,420.0)"
        )
        # c1 (Aug 11): sleepless cycle contiguous with c2 (23:00+08 Aug 10 -> 23:00+08 Aug 11)
        con.execute(
            "INSERT INTO cycles VALUES ('c1','2026-08-10T15:00:00Z','2026-08-11T15:00:00Z','UTC+08:00',"
            "68.0, 15.4, 55.0, 62.0, NULL, NULL, NULL)"
        )
        # c2 (Aug 12): normal cycle with sleep carrying cycle_id='c2'
        con.execute(
            "INSERT INTO cycles VALUES ('c2','2026-08-11T15:00:00Z','2026-08-12T15:00:00Z','UTC+08:00',"
            "74.0, 11.8, 52.0, 69.0, NULL, NULL, NULL)"
        )
        con.execute(
            "INSERT INTO sleeps VALUES ('s2','c2','2026-08-11T15:00:00Z','2026-08-11T23:00:00Z','UTC+08:00',0,440.0)"
        )
        # c3 (Aug 13): sleepless cycle contiguous with c4 whose sleep has cycle_id=NULL
        con.execute(
            "INSERT INTO cycles VALUES ('c3','2026-08-12T15:00:00Z','2026-08-13T15:00:00Z','UTC+08:00',"
            "67.0, 16.2, 56.0, 60.0, NULL, NULL, NULL)"
        )
        # c4 (Aug 14): normal cycle with sleep having cycle_id=NULL (must match c4, NOT c3!)
        con.execute(
            "INSERT INTO cycles VALUES ('c4','2026-08-13T15:00:00Z','2026-08-14T15:00:00Z','UTC+08:00',"
            "79.0, 12.6, 51.0, 72.0, NULL, NULL, NULL)"
        )
        con.execute(
            "INSERT INTO sleeps VALUES ('s4',NULL,'2026-08-13T15:00:00Z','2026-08-13T23:00:00Z','UTC+08:00',0,430.0)"
        )
        # c5 (Aug 15): final cycle so c0..c4 are all completed cycles
        con.execute(
            "INSERT INTO cycles VALUES ('c5','2026-08-14T15:00:00Z','2026-08-15T15:00:00Z','UTC+08:00',"
            "75.0, 9.0, 53.0, 68.0, NULL, NULL, NULL)"
        )
        con.execute(
            "INSERT INTO sleeps VALUES ('s5','c5','2026-08-14T15:00:00Z','2026-08-14T23:00:00Z','UTC+08:00',0,425.0)"
        )
    con.close()

    daily_rows, _ = iw.read_whoop(whoop_path)
    daily = {r["day"]: r for r in daily_rows}

    # Aug 10 keeps its own strain (10.1), never overwritten by sleepless c1 (15.4)
    assert daily["2026-08-10"]["strain"] == 10.1 and daily["2026-08-10"]["recovery"] == 70.0
    # Aug 11 gets c1's strain (15.4) and recovery (68.0), with no stolen sleep
    assert daily["2026-08-11"]["strain"] == 15.4 and daily["2026-08-11"]["recovery"] == 68.0
    assert daily["2026-08-11"]["sleep_min"] is None
    # Aug 12 keeps c2's real values (neither overwritten by c1's recovery nor by sleepless c3's strain)
    assert daily["2026-08-12"]["strain"] == 11.8 and daily["2026-08-12"]["recovery"] == 74.0
    assert daily["2026-08-12"]["sleep_min"] == 440.0
    # Aug 13 gets c3's strain (16.2) and recovery (67.0), with no stolen sleep
    assert daily["2026-08-13"]["strain"] == 16.2 and daily["2026-08-13"]["recovery"] == 67.0
    assert daily["2026-08-13"]["sleep_min"] is None
    # Aug 14 gets c4's own sleep (430.0), strain (12.6), and recovery (79.0)
    assert daily["2026-08-14"]["strain"] == 12.6 and daily["2026-08-14"]["recovery"] == 79.0
    assert daily["2026-08-14"]["sleep_min"] == 430.0


def test_import_whoop_same_era_back_to_back_short_runs_not_merged(tmp_path):
    """A short warmup (<5 min) followed immediately by a separate run in the same era must keep both runs;
    cross-era runs starting within 300 s still deduplicate."""
    whoop_path = str(tmp_path / "whoop_runs_dedup.db")
    con = _make_whoop_db(whoop_path)
    with con:
        # Same era (API): 3-min warmup + 30-min run starting 30 s later (210 s between starts, no overlap)
        con.execute(
            "INSERT INTO workouts VALUES ('a_wu','2026-08-11T00:00:00Z','2026-08-11T00:03:00Z','UTC+08:00','Running',NULL,NULL,0,0)"
        )
        con.execute(
            "INSERT INTO workouts VALUES ('a_main','2026-08-11T00:03:30Z','2026-08-11T00:33:30Z','UTC+08:00','Running',NULL,NULL,240000,120000)"
        )
        # Same era (old CSV): 4-min warmup + 25-min run starting right after (240 s between starts, no overlap)
        con.execute(
            "INSERT INTO workouts VALUES ('o_wu','2026-08-12 08:00:00','2026-08-12 08:04:00','+08:00','Running',0.0,0.0,NULL,NULL)"
        )
        con.execute(
            "INSERT INTO workouts VALUES ('o_main','2026-08-12 08:04:00','2026-08-12 08:29:00','+08:00','Running',10.0,10.0,NULL,NULL)"
        )
        # Cross-era non-overlapping short runs within 300 s -> MUST still deduplicate (API wins)
        con.execute(
            "INSERT INTO workouts VALUES ('x_old','2026-08-13 08:00:00','2026-08-13 08:02:00','+08:00','Running',10.0,0.0,NULL,NULL)"
        )
        con.execute(
            "INSERT INTO workouts VALUES ('x_api','2026-08-13T00:03:00Z','2026-08-13T00:05:00Z','UTC+08:00','Running',NULL,NULL,60000,0)"
        )
    con.close()

    _, runs = iw.read_whoop(whoop_path)
    assert [(r["start_utc"], r["duration_s"]) for r in runs] == [
        ("2026-08-11T00:00:00Z", 180.0),
        ("2026-08-11T00:03:30Z", 1800.0),
        ("2026-08-12T00:00:00Z", 240.0),
        ("2026-08-12T00:04:00Z", 1500.0),
        ("2026-08-13T00:03:00Z", 120.0),
    ]


def test_import_whoop_omits_last_cycle_strain_keeps_recovery_and_night(tmp_path):
    """The chronologically last cycle in whoop.db may be unfinished: omit its strain (regardless of row order or
    cycle_end) while keeping recovery, rhr, hrv_ms, sleep_min and sleep_mid_min."""
    whoop_path = str(tmp_path / "whoop_last.db")
    con = _make_whoop_db(whoop_path)
    with con:
        # Insert the chronologically LAST cycle FIRST (with a populated cycle_end)
        con.execute(
            "INSERT INTO cycles VALUES ('c_last','2026-08-12T15:00:00Z','2026-08-13T06:00:00Z','UTC+08:00',"
            "77.0, 4.5, 50.0, 72.0, NULL, NULL, NULL)"
        )
        con.execute(
            "INSERT INTO sleeps VALUES ('s_last','c_last','2026-08-12T15:00:00Z','2026-08-12T23:00:00Z','UTC+08:00',0,435.0)"
        )
        # Earlier cycles inserted AFTER
        con.execute(
            "INSERT INTO cycles VALUES ('c_1','2026-08-10T15:00:00Z','2026-08-11T15:00:00Z','UTC+08:00',"
            "69.0, 13.2, 54.0, 64.0, NULL, NULL, NULL)"
        )
        con.execute(
            "INSERT INTO sleeps VALUES ('s_1','c_1','2026-08-10T15:00:00Z','2026-08-10T23:00:00Z','UTC+08:00',0,410.0)"
        )
        con.execute(
            "INSERT INTO cycles VALUES ('c_2','2026-08-11T15:00:00Z','2026-08-12T15:00:00Z','UTC+08:00',"
            "73.0, 11.9, 52.0, 68.0, NULL, NULL, NULL)"
        )
        con.execute(
            "INSERT INTO sleeps VALUES ('s_2','c_2','2026-08-11T15:00:00Z','2026-08-11T23:00:00Z','UTC+08:00',0,425.0)"
        )
    con.close()

    daily_rows, _ = iw.read_whoop(whoop_path)
    daily = {r["day"]: r for r in daily_rows}
    assert daily["2026-08-11"]["strain"] == 13.2
    assert daily["2026-08-12"]["strain"] == 11.9
    # Last cycle (Aug 13): strain omitted, recovery & night values kept
    assert daily["2026-08-13"]["strain"] is None
    assert daily["2026-08-13"]["recovery"] == 77.0
    assert daily["2026-08-13"]["rhr"] == 50.0
    assert daily["2026-08-13"]["hrv_ms"] == 72.0
    assert daily["2026-08-13"]["sleep_min"] == 435.0
    assert daily["2026-08-13"]["sleep_mid_min"] == 180.0

    # Also check an open last cycle (cycle_end NULL) with a cross-era duplicate within 60 s
    whoop_open = str(tmp_path / "whoop_open.db")
    con2 = _make_whoop_db(whoop_open)
    with con2:
        con2.execute(
            "INSERT INTO cycles VALUES ('o_last','2026-08-12 23:00:00',NULL,'+08:00',"
            "71.0, 3.8, 53.0, 66.0, '2026-08-12 23:00:00', '2026-08-13 07:00:00', 420.0)"
        )
        con2.execute(
            "INSERT INTO cycles VALUES ('a_last','2026-08-12T15:00:40Z',NULL,'UTC+08:00',"
            "72.0, 3.9, 52.0, 67.0, NULL, NULL, NULL)"
        )
        con2.execute(
            "INSERT INTO sleeps VALUES ('sa_last','a_last','2026-08-12T15:00:40Z','2026-08-12T23:00:40Z','UTC+08:00',0,422.0)"
        )
    con2.close()

    daily2 = {r["day"]: r for r in iw.read_whoop(whoop_open)[0]}
    assert daily2["2026-08-13"]["strain"] is None
    assert daily2["2026-08-13"]["recovery"] == 72.0
    assert daily2["2026-08-13"]["sleep_min"] == 422.0


# ================================================================= Part C: backfill_health_age.py
def _seed_profile(db_path: str, vo2=48.0, as_of="2026-09-01"):
    with db.tx(db_path) as c:
        c.execute(
            "INSERT INTO overlay_profile (user_id, birth_year, sex, vo2, vo2_method, vo2_as_of, updated_at) "
            "VALUES (?, 1982, 'm', ?, 'vdot', ?, '2026-11-01T00:00:00Z')",
            (UID, vo2, as_of),
        )


def test_backfill_gates_factors_marking_dry_run_and_v2_untouched(tmp_path, capsys):
    p = _make_companion_db(tmp_path)
    _seed_profile(p, vo2=48.0, as_of="2026-10-10")
    now = datetime(2026, 10, 15, 10, 0, tzinfo=timezone.utc)  # today = 2026-10-15, yesterday = 2026-10-14

    with db.tx(p) as c:
        # Existing v2 row (must NEVER be changed) and existing v3 row on 2026-10-13 (must NOT be overwritten)
        c.execute(
            "INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, "
            "factors_json, computed_at, estimated) VALUES (?,'2026-10-11',2,44.0,-2.0,42.0,'[]','t',0)",
            (UID,),
        )
        c.execute(
            "INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, "
            "factors_json, computed_at, estimated) VALUES (?,'2026-10-13',3,44.0,-9.9,34.1,'[{\"keep\":1}]','orig',0)",
            (UID,),
        )
        # One server run on 2026-10-11 (no habits at all -> need_answers must NOT block backfill!)
        c.execute(
            "INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, duration_s, "
            "distance_m, received_at) VALUES (?,'r1','2026-10-11T08:00:00Z','2026-10-11T08:45:00Z',0,'UTC','easy',2700,8000,'t')",
            (UID,),
        )

    # Dry-run writes nothing and prints counts/dates only
    s_dry = bf.backfill(p, UID, date(2026, 10, 9), dry_run=True, now=now)
    # 2026-10-09: vo2_as_of (10-10) is AFTER day -> skipped
    # 2026-10-10: no run yet -> skipped
    # 2026-10-11, 2026-10-12, 2026-10-14: written (3 days, all estimated=1 since no habits)
    # 2026-10-13: already has v3 -> skipped_existing
    # 2026-10-15 (today): never backfilled
    assert s_dry["written"] == 3 and s_dry["estimated"] == 3 and s_dry["exact"] == 0
    assert s_dry["skipped_existing"] == 1 and s_dry["skipped_gates"] == 2
    with db.ro(p) as c:
        assert c.execute("SELECT COUNT(*) FROM health_age_daily WHERE formula_v=3").fetchone()[0] == 1

    # Real run
    s = bf.backfill(p, UID, date(2026, 10, 9), dry_run=False, now=now)
    assert s["written"] == 3 and s["from_day"] == "2026-10-11" and s["to_day"] == "2026-10-14"

    with db.ro(p) as c:
        v3 = {r["local_date"]: dict(r) for r in c.execute("SELECT * FROM health_age_daily WHERE formula_v=3")}
        v2 = c.execute("SELECT * FROM health_age_daily WHERE formula_v=2").fetchall()
    assert set(v3) == {"2026-10-11", "2026-10-12", "2026-10-13", "2026-10-14"}
    assert "2026-10-09" not in v3 and "2026-10-10" not in v3 and "2026-10-15" not in v3
    # Existing v3 row on 2026-10-13 untouched
    assert v3["2026-10-13"]["offset_y"] == -9.9 and v3["2026-10-13"]["computed_at"] == "orig"
    # New backfilled rows have estimated=1 and every factor marked "backfill": true
    for d_iso in ("2026-10-11", "2026-10-12", "2026-10-14"):
        assert v3[d_iso]["estimated"] == 1
        facs = json.loads(v3[d_iso]["factors_json"])
        assert facs and all(f.get("backfill") is True for f in facs)
        by_k = {f["key"]: f for f in facs}
        assert by_k["alcohol"]["status"] == "missing" and by_k["food"]["status"] == "missing"
    # v2 row untouched
    assert len(v2) == 1 and v2[0]["offset_y"] == -2.0 and v2[0]["health_age"] == 42.0

    # Undo: deleting formula_v=3 leaves v2 intact
    with db.tx(p) as c:
        c.execute("DELETE FROM health_age_daily WHERE formula_v=3")
    with db.ro(p) as c:
        assert c.execute("SELECT COUNT(*) FROM health_age_daily WHERE formula_v=3").fetchone()[0] == 0
        assert c.execute("SELECT COUNT(*) FROM health_age_daily WHERE formula_v=2").fetchone()[0] == 1

    # CLI output never prints any health value
    assert bf.main(["--db", p, "--user", UID, "--from", "2026-10-11", "--dry-run"]) == 0
    cli_out = capsys.readouterr().out
    assert "health_age v3:" in cli_out and "48.0" not in cli_out and "42.0" not in cli_out


def test_backfill_never_mixes_band_and_whoop_within_a_window():
    day = date(2026, 10, 20)

    def b_night(ago, rhr=55, hrv=60.0, smin=430, smid=180, cov=90):
        return {
            "day": (day - timedelta(days=ago)).isoformat(), "source": "strap",
            "rhr": rhr, "hrv_ms": hrv, "sleep_min": smin, "sleep_mid_min": smid,
            "steps": None, "coverage_pct": cov,
        }

    def w_night(ago, rhr=75, hrv=40.0, smin=350, smid=240):
        return {
            "day": (day - timedelta(days=ago)).isoformat(),
            "rhr": rhr, "hrv_ms": hrv, "sleep_min": smin, "sleep_mid_min": smid,
        }

    # Case 1: 3 band nights + 3 WHOOP nights in 7-day window -> MUST NOT mix -> rhr & sleep_dur missing!
    facs, used_w = bf._backfill_measured_factors(
        [b_night(k) for k in (0, 1, 2)],
        [w_night(k) for k in (3, 4, 5)],
        day, None,
    )
    fk = {f["key"]: f for f in facs}
    assert fk["rhr"]["status"] == "missing" and fk["sleep_dur"]["status"] == "missing" and used_w is False

    # Case 2: 3 band nights (0,1,2) + WHOOP on ALL 7 days (0..6) -> days 0,1,2 have band rows, so WHOOP only gets
    # days 3,4,5,6 (4 nights >= 4) -> uses WHOOP alone (rhr=75, NOT band 55)!
    facs, used_w = bf._backfill_measured_factors(
        [b_night(k, rhr=55) for k in (0, 1, 2)],
        [w_night(k, rhr=75) for k in range(0, 7)],
        day, None,
    )
    fk = {f["key"]: f for f in facs}
    assert fk["rhr"]["status"] == "ok" and fk["rhr"]["years"] == pytest.approx(ha._measured("rhr", 75)["years"])
    assert used_w is True

    # Case 3: 4 band nights (0..3) + 7 WHOOP nights -> band meets min by itself -> uses band alone (rhr=55)!
    facs, used_w = bf._backfill_measured_factors(
        [b_night(k, rhr=55) for k in range(0, 4)],
        [w_night(k, rhr=75) for k in range(0, 7)],
        day, None,
    )
    fk = {f["key"]: f for f in facs}
    assert fk["rhr"]["status"] == "ok" and fk["rhr"]["years"] == pytest.approx(ha._measured("rhr", 55)["years"])
    assert used_w is False

    # Case 4: 28-night sleep_reg: 10 band nights + 10 WHOOP nights -> MUST NOT mix -> missing!
    facs, _ = bf._backfill_measured_factors(
        [b_night(k) for k in range(0, 10)],
        [w_night(k) for k in range(10, 20)],
        day, None,
    )
    assert {f["key"]: f for f in facs}["sleep_reg"]["status"] == "missing"

    # Case 5: HRV: 7 band recent nights + 14 WHOOP baseline nights -> MUST NOT mix band 7d with WHOOP 28d -> missing!
    facs, _ = bf._backfill_measured_factors(
        [b_night(k, hrv=65.0) for k in range(0, 7)],
        [w_night(k, hrv=50.0) for k in range(7, 21)],
        day, None,
    )
    assert {f["key"]: f for f in facs}["hrv"]["status"] == "missing"

    # Case 6: Thin band night (coverage 30%) on day 3 still blocks WHOOP on day 3 (leaving only 3 WHOOP days -> missing)
    facs, _ = bf._backfill_measured_factors(
        [b_night(3, cov=30)],
        [w_night(k) for k in (3, 4, 5, 6)],
        day, None,
    )
    assert {f["key"]: f for f in facs}["rhr"]["status"] == "missing"


def test_backfill_whoop_runs_overlap_and_exact_vs_estimated_flag(tmp_path):
    p = _make_companion_db(tmp_path)
    _seed_profile(p, vo2=48.0, as_of="2026-09-01")
    target_day = date(2026, 10, 20)
    now = datetime(2026, 10, 21, 10, 0, tzinfo=timezone.utc)

    with db.tx(p) as c:
        # Full 4 answered habit days -> normal need_answers gate passes
        for k in range(1, 5):
            d = (target_day - timedelta(days=k)).isoformat()
            for row, val in (("food", "yes"), ("sleep", "yes"), ("alcohol", "none")):
                c.execute("INSERT INTO daily_habits VALUES (?,?,?,?,?,'run',NULL,1)", (UID, d, row, val, "t"))
        # 4 qualifying band nights -> band meets minimum by itself (no WHOOP nights needed)
        for k in range(0, 4):
            d = (target_day - timedelta(days=k)).isoformat()
            c.execute("INSERT INTO overlay_measured (user_id, day, source, rhr, sleep_min, coverage_pct, night_at) "
                      "VALUES (?,?,'strap',58,430,90,'t')", (UID, d))
        # One real server run on 2026-10-18 08:00..09:00 (60 min, z4=10)
        c.execute(
            "INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, duration_s, "
            "distance_m, zone_min, received_at) "
            "VALUES (?,'srv1','2026-10-18T08:00:00Z','2026-10-18T09:00:00Z',0,'UTC','tempo',3600,10000,'{\"z4\":10}','t')",
            (UID,),
        )
        # Overlapping whoop_run (08:05..09:05) -> MUST be excluded (so NOT double-counted, and day stays estimated=0!)
        c.execute("INSERT INTO whoop_runs VALUES (?,'2026-10-18T08:05:00Z',3600.0,15.0)", (UID,))

    s = bf.backfill(p, UID, target_day, now=now)
    assert s["written"] == 1 and s["exact"] == 1 and s["estimated"] == 0
    with db.ro(p) as c:
        row = c.execute("SELECT estimated, factors_json FROM health_age_daily WHERE local_date=? AND formula_v=3",
                        (target_day.isoformat(),)).fetchone()
    assert row["estimated"] == 0
    fk = {f["key"]: f for f in json.loads(row["factors_json"])}
    # Only the 60 min server run counted: 2 * 60 / 4 = 30 mod-eq min/wk; z45 = 10/4 = 2.5 min/wk
    assert fk["z13"]["years"] == pytest.approx(ha._interp(ha.Z13_KNOTS, 30.0), abs=0.01)
    assert fk["z45"]["years"] == pytest.approx(ha._interp(ha.Z45_KNOTS, 2.5), abs=0.01)
    assert all(f["backfill"] is True for f in fk.values())

    # Now delete v3 row, add a NON-overlapping whoop_run (90 min, z45=30) -> MUST be counted and flips day to estimated=1!
    with db.tx(p) as c:
        c.execute("DELETE FROM health_age_daily WHERE formula_v=3")
        c.execute("INSERT INTO whoop_runs VALUES (?,'2026-10-15T07:00:00Z',5400.0,30.0)", (UID,))

    s2 = bf.backfill(p, UID, target_day, now=now)
    assert s2["written"] == 1 and s2["exact"] == 0 and s2["estimated"] == 1
    with db.ro(p) as c:
        row2 = c.execute("SELECT estimated, factors_json FROM health_age_daily WHERE local_date=? AND formula_v=3",
                         (target_day.isoformat(),)).fetchone()
    assert row2["estimated"] == 1
    fk2 = {f["key"]: f for f in json.loads(row2["factors_json"])}
    # Combined 60 + 90 = 150 min -> 2 * 150 / 4 = 75 mod-eq min/wk -> +1.5 y; z45 = (10 + 30) / 4 = 10 min/wk -> 0.0 y
    assert fk2["z13"]["years"] == pytest.approx(1.5, abs=0.01)
    assert fk2["z45"]["years"] == pytest.approx(0.0, abs=0.01)


def test_backfill_dry_run_succeeds_without_whoop_tables(tmp_path):
    """Running --dry-run against an older companion.db before db.init created whoop_daily/whoop_runs must not crash."""
    p = _make_companion_db(tmp_path)
    _seed_profile(p, vo2=48.0, as_of="2026-09-01")
    now = datetime(2026, 10, 15, 10, 0, tzinfo=timezone.utc)
    with db.tx(p) as c:
        c.execute(
            "INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, duration_s, "
            "distance_m, received_at) VALUES (?,'r1','2026-10-11T08:00:00Z','2026-10-11T08:45:00Z',0,'UTC','easy',2700,8000,'t')",
            (UID,),
        )
        c.execute("DROP TABLE whoop_runs")
        c.execute("DROP TABLE whoop_daily")

    summary = bf.backfill(p, UID, date(2026, 10, 11), dry_run=True, now=now)
    assert summary["dry_run"] is True and summary["written"] == 4 and summary["estimated"] == 4
    with db.ro(p) as c:
        tables = {r[0] for r in c.execute("SELECT name FROM sqlite_master WHERE type='table'")}
    assert "whoop_runs" not in tables and "whoop_daily" not in tables
