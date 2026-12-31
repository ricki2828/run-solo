"""Comprehensive tests for Daily Habit Score (0-100), formula_v=1.

Covers:
- All 15 scenario invariants from the Claude-cleared spec
- Earned rest monotonicity (walk >= rest), distinct workout days, 5-rest-day cap [100,100,100,100,100,70,70,70]
- 04:00 AM local day rollover & lazy/worker automatic day closure (B4)
- Additive schema safety & zero mutation of daily_habits CHECK (B1)
- Legacy sleep isolation (B2) & bidirectional conflict resolution + cascade recompute (B3, P1-6)
- Health Age P0-2 compatibility (5 days with zero daily_habits.sleep rows + valid strap nights; mod=49g preserved)
- Authenticated /api/habits/*, /v1/overlay/habits/v2, /internal/deck/habits, /internal/deck/fitness, /internal/deck/trend
- Privacy / no-logging guard (never logs scores or habit values)
- Additive migration & read-only replay on a COPY of live companion.db (never mutating live DB)
- Canonical shared JSON contract sample fixture (shared_habit_sample.json) at 07:00 SGT (day before in UTC)
"""
from __future__ import annotations

import json
import logging
import os
import sqlite3
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

import httpx
import pytest
from fastapi.testclient import TestClient

from companion import db, deck_fitness as df, habit_score as hs, health_age as ha
from companion.app import create_app
from companion.timeutil import iso, to_local
from conftest import OWNER, auth, enrol, make_settings, run_payload
from test_overlay import frozen_clock, now_utc  # noqa: F401
from tests.test_deck_fitness import DECK_TOKEN, dc, deck_auth, oc, today_of, vital_item  # noqa: F401

FIXTURE_PATH = Path(__file__).parent / "fixtures" / "shared_habit_sample.json"
LIVE_COMPANION_DB = Path("/home/ricki28/companion-data/companion.db")


# ===========================================================================
# 1. All 15 Scenario Invariants & Pure Scoring Engine
# ===========================================================================
SCENARIO_CASES = [
    # (name, DayInput, expected_score, expected_band, expected_status)
    ("1. Perfect Day", hs.DayInput(nutrition="clean", sugar="none", alcohol="none", sleep_min=450, sleep_mid_dev=15, sleep_cov=99, exercise="workout"), 100, "green", "final"),
    ("2. Earned Rest Day", hs.DayInput(nutrition="clean", sugar="none", alcohol="none", sleep_min=440, sleep_mid_dev=20, sleep_cov=99, exercise="rest", distinct_workout_days_6d=4, neutral_rest_days_6d=0, consecutive_rest_days=0), 100, "green", "final"),
    ("3. Earned Rest + Walk (monotonicity)", hs.DayInput(nutrition="clean", sugar="none", alcohol="none", sleep_min=440, sleep_mid_dev=20, sleep_cov=99, exercise="active", distinct_workout_days_6d=4, neutral_rest_days_6d=0, consecutive_rest_days=0), 100, "green", "final"),
    ("4. Great Day + 1-2 Drinks", hs.DayInput(nutrition="clean", sugar="none", alcohol="few", sleep_min=435, sleep_mid_dev=20, sleep_cov=99, exercise="workout"), 85, "green", "final"),
    ("5. Active Walk + Mixed + Little Sugar", hs.DayInput(nutrition="mixed", sugar="little", alcohol="none", sleep_min=425, sleep_mid_dev=25, sleep_cov=99, exercise="active", distinct_workout_days_6d=2), 76, "green", "final"),
    ("6. Typical Good Day + 1-2 Drinks", hs.DayInput(nutrition="mixed", sugar="little", alcohol="few", sleep_min=400, sleep_mid_dev=30, sleep_cov=99, exercise="workout"), 67, "amber", "final"),
    ("7. 3rd Consecutive Rest Day (cap hit)", hs.DayInput(nutrition="clean", sugar="none", alcohol="none", sleep_min=435, sleep_mid_dev=20, sleep_cov=99, exercise="rest", distinct_workout_days_6d=3, neutral_rest_days_6d=2, consecutive_rest_days=2), 70, "amber", "final"),
    ("8. Great Day + 3-4 Drinks", hs.DayInput(nutrition="clean", sugar="none", alcohol="mod", sleep_min=450, sleep_mid_dev=15, sleep_cov=99, exercise="workout"), 58, "amber", "final"),
    ("9. Exercise + High Sugar + Poor Sleep", hs.DayInput(nutrition="mixed", sugar="lot", alcohol="none", sleep_min=310, sleep_mid_dev=55, sleep_cov=99, exercise="workout"), 55, "amber", "final"),
    ("10. Typical Day + 3-4 Drinks", hs.DayInput(nutrition="mixed", sugar="little", alcohol="mod", sleep_min=390, sleep_mid_dev=40, sleep_cov=99, exercise="active", distinct_workout_days_6d=2), 41, "red", "final"),
    ("11. Great Day + Heavy 5+", hs.DayInput(nutrition="clean", sugar="none", alcohol="lot", sleep_min=450, sleep_mid_dev=15, sleep_cov=99, exercise="workout"), 30, "red", "final"),
    ("12. Big Night Out (5+)", hs.DayInput(nutrition="poor", sugar="lot", alcohol="lot", sleep_min=300, sleep_mid_dev=95, sleep_cov=99, exercise="none", distinct_workout_days_6d=2), 2, "red", "final"),
    ("13. Sleepless Night (90m, 99% cov)", hs.DayInput(nutrition="clean", sugar="none", alcohol="none", sleep_min=90, sleep_mid_dev=None, sleep_cov=99, exercise="workout"), 72, "amber", "final"),
    ("14. Noon CLEAN DAY (open day)", hs.DayInput(nutrition="clean", sugar="none", alcohol="none", sleep_min=430, sleep_mid_dev=18, sleep_cov=99, exercise=None, day_closed=False), 100, "green", "provisional"),
    ("15. Legacy Client (food=no, alc=few)", hs.DayInput(nutrition="no", sugar=None, alcohol="few", sleep_manual=None, sleep_min=410, sleep_mid_dev=20, sleep_cov=99, exercise="workout", day_closed=True), 73, "amber", "incomplete"),
]


@pytest.mark.parametrize("name,inp,want_score,want_band,want_status", SCENARIO_CASES, ids=[c[0] for c in SCENARIO_CASES])
def test_all_15_scenarios(name, inp, want_score, want_band, want_status):
    res = hs.score_day(inp)
    assert res.score == want_score, f"{name}: got {res}"
    assert res.band == want_band, f"{name}: got {res}"
    assert res.status == want_status, f"{name}: got {res}"


def test_earned_rest_monotonicity_and_5_day_cap():
    # Walk on earned rest day NEVER < resting
    r_rest = hs.score_day(SCENARIO_CASES[1][1])
    r_walk = hs.score_day(SCENARIO_CASES[2][1])
    assert r_walk.score is not None and r_rest.score is not None
    assert r_walk.score >= r_rest.score == 100

    # 3 workouts then 5 consecutive rest days -> [100, 100, 100, 100, 100, 70, 70, 70]
    seq_scores = []
    neutral_used: list[int] = []
    for day_idx in range(1, 9):
        if day_idx <= 3:
            res = hs.score_day(hs.DayInput(
                nutrition="clean", sugar="none", alcohol="none",
                sleep_min=440, sleep_mid_dev=15, sleep_cov=99, exercise="workout",
                distinct_workout_days_6d=day_idx - 1,
            ))
        else:
            w6 = sum(1 for d in range(max(1, day_idx - 6), day_idx) if d <= 3)
            nr6 = sum(1 for d in neutral_used if day_idx - 6 <= d < day_idx)
            consec = 0
            k = day_idx - 1
            while k in neutral_used:
                consec += 1
                k -= 1
            res = hs.score_day(hs.DayInput(
                nutrition="clean", sugar="none", alcohol="none",
                sleep_min=440, sleep_mid_dev=15, sleep_cov=99, exercise="rest",
                distinct_workout_days_6d=w6, neutral_rest_days_6d=nr6, consecutive_rest_days=consec,
            ))
            if res.used_neutral_rest:
                neutral_used.append(day_idx)
        seq_scores.append(res.score)
    assert seq_scores == [100, 100, 100, 100, 100, 70, 70, 70]


def test_single_zero_drinks_and_legacy_sleep_forbidden():
    # Single '0 drinks' tap with nothing else returns unlogged (None), not fake 80
    r0 = hs.score_day(hs.DayInput(alcohol="none", day_closed=False))
    assert r0.score is None and r0.status == "unlogged" and r0.band == "none"

    # B2: legacy 'yes'/'no' sleep aliases must NEVER be accepted
    assert "yes" not in hs.SLEEP_MANUAL_FRAC and "no" not in hs.SLEEP_MANUAL_FRAC
    with pytest.raises(ValueError):
        hs.score_day(hs.DayInput(nutrition="clean", sugar="none", alcohol="none", sleep_manual="yes", exercise="workout"))


def test_0400_rollover_boundaries():
    # 03:59 SGT on 2030-01-06 (= 2030-01-05 19:59 UTC) -> still habit day 2030-01-05!
    t_before = datetime(2030, 1, 5, 19, 59, tzinfo=timezone.utc)
    assert hs.habit_today("Asia/Singapore", t_before) == date(2030, 1, 5)
    # 04:00 SGT on 2030-01-06 (= 2030-01-05 20:00 UTC) -> rolls over to 2030-01-06!
    t_after = datetime(2030, 1, 5, 20, 0, tzinfo=timezone.utc)
    assert hs.habit_today("Asia/Singapore", t_after) == date(2030, 1, 6)
    assert hs.editable_days_v2(date(2030, 1, 6)) == [date(2030, 1, 3), date(2030, 1, 4), date(2030, 1, 5), date(2030, 1, 6)]


# ===========================================================================
# 2. Database Integration: B1, B2, B3, B4, P0-2 Health Age, Cascade Recompute
# ===========================================================================
def test_deck_tap_b1_projection_and_reset_b3(dc):  # noqa: F811
    t = hs.habit_today("UTC", now_utc())
    r = dc.post(
        "/internal/deck/habits",
        json={"day": t.isoformat(), "pillar": "alcohol", "value": "mod", "op_id": "deck-op-0001"},
        headers=deck_auth(),
    )
    assert r.status_code == 200 and r.headers["cache-control"] == "no-store"
    body = r.json()
    assert body["results"] == [{"op_id": "deck-op-0001", "status": "applied"}]
    assert body["habits"]["today"]["pillars"]["alcohol"]["value"] == "mod"
    assert body["habits"]["today"]["pillars"]["alcohol"]["source"] == "deck"

    # B1: habit_entries keeps source='deck', daily_habits gets projected source='health' & value='lot'
    with db.ro(dc.svc.s.db_path) as c:
        he = c.execute("SELECT value, source FROM habit_entries WHERE user_id=? AND day=? AND pillar='alcohol'",
                       (dc.uid, t.isoformat())).fetchone()
        dh = c.execute("SELECT value, source FROM daily_habits WHERE user_id=? AND day=? AND row='alcohol'",
                       (dc.uid, t.isoformat())).fetchone()
    assert dict(he) == {"value": "mod", "source": "deck"}
    assert dict(dh) == {"value": "lot", "source": "health"}

    # Replay same op_id -> idempotent 'applied'
    r2 = dc.post(
        "/internal/deck/habits",
        json={"day": t.isoformat(), "pillar": "alcohol", "value": "mod", "op_id": "deck-op-0001"},
        headers=deck_auth(),
    )
    assert r2.status_code == 200 and r2.json()["results"] == [{"op_id": "deck-op-0001", "status": "applied"}]

    # Clean day preset -> provisional (never final on open day!)
    r_clean = dc.post(
        "/internal/deck/habits",
        json={"day": t.isoformat(), "action": "clean_day", "op_id": "deck-clean-01"},
        headers=deck_auth(),
    )
    assert r_clean.status_code == 200
    today_st = r_clean.json()["habits"]["today"]
    assert today_st["status"] == "provisional" and today_st["score"] == 100
    assert today_st["pillars"]["alcohol"]["value"] == "none"
    assert today_st["pillars"]["nutrition"]["value"] == "clean"
    assert today_st["pillars"]["sugar"]["value"] == "none"

    # B3: RESET clears BOTH habit_entries AND projected daily_habits
    r_rst = dc.post(
        "/internal/deck/habits",
        json={"day": t.isoformat(), "action": "reset", "op_id": "deck-reset-01"},
        headers=deck_auth(),
    )
    assert r_rst.status_code == 200
    assert r_rst.json()["habits"]["today"]["status"] == "unlogged"
    assert r_rst.json()["habits"]["today"]["score"] is None
    with db.ro(dc.svc.s.db_path) as c:
        he_vals = {r["pillar"]: r["value"] for r in c.execute(
            "SELECT pillar, value FROM habit_entries WHERE user_id=? AND day=?", (dc.uid, t.isoformat()))}
        dh_vals = {r["row"]: r["value"] for r in c.execute(
            "SELECT row, value FROM daily_habits WHERE user_id=? AND day=?", (dc.uid, t.isoformat()))}
    assert all(v == "cleared" for v in he_vals.values())
    assert dh_vals.get("food") == "cleared" and dh_vals.get("alcohol") == "cleared"


def test_b3_legacy_edit_supersedes_different_bucket_preserves_same_bucket(dc):  # noqa: F811
    now = now_utc()
    y = hs.habit_today("UTC", now) - timedelta(days=1)
    # Write v2 alcohol='mod' and nutrition='poor' at T0
    t0 = now - timedelta(minutes=10)
    r = dc.post("/v1/overlay/habits/v2", json={"edits": [
        {"op_id": "v2-b3-0001", "day": y.isoformat(), "pillar": "alcohol", "value": "mod", "edited_at": iso(t0)},
        {"op_id": "v2-b3-0002", "day": y.isoformat(), "pillar": "nutrition", "value": "poor", "edited_at": iso(t0)},
        {"op_id": "v2-b3-0003", "day": y.isoformat(), "pillar": "sugar", "value": "none", "edited_at": iso(t0)},
        {"op_id": "v2-b3-0004", "day": y.isoformat(), "pillar": "sleep_night", "value": "great", "edited_at": iso(t0)},
        {"op_id": "v2-b3-0005", "day": y.isoformat(), "pillar": "exercise", "value": "workout", "edited_at": iso(t0)},
    ]}, headers=auth(dc.hub))
    assert r.status_code == 200
    assert r.json()["habit_score"]["yesterday"]["pillars"]["alcohol"]["value"] == "mod"
    assert r.json()["habit_score"]["yesterday"]["pillars"]["nutrition"]["value"] == "poor"
    # Score with workout(30)+sleep(28)+nut(0)+sugar(18)=76 * 0.58 = 44.08 -> 44
    assert r.json()["habit_score"]["yesterday"]["score"] == 44

    # Same-bucket legacy write ('lot' for alcohol, 'no' for food) at T1 > T0 MUST NOT downgrade 'mod' or 'poor'!
    t1 = now - timedelta(minutes=5)
    r_same = dc.post("/v1/overlay/habits", json={"edits": [
        {"op_id": "leg-same-01", "day": y.isoformat(), "row": "alcohol", "value": "lot", "edited_at": iso(t1)},
        {"op_id": "leg-same-02", "day": y.isoformat(), "row": "food", "value": "no", "edited_at": iso(t1)},
    ]}, headers=auth(dc.token))
    assert r_same.status_code == 200
    snap1 = dc.get("/api/habits/today", headers=auth(dc.hub)).json()
    assert snap1["yesterday"]["pillars"]["alcohol"]["value"] == "mod"
    assert snap1["yesterday"]["pillars"]["nutrition"]["value"] == "poor"
    assert snap1["yesterday"]["score"] == 44

    # Different-bucket legacy write ('none' for alcohol) at T2 > T1 MUST supersede 'mod' AND trigger recompute!
    t2 = now - timedelta(minutes=1)
    r_diff = dc.post("/v1/overlay/habits", json={"edits": [
        {"op_id": "leg-diff-01", "day": y.isoformat(), "row": "alcohol", "value": "none", "edited_at": iso(t2)},
    ]}, headers=auth(dc.token))
    assert r_diff.status_code == 200
    snap2 = dc.get("/api/habits/today", headers=auth(dc.hub)).json()
    assert snap2["yesterday"]["pillars"]["alcohol"]["value"] == "none"
    # Score jumps from 44 (x0.58) to 76 (x1.00)!
    assert snap2["yesterday"]["score"] == 76

    # Legacy clear (value=None) at T3 > T2 MUST clear alcohol!
    t3 = now
    r_clr = dc.post("/v1/overlay/habits", json={"edits": [
        {"op_id": "leg-clr-01", "day": y.isoformat(), "row": "alcohol", "value": None, "edited_at": iso(t3)},
    ]}, headers=auth(dc.token))
    assert r_clr.status_code == 200
    snap3 = dc.get("/api/habits/today", headers=auth(dc.hub)).json()
    assert snap3["yesterday"]["pillars"]["alcohol"]["value"] is None
    assert snap3["yesterday"]["status"] == "incomplete"


def test_b2_legacy_sleep_never_scored(dc):  # noqa: F811
    now = now_utc()
    y = to_local(now, "UTC").date() - timedelta(days=1)
    # Legacy client logs sleep='yes' (night after y) with NO strap night and NO sleep_night override
    assert dc.post("/v1/overlay/habits", json={"edits": [
        {"op_id": "leg-slp-01", "day": y.isoformat(), "row": "food", "value": "yes", "edited_at": iso(now)},
        {"op_id": "leg-slp-02", "day": y.isoformat(), "row": "sleep", "value": "yes", "edited_at": iso(now)},
        {"op_id": "leg-slp-03", "day": y.isoformat(), "row": "alcohol", "value": "none", "edited_at": iso(now)},
    ]}, headers=auth(dc.token)).status_code == 200
    snap = dc.get("/api/habits/today", headers=auth(dc.hub)).json()
    assert snap["yesterday"]["pillars"]["sleep_night"]["mode"] == "missing"
    assert snap["yesterday"]["parts"]["sleep"] is None


def test_b4_automatic_day_closure_after_0400_on_read_and_tick(tmp_path, fakes):
    s = make_settings(tmp_path, overlay=True, overlay_allowlist=frozenset({f"telegram:{OWNER}"}),
                      deck_fitness=True, deck_token=DECK_TOKEN)
    app = create_app(s, httpx.Client(transport=httpx.MockTransport(fakes.handler)), run_worker=False)
    with TestClient(app) as c:
        tok = enrol(c)
        c.put("/v1/me/timezone", json={"zone_id": "Asia/Singapore"}, headers=auth(tok))
        c.put("/v1/overlay", json={}, headers=auth(tok))
        uid = sqlite3.connect(s.db_path).execute("SELECT id FROM users").fetchone()[0]

        # At 2030-01-05 21:00 SGT (= 2030-01-05 13:00 UTC), user logs CLEAN DAY + sleep + workout -> provisional
        t_open = datetime(2030, 1, 5, 13, 0, tzinfo=timezone.utc)
        svc = app.state.svc
        with db.tx(s.db_path) as con:
            con.execute(
                "INSERT INTO overlay_measured (user_id, day, source, sleep_min, sleep_mid_min, coverage_pct, night_at) "
                "VALUES (?,'2030-01-05','strap',445,180,99.0,?)", (uid, iso(t_open)),
            )
        from companion.overlay import HabitLogIn
        res = svc.overlay.apply_habit_log(uid, HabitLogIn(day=date(2030, 1, 5), action="clean_day"), "health", now=t_open)
        assert res["habit_score"]["today"]["status"] == "provisional"
        with db.ro(s.db_path) as con:
            row = con.execute("SELECT status FROM habit_score_daily WHERE user_id=? AND day='2030-01-05'", (uid,)).fetchone()
        assert row["status"] == "provisional"

        # At 2030-01-06 03:30 SGT (= 2030-01-05 19:30 UTC), STILL open -> remains provisional
        t_0330 = datetime(2030, 1, 5, 19, 30, tzinfo=timezone.utc)
        assert hs.ensure_finalized(s.db_path, uid, t_0330) == 0

        # At 2030-01-06 04:05 SGT (= 2030-01-05 20:05 UTC), past rollover -> lazy finalize closes 2030-01-05!
        t_0405 = datetime(2030, 1, 5, 20, 5, tzinfo=timezone.utc)
        snap = hs.read_snapshot(s.db_path, uid, t_0405)
        assert snap["today_day"] == "2030-01-06"
        assert snap["yesterday"]["day"] == "2030-01-05"
        assert snap["yesterday"]["status"] == "final"
        with db.ro(s.db_path) as con:
            row2 = con.execute("SELECT status, score FROM habit_score_daily WHERE user_id=? AND day='2030-01-05'", (uid,)).fetchone()
        assert row2["status"] == "final" and row2["score"] == 70  # no workouts in prior 6d -> exercise='none' -> 70

        # Worker tick also finalizes any provisional day
        with db.tx(s.db_path) as con:
            con.execute("UPDATE habit_score_daily SET status='provisional' WHERE user_id=? AND day='2030-01-05'", (uid,))
        svc.tick_overlay(t_0405)
        with db.ro(s.db_path) as con:
            row3 = con.execute("SELECT status FROM habit_score_daily WHERE user_id=? AND day='2030-01-05'", (uid,)).fetchone()
        assert row3["status"] == "final"


def test_p0_2_health_age_auto_sleep_and_mod_alcohol(tmp_path, fakes):
    """P0-2 & B3: 5 days with NO daily_habits.sleep rows + valid strap nights -> Health Age computes cleanly,
    and alcohol='mod' (49g) in habit_entries is NOT downgraded to 'lot' (60g) by its projected daily_habits row!"""
    s = make_settings(tmp_path, overlay=True, overlay_allowlist=frozenset({f"telegram:{OWNER}"}))
    app = create_app(s, httpx.Client(transport=httpx.MockTransport(fakes.handler)), run_worker=False)
    with TestClient(app) as c:
        tok = enrol(c)
        c.put("/v1/overlay", json={}, headers=auth(tok))
        uid = sqlite3.connect(s.db_path).execute("SELECT id FROM users").fetchone()[0]
        now = datetime(2030, 1, 10, 13, 0, tzinfo=timezone.utc)
        today = date(2030, 1, 10)
        with db.tx(s.db_path) as con:
            con.execute(
                "INSERT INTO overlay_profile (user_id, birth_year, sex, vo2, vo2_method, vo2_as_of, updated_at) "
                "VALUES (?, 1982, 'm', 50.0, 'cooper', '2030-01-01', ?)", (uid, iso(now)),
            )
            con.execute(
                "INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, duration_s, distance_m, received_at, stale, real_upload) "
                "VALUES (?,?,?,?,0,'UTC','easy',2400,7000,?,0,1)",
                (uid, "r-ha-1", iso(now - timedelta(days=2)), iso(now - timedelta(days=2) + timedelta(minutes=40)), iso(now)),
            )
            for k in range(1, 6):
                d = today - timedelta(days=k)
                # Write ONLY habit_entries (nutrition + alcohol='mod'), ZERO daily_habits.sleep rows!
                hs.upsert_entry(con, uid, d, "nutrition", "clean", now, "health", f"op-ha-n-{k}", now)
                hs.upsert_entry(con, uid, d, "alcohol", "mod", now, "health", f"op-ha-a-{k}", now)
                con.execute(
                    "INSERT INTO overlay_measured (user_id, day, source, rhr, hrv_ms, sleep_min, sleep_mid_min, steps, coverage_pct, night_at, steps_at) "
                    "VALUES (?,?,'strap',55,48,430,180,9000,98.0,?,?)",
                    (uid, d.isoformat(), iso(now), iso(now)),
                )
        res = ha.ensure_today(s.db_path, uid, now)
        assert res is not None
        assert res["why"] == [], f"need_answers must NOT fire when valid strap nights exist: {res['why']}"
        assert res["health_age"] is not None
        # Check alcohol factor used mod=49g/d (343g/wk), NOT projected lot=60g/d (420g/wk):
        alc_f = next(f for f in res["factors"] if f["key"] == "alcohol")
        expected_mod_y = round(ha._interp(ha.ALC_KNOTS, 49.0 * 7), 2)
        expected_lot_y = round(ha._interp(ha.ALC_KNOTS, 60.0 * 7), 2)
        assert alc_f["years"] == expected_mod_y and alc_f["years"] != expected_lot_y


def test_api_routes_auth_scope_history_and_no_logging(dc, caplog):  # noqa: F811
    t = hs.habit_today("UTC", now_utc())
    # Unauth -> 401
    assert dc.get("/api/habits/today").status_code == 401
    assert dc.post("/api/habits/log", json={"pillar": "sugar", "value": "none"}).status_code == 401
    assert dc.get("/api/habits/history").status_code == 401
    assert dc.post("/v1/overlay/habits/v2", json={"edits": []}).status_code == 401
    # Wrong scope (gym) -> 404
    assert dc.get("/api/habits/today", headers=auth(dc.gym)).status_code == 404
    assert dc.post("/api/habits/log", json={"pillar": "sugar", "value": "none"}, headers=auth(dc.gym)).status_code == 404
    # Deck internal rejects missing token & forwarded headers -> 404
    assert dc.get("/internal/deck/habits").status_code == 404
    assert dc.get("/internal/deck/habits", headers={**deck_auth(), "x-forwarded-for": "1.2.3.4"}).status_code == 404
    assert dc.post("/internal/deck/habits", json={"pillar": "sugar", "value": "none"}, headers={**deck_auth(), "cf-connecting-ip": "1.2.3.4"}).status_code == 404

    caplog.clear()
    caplog.set_level(logging.DEBUG)
    r_log = dc.post(
        "/api/habits/log",
        json={"day": t.isoformat(), "action": "clean_day", "op_id": "api-clean-01"},
        headers=auth(dc.hub),
    )
    assert r_log.status_code == 200 and r_log.headers["cache-control"] == "no-store"
    assert r_log.json()["habit_score"]["today"]["score"] == 100

    r_today = dc.get("/api/habits/today", headers=auth(dc.hub))
    assert r_today.status_code == 200 and r_today.json()["today"]["score"] == 100

    r_hist = dc.get("/api/habits/history?days=30", headers=auth(dc.hub))
    assert r_hist.status_code == 200 and r_hist.json()["days"] == 30 and len(r_hist.json()["items"]) == 30

    # Deck fitness includes habit_score
    r_fit = dc.get("/internal/deck/fitness", headers=deck_auth())
    assert r_fit.status_code == 200
    assert r_fit.json()["metrics"]["habit_score"]["value"] == 100
    assert r_fit.json()["metrics"]["habit_score"]["colour"] == "green"

    # GET /v1/overlay stays backward-compatible AND includes habit_score
    r_ov = dc.get("/v1/overlay", headers=auth(dc.hub))
    assert r_ov.status_code == 200
    ov = r_ov.json()
    assert len(ov["editable_days"]) == 3  # legacy [M-3..M-1] untouched
    assert len(ov["habit_score"]["editable_days"]) == 4  # v2 [H-3..H]
    assert ov["habit_score"]["today"]["score"] == 100

    # Privacy check: no pillar values or deck token in logs
    logs_text = " ".join(rec.getMessage() for rec in caplog.records)
    for secret in ("clean", "alcohol", "sugar", DECK_TOKEN):
        assert secret not in logs_text


def test_distinct_workout_days_and_cascade_on_run_and_measured(dc):  # noqa: F811
    """Two runs on the same day count as 1 workout day (not 2); adding measured sleep cascades score."""
    now = now_utc()
    t = hs.habit_today("UTC", now)
    d1, d2 = t - timedelta(days=2), t - timedelta(days=1)
    # Two runs on d1 -> only 1 distinct workout day!
    for idx in (1, 2):
        r = dc.post(
            "/v1/runs",
            json=run_payload(
                f"dup-day-{idx}",
                start_utc=iso(datetime(d1.year, d1.month, d1.day, 10, idx * 10, tzinfo=timezone.utc)),
                zone_id="UTC",
                utc_offset_min=0,
                duration_s=1800,
                distance_m=5000,
            ),
            headers=auth(dc.token),
        )
        assert r.status_code in (200, 202)
    # Log clean day on d2 (only 1 distinct workout day in prior 6d -> NOT earned rest!)
    assert dc.post("/api/habits/log", json={"day": d2.isoformat(), "action": "clean_day"}, headers=auth(dc.hub)).status_code == 200
    # Upload strap sleep for d2 -> triggers cascade recompute
    assert dc.post("/v1/overlay/measured", json={
        "day": d2.isoformat(), "source": "strap", "computed_at": iso(now),
        "sleep_min": 450, "sleep_mid_min": 180, "coverage_pct": 99.0,
    }, headers=auth(dc.hub)).status_code == 200

    snap = dc.get("/api/habits/today", headers=auth(dc.hub)).json()
    y = snap["yesterday"]
    assert y["day"] == d2.isoformat()
    assert y["workouts_prior_6d"] == 1
    assert y["earned_rest_eligible"] is False
    assert y["score"] == 70 and y["band"] == "amber" and y["status"] == "final"


# ===========================================================================
# 3. Read-Only Replay on a COPY of live companion.db (NEVER mutate live DB!)
# ===========================================================================
@pytest.mark.skipif(not LIVE_COMPANION_DB.is_file(), reason="live companion.db not present")
def test_additive_migration_and_replay_on_copy_of_live_companion_db(tmp_path):
    copy_db = tmp_path / "companion_copy.db"
    # The backup call also takes what is still in the write-ahead log; a plain file copy does not.
    src, dst = sqlite3.connect(f"file:{LIVE_COMPANION_DB}?mode=ro", uri=True), sqlite3.connect(copy_db)
    src.backup(dst)
    src.close()
    dst.close()
    # Additive init must succeed cleanly on a copy of the live production DB without mutating daily_habits
    db.init(str(copy_db))
    with db.ro(str(copy_db)) as c:
        sql = c.execute("SELECT sql FROM sqlite_master WHERE type='table' AND name='daily_habits'").fetchone()[0]
        assert "('run','gym','health','telegram')" in sql  # untouched!
        u = c.execute("SELECT id, zone_id FROM users WHERE overlay_optin=1 LIMIT 1").fetchone()
        assert u is not None
        uid, zone_id = u["id"], u["zone_id"]
        now = datetime(2026, 12, 30, 1, 0, tzinfo=timezone.utc)
        snap = hs.build_snapshot_c(c, uid, now, history_days=30)
        assert snap is not None
        scored = [h for h in snap["history"] if h["score"] is not None]
        assert len(scored) >= 20
        assert all(0 <= h["score"] <= 100 for h in scored)
        assert all(h["band"] in ("green", "amber", "red") for h in scored)


# ===========================================================================
# 4. Canonical Shared Contract Fixture (07:00 SGT = day before in UTC)
# ===========================================================================
def test_generate_and_verify_shared_habit_sample(tmp_path, fakes):
    """Real server code writes tests/fixtures/shared_habit_sample.json (fixed clock 07:00 SGT, invented figures).
    Health Supreme, Cockpit bridge, and Stream Deck plug-in tests ALL validate against this exact file."""
    fixed_now = datetime(2030, 1, 4, 23, 0, tzinfo=timezone.utc)  # 2030-01-05 07:00 Asia/Singapore
    s = make_settings(tmp_path, overlay=True, overlay_allowlist=frozenset({f"telegram:{OWNER}"}),
                      deck_fitness=True, deck_token=DECK_TOKEN)
    app = create_app(s, httpx.Client(transport=httpx.MockTransport(fakes.handler)), run_worker=False)
    with TestClient(app) as c:
        tok = enrol(c)
        c.put("/v1/me/timezone", json={"zone_id": "Asia/Singapore"}, headers=auth(tok))
        c.put("/v1/overlay", json={}, headers=auth(tok))
        uid = sqlite3.connect(s.db_path).execute("SELECT id FROM users").fetchone()[0]
        object.__setattr__(app.state.svc.s, "deck_user", uid)
        t = hs.habit_today("Asia/Singapore", fixed_now)  # 2030-01-05
        assert t == date(2030, 1, 5)

        # Seed 14 invented days (2029-12-22 .. 2030-01-04) + today (2030-01-05)
        patterns = [
            # (alc, nut, sug, sleep_min, run_bool)
            ("none", "clean", "none", 445, True),
            ("few", "clean", "none", 435, True),
            ("none", "mixed", "little", 420, True),
            ("none", "clean", "none", 440, False),  # earned rest -> 100
            ("mod", "mixed", "little", 385, False),
            ("lot", "poor", "lot", 295, False),
            ("none", "clean", "none", 455, True),
            ("none", "clean", "none", 442, True),
            ("few", "mixed", "little", 410, True),
            ("none", "clean", "none", 438, False),  # earned rest -> 100
            ("none", "clean", "little", 430, True),
            ("few", "clean", "none", 448, True),
            ("none", "clean", "none", 450, True),
            ("few", "clean", "none", 444, True),    # yesterday (2030-01-04) -> 85 Green
        ]
        with db.tx(s.db_path) as con:
            for idx, (alc, nut, sug, slp, has_run) in enumerate(patterns):
                d = t - timedelta(days=len(patterns) - idx)
                ts = datetime(d.year, d.month, d.day, 12, 0, tzinfo=timezone.utc)
                hs.upsert_entry(con, uid, d, "alcohol", alc, ts, "health", f"smp-a-{idx}", ts)
                hs.upsert_entry(con, uid, d, "nutrition", nut, ts, "health", f"smp-n-{idx}", ts)
                hs.upsert_entry(con, uid, d, "sugar", sug, ts, "health", f"smp-s-{idx}", ts)
                con.execute(
                    "INSERT INTO overlay_measured (user_id, day, source, sleep_min, sleep_mid_min, steps, coverage_pct, night_at, steps_at) "
                    "VALUES (?,?,'strap',?,180,9200,99.0,?,?)",
                    (uid, d.isoformat(), slp, iso(ts), iso(ts)),
                )
                if has_run:
                    con.execute(
                        "INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, session_name, duration_s, distance_m, received_at, stale, real_upload) "
                        "VALUES (?,?,?,?,480,'Asia/Singapore','tempo','Tempo run',2820,10000,?,0,1)",
                        (uid, f"smp-r-{idx}", f"{d.isoformat()}T00:30:00Z", f"{d.isoformat()}T01:17:00Z", iso(ts)),
                    )
            # Today (2030-01-05): strap night already uploaded (7h 24m), morning tempo run done, 1-2 drinks + clean + 0 sugar -> 85 provisional
            con.execute(
                "INSERT INTO overlay_measured (user_id, day, source, sleep_min, sleep_mid_min, steps, coverage_pct, night_at, steps_at) "
                "VALUES (?,'2030-01-05','strap',444,185,11200,99.0,?,?)",
                (uid, iso(fixed_now), iso(fixed_now)),
            )
            con.execute(
                "INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, session_name, duration_s, distance_m, received_at, stale, real_upload) "
                "VALUES (?,'smp-r-today','2030-01-04T22:00:00Z','2030-01-04T22:47:00Z',480,'Asia/Singapore','tempo','Tempo run',2820,10000,?,0,1)",
                (uid, iso(fixed_now)),
            )
            hs.upsert_entry(con, uid, t, "alcohol", "few", fixed_now, "deck", "smp-today-a", fixed_now)
            hs.upsert_entry(con, uid, t, "nutrition", "clean", fixed_now, "health", "smp-today-n", fixed_now)
            hs.upsert_entry(con, uid, t, "sugar", "none", fixed_now, "health", "smp-today-s", fixed_now)
            hs.recompute_from(con, uid, t - timedelta(days=14), fixed_now, "Asia/Singapore")

        overlay_habit_score = hs.read_snapshot(s.db_path, uid, fixed_now, history_days=30)
        deck_habits = hs.read_deck_habits(s.db_path, uid, fixed_now)
        deck_fitness = df.read_fitness(s.db_path, uid, now=fixed_now, enabled=True)
        deck_trend = df.read_trend(s.db_path, uid, "habit_score", now=fixed_now, enabled=True)

        assert overlay_habit_score is not None and deck_habits is not None
        assert overlay_habit_score["today_day"] == "2030-01-05"
        assert overlay_habit_score["today"]["score"] == 85
        assert overlay_habit_score["today"]["band"] == "green"
        assert overlay_habit_score["today"]["status"] == "provisional"
        assert overlay_habit_score["yesterday"]["score"] == 85
        assert overlay_habit_score["yesterday"]["status"] == "final"
        assert deck_fitness["metrics"]["habit_score"]["value"] == 85
        assert deck_fitness["metrics"]["habit_score"]["colour"] == "green"
        assert len(deck_trend["points"]) == 15 and deck_trend["points"][-1] == ["2030-01-05", 85]   # 14 final days and today so far
        assert deck_trend["live_day"] == "2030-01-05"
        assert [deck_trend[k] for k in ("avg_7d", "avg_30d")] == [overlay_habit_score[k] for k in ("avg_7d", "avg_30d")]

        sample = {
            "meta": {
                "clock_utc": "2030-01-04T23:00:00Z",
                "zone_id": "Asia/Singapore",
                "local_time": "2030-01-05T07:00:00+08:00",
                "note": "Generated by companion-server real code with invented figures; shared by Health Supreme, Cockpit bridge, and Stream Deck plug-in tests.",
            },
            "overlay_habit_score": overlay_habit_score,
            "deck_habits": deck_habits,
            "deck_fitness_habit_score": deck_fitness["metrics"]["habit_score"],
            "deck_trend_habit_score": deck_trend,
        }
        if os.environ.get("WRITE_SHARED_HABIT_SAMPLE") == "1":   # writes only: never counts as a pass
            FIXTURE_PATH.write_text(json.dumps(sample, indent=2) + "\n")
            pytest.skip("sample written; run again without the switch")
        assert json.loads(FIXTURE_PATH.read_text()) == sample
