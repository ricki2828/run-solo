"""Rules of the habit score that a wrong program could break with the main tests still green (from the review)."""
from __future__ import annotations

import logging
from datetime import date, datetime, timedelta, timezone

import pytest

from companion import db, habit_score as hs
from companion.timeutil import iso
from conftest import auth, run_payload
from test_overlay import frozen_clock, now_utc  # noqa: F401
from tests.test_deck_fitness import dc, deck_auth, oc  # noqa: F401


def send(dc, *edits):
    r = dc.post("/v1/overlay/habits/v2", json={"edits": list(edits)}, headers=auth(dc.hub))
    assert r.status_code == 200, r.text
    return r.json()


def edit(op, day, pillar, value, at):
    return {"op_id": f"rule-{op}", "day": day.isoformat(), "pillar": pillar, "value": value, "edited_at": iso(at)}


def stored(dc, day):
    with db.ro(dc.svc.s.db_path) as c:
        r = c.execute("SELECT score, status FROM habit_score_daily WHERE user_id=? AND day=?", (dc.uid, day.isoformat())).fetchone()
    return None if r is None else (r["score"], r["status"])


def add_run(dc, name, day, hour=10):
    r = dc.post("/v1/runs", headers=auth(dc.token), json=run_payload(
        name, start_utc=iso(datetime(day.year, day.month, day.day, hour, tzinfo=timezone.utc)),
        zone_id="UTC", utc_offset_min=0, duration_s=1800, distance_m=5000))
    assert r.status_code in (200, 202), r.text


def test_an_older_press_that_arrives_late_never_wins(dc):  # noqa: F811
    now, day = now_utc(), hs.habit_today("UTC", now_utc())
    a = edit("late-0001", day, "alcohol", "mod", now - timedelta(minutes=9))
    b = edit("late-0002", day, "alcohol", "none", now - timedelta(minutes=5))
    value = lambda out: out["habit_score"]["today"]["pillars"]["alcohol"]["value"]  # noqa: E731
    assert value(send(dc, a)) == "mod"
    assert value(send(dc, b)) == "none"
    assert value(send(dc, a)) == "none", "the same press again, after a newer one"
    out = send(dc, edit("late-0003", day, "alcohol", "lot", now - timedelta(minutes=7)))
    assert out["results"][0]["status"] == "stale" and value(out) == "none"
    with db.ro(dc.svc.s.db_path) as c:
        assert c.execute("SELECT value FROM daily_habits WHERE user_id=? AND day=? AND row='alcohol'", (dc.uid, day.isoformat())).fetchone()["value"] == "none"


def night(dc, day, minutes, at, coverage=99.0, mid=180):
    r = dc.post("/v1/overlay/measured", headers=auth(dc.hub), json={
        "day": day.isoformat(), "source": "strap", "computed_at": iso(at), "sleep_min": minutes, "sleep_mid_min": mid, "coverage_pct": coverage})
    assert r.status_code == 200, r.text


def test_exercise_goes_back_to_automatic_and_a_sleep_tap_never_beats_the_night(dc):  # noqa: F811
    now = now_utc()
    day = hs.habit_today("UTC", now) - timedelta(days=1)
    night(dc, day, 450, now - timedelta(minutes=9))
    add_run(dc, "auto-run", day)
    five = [edit(f"auto-{p}", day, p, v, now - timedelta(minutes=8)) for p, v in (("alcohol", "none"), ("nutrition", "clean"), ("sugar", "none"))]
    assert send(dc, *five)["habit_score"]["yesterday"]["score"] == 100
    y = send(dc, edit("over-slp", day, "sleep_night", "poor", now - timedelta(minutes=7)),
             edit("over-exe", day, "exercise", "none", now - timedelta(minutes=7)))["habit_score"]["yesterday"]
    s = y["pillars"]["sleep_night"]
    assert (s["mode"], s["value"], s["can_set"], s["points"], s["source"], s["edited_at"]) == ("auto", None, False, 28.0, "strap", None)
    assert y["pillars"]["exercise"]["mode"] == "override"
    assert y["score"] == stored(dc, day)[0] == 70   # only the exercise is gone
    night(dc, day, 90, now - timedelta(minutes=6))
    assert stored(dc, day)[0] == 42, "a new night counts by itself"
    y = send(dc, edit("back-exe", day, "exercise", None, now - timedelta(minutes=5)))["habit_score"]["yesterday"]
    assert (y["pillars"]["exercise"]["mode"], y["score"]) == ("auto", 72)


@pytest.mark.parametrize("sleep_min, coverage, tap, points", [
    (90, 99, "great", 0.0),        # a very short night is a real zero, whatever he taps
    (450, 99, "poor", 28.0),
    (450, 60, "poor", 28.0),       # 60% is enough
    (450, 59.9, "okay", 17.0),     # too little of the night was measured: his answer
    (450, None, "okay", 17.0),
    (None, 99, "great", 28.0),
    (None, None, "poor", 0.0),
    (450, 59.9, None, None),       # neither: left out, not zero
    (None, None, None, None),
])
def test_the_measured_night_wins_and_the_tap_only_fills_a_gap(sleep_min, coverage, tap, points):
    r = hs.score_day(hs.DayInput(nutrition="clean", sugar="none", alcohol="none", exercise="workout",
                                 sleep_min=sleep_min, sleep_cov=coverage, sleep_manual=tap))
    assert r.parts["sleep"] == points
    assert (r.score, r.status) == ((100, "incomplete") if points is None else (hs.math.floor(72 + points + 0.5), "final"))


def test_the_same_hours_give_the_same_points_whatever_the_bedtime(dc):  # noqa: F811
    now = now_utc()
    t = hs.habit_today("UTC", now)
    for k in range(1, 9):
        night(dc, t - timedelta(days=k), 390, now - timedelta(minutes=9), mid=180 if k > 1 else 420)   # the last one four hours later
    with db.ro(dc.svc.s.db_path) as c:
        got = [d.pillars["sleep_night"] for d in hs.compute_days_window(c, dc.uid, "UTC", t - timedelta(days=8), t - timedelta(days=1), now)]
    assert got[-1]["auto_mid_dev_min"] == 240
    assert {(p["points"], p["detail"]) for p in got} == {(22.9, "6h30 · strap auto")}


def test_a_tap_fills_a_gap_until_the_night_arrives_and_again_when_it_is_removed(dc):  # noqa: F811
    now = now_utc()
    day = hs.habit_today("UTC", now) - timedelta(days=1)
    add_run(dc, "gap-run", day)
    y = send(dc, *[edit(f"gap-{p}", day, p, v, now - timedelta(minutes=8)) for p, v in
                   (("alcohol", "none"), ("nutrition", "clean"), ("sugar", "none"), ("sleep_night", "okay"))])["habit_score"]["yesterday"]
    s = y["pillars"]["sleep_night"]
    assert (s["mode"], s["value"], s["can_set"], s["points"], s["auto_sleep_min"]) == ("manual", "okay", True, 17.0, None)
    assert stored(dc, day) == (89, "final")
    night(dc, day, 450, now - timedelta(minutes=7), coverage=40.0)
    assert stored(dc, day) == (89, "final"), "half a night is not a night"
    night(dc, day, 450, now - timedelta(minutes=6))
    assert stored(dc, day) == (100, "final"), "the stored score follows the late night without anyone reading"
    with db.tx(dc.svc.s.db_path) as c:
        assert c.execute("SELECT value FROM habit_entries WHERE user_id=? AND day=? AND pillar='sleep_night'",
                         (dc.uid, day.isoformat())).fetchone()["value"] == "okay", "what he said is kept"
        c.execute("DELETE FROM overlay_measured WHERE user_id=?", (dc.uid,))
        hs.recompute_from(c, dc.uid, day, now, "UTC")
    assert stored(dc, day) == (89, "final")


def test_the_rest_of_the_day_is_rescaled_not_given_for_free():
    base = dict(nutrition="poor", sugar="none", alcohol="none", sleep_min=450, sleep_cov=99,
                distinct_workout_days_6d=3, neutral_rest_days_6d=0, consecutive_rest_days=0)
    rest = hs.score_day(hs.DayInput(exercise="rest", **base))
    assert rest.used_neutral_rest and rest.score == 66   # (28 + 0 + 18) of 70, not 76
    assert hs.score_day(hs.DayInput(exercise="active", **base)).score >= rest.score


def seq(dc, plan):
    """Days before today, oldest first: W a run, R a rest day. All else perfect. Returns which rests were neutral."""
    now = now_utc()
    t = hs.habit_today("UTC", now)
    days = [t - timedelta(days=len(plan) - i) for i in range(len(plan))]
    with db.tx(dc.svc.s.db_path) as c:
        for i, (d, k) in enumerate(zip(days, plan)):
            for p, v in (("alcohol", "none"), ("nutrition", "clean"), ("sugar", "none"), ("sleep_night", "great"),
                         ("exercise", "workout" if k == "W" else "rest")):
                hs.upsert_entry(c, dc.uid, d, p, v, now, "health", f"seq-{i}-{p}", now)
        hs.recompute_from(c, dc.uid, days[0], now, "UTC")
        rows = {r["day"]: r["used_neutral_rest"] for r in c.execute("SELECT day, used_neutral_rest FROM habit_score_daily WHERE user_id=?", (dc.uid,))}
    return "".join("n" if rows[d.isoformat()] else ("w" if k == "W" else "r") for d, k in zip(days, plan))


@pytest.mark.parametrize("plan, want", [
    ("WWWRWRWR", "wwwnwnwr"),        # two in seven days, also when a workout lies between
    ("WWWRRR", "wwwnnr"),
    ("WWWRRWWWR", "wwwnnwwwr"),      # the first is 5 days back, still inside
    ("WWWRRWWWWWR", "wwwnnwwwwwn"),  # both are 6 or more days back: one is free again
    ("WWWWRWWWR", "wwwwnwwwn"),
    ("WWRR", "wwrr"),                # two workouts do not earn one
])
def test_neutral_rest_counts_over_seven_days(dc, plan, want):  # noqa: F811
    assert seq(dc, plan) == want


def test_a_workout_seven_days_back_no_longer_earns_a_rest(dc):  # noqa: F811
    assert seq(dc, "WWWRRRRR")[:5] == "wwwnn"
    # day 9 looks back over days 3 to 8
    assert hs.score_day(hs.DayInput(nutrition="clean", sugar="none", alcohol="none", sleep_min=450, sleep_cov=99,
                                    exercise="rest", distinct_workout_days_6d=2)).used_neutral_rest is False


def test_only_today_and_three_days_back_can_be_changed(dc):  # noqa: F811
    now = now_utc()
    t = hs.habit_today("UTC", now)
    for back, ok in ((0, True), (3, True), (4, False), (-1, False)):
        d = t - timedelta(days=back)
        for path, body, who in (
            ("/v1/overlay/habits/v2", {"edits": [edit(f"win-a{back}".replace("--", "-p"), d, "sugar", "lot", now)]}, auth(dc.hub)),
            ("/internal/deck/habits", {"day": d.isoformat(), "pillar": "alcohol", "value": "lot", "op_id": f"win-deck-{back + 9}"}, deck_auth()),
        ):
            r = dc.post(path, json=body, headers=who)
            assert r.status_code == 200 and r.json()["results"][0]["status"] == ("applied" if ok else "rejected"), (path, back)
        with db.ro(dc.svc.s.db_path) as c:
            n = c.execute("SELECT COUNT(*) FROM habit_entries WHERE user_id=? AND day=?", (dc.uid, d.isoformat())).fetchone()[0]
        assert n == (2 if ok else 0)


def test_a_late_run_changes_the_stored_score_of_later_days_without_anyone_reading(dc):  # noqa: F811
    now = now_utc()
    t = hs.habit_today("UTC", now)
    rest = t - timedelta(days=1)
    for i in (3, 4):
        add_run(dc, f"casc-{i}", t - timedelta(days=i))
    send(dc, *[edit(f"casc-{p}", rest, p, v, now - timedelta(minutes=5)) for p, v in
               (("alcohol", "none"), ("nutrition", "clean"), ("sugar", "none"), ("sleep_night", "great"), ("exercise", "rest"))])
    assert stored(dc, rest) == (70, "final")
    add_run(dc, "casc-2", t - timedelta(days=2))   # the third workout: the rest is earned after all
    assert stored(dc, rest) == (100, "final")


def test_no_health_value_reaches_the_log_on_any_route(dc, caplog):  # noqa: F811
    caplog.set_level(logging.DEBUG)
    now = now_utc()
    y = hs.habit_today("UTC", now) - timedelta(days=1)
    dc.post("/v1/overlay/measured", headers=auth(dc.hub), json={"day": y.isoformat(), "source": "strap", "computed_at": iso(now),
                                                                "sleep_min": 387, "sleep_mid_min": 193, "coverage_pct": 97.0})
    got = send(dc, *[edit(f"log-{p}", y, p, v, now) for p, v in (("alcohol", "few"), ("nutrition", "mixed"), ("sugar", "little"), ("exercise", "workout"))])
    send(dc, edit("log-reject", y - timedelta(days=30), "alcohol", "lot", now), edit("log-reject2", y, "sugar", "mixed", now))
    dc.post("/internal/deck/habits", json={"day": y.isoformat(), "pillar": "alcohol", "value": "clean"}, headers=deck_auth())
    dc.get("/internal/deck/habits", headers=deck_auth())
    dc.get("/api/habits/history", headers=auth(dc.hub))
    score = got["habit_score"]["yesterday"]["score"]
    ours = [r for r in caplog.records if r.name.startswith("companion") or "habit" in r.pathname or "overlay" in r.pathname]
    assert ours, "nothing was logged, so this test proves nothing"
    for r in ours:
        text = f" {r.getMessage()} {r.args!r} "
        for word in ("387", "193", f"={score} ", f"score={score}", "score", "alcohol", "nutrition", "sugar", "mixed", "little", "workout"):
            assert word not in text, r.getMessage()


# ---- faults found by the cross-engine review ------------------------------------------------------------------------
def test_a_day_scores_the_same_whatever_window_is_asked_for(dc):  # noqa: F811
    work = {0, 1, 2, 4, 7, 10, 11, 13, 14, 15, 18, 21, 22, 24, 25, 27, 29, 30, 34}
    seq(dc, "".join("W" if i in work else "R" for i in range(36)))
    now = now_utc()
    t = hs.habit_today("UTC", now)
    with db.ro(dc.svc.s.db_path) as c:
        runs = [{d.day: d.result.score for d in hs.compute_days_window(c, dc.uid, "UTC", t - timedelta(days=n), t, now)} for n in (36, 20, 10, 1)]
    for short in runs[1:]:
        assert all(runs[0][d] == s for d, s in short.items())
    assert runs[0][t - timedelta(days=1)] == 70


def test_a_long_op_id_still_clears_every_habit(dc):  # noqa: F811
    op, t = "x" * 64, hs.habit_today("UTC", now_utc())
    out = dc.post("/internal/deck/habits", json={"day": t.isoformat(), "action": "clean_day", "op_id": op}, headers=deck_auth()).json()
    p = out["habits"]["today"]["pillars"]
    assert [p[k]["value"] for k in ("alcohol", "nutrition", "sugar")] == ["none", "clean", "none"]
    assert len({r["op_id"] for r in out["results"]}) == 3


def test_a_run_at_one_in_the_morning_counts_for_the_evening_before(dc):  # noqa: F811
    t = hs.habit_today("UTC", now_utc())
    add_run(dc, "night-run", t - timedelta(days=1), hour=1)
    add_run(dc, "morning-run", t - timedelta(days=4), hour=4)
    with db.ro(dc.svc.s.db_path) as c:
        got = hs._load_workouts(c, dc.uid, "UTC", t - timedelta(days=6), t)
    assert sorted(got) == [(t - timedelta(days=4)).isoformat(), (t - timedelta(days=2)).isoformat()]


def strain(dc, *items):
    now = now_utc()
    r = dc.post("/v1/overlay/vitals", headers=auth(dc.hub), json={"items": [
        {"day": d.isoformat(), "metric": "strain", "value": v, "computed_at": iso(now)} for d, v in items]})
    assert r.status_code == 200, r.text


def test_strain_for_two_far_apart_days_updates_both_and_removing_it_too(dc):  # noqa: F811
    now = now_utc()
    t = hs.habit_today("UTC", now)
    old, new = t - timedelta(days=30), t - timedelta(days=1)
    with db.tx(dc.svc.s.db_path) as c:
        for d in (old, new):
            for p, v in (("alcohol", "none"), ("nutrition", "clean"), ("sugar", "none"), ("sleep_night", "great")):
                hs.upsert_entry(c, dc.uid, d, p, v, now, "health", f"str-{d}-{p}", now)
        hs.recompute_from(c, dc.uid, old, now, "UTC")
    assert (stored(dc, old)[0], stored(dc, new)[0]) == (70, 70)
    strain(dc, (old, 15.0), (new, 15.0))
    assert (stored(dc, old)[0], stored(dc, new)[0]) == (100, 100)
    assert dc.request("DELETE", "/v1/overlay/vitals", headers=auth(dc.hub)).status_code == 200
    assert (stored(dc, old)[0], stored(dc, new)[0]) == (70, 70)


def test_the_averages_do_not_depend_on_how_much_history_is_asked_for(dc):  # noqa: F811
    seq(dc, "W" * 32)
    for days in (1, 14, 30, 60):
        got = dc.get(f"/api/habits/history?days={days}", headers=auth(dc.hub)).json()
        assert (got["avg_7d_n"], got["avg_30d_n"], got["avg_30d"], got["green_streak"]) == (7, 30, 100, 32), days


def test_an_earned_rest_is_left_out_of_both_counts():
    r = hs.score_day(hs.DayInput(nutrition="clean", sugar="none", alcohol="none", sleep_min=450, sleep_cov=99,
                                 exercise="rest", distinct_workout_days_6d=3))
    assert (r.logged_pillars, r.total_pillars) == (4, 4)


def test_one_measured_night_answers_for_one_day_of_health_age():
    from companion import health_age as ha
    today = date(2030, 1, 10)
    rows = [{"day": f"2030-01-0{d}", "row": r} for d in range(3, 7) for r in ("food", "alcohol")]
    night = lambda d: {"day": f"2030-01-0{d}", "source": "strap", "sleep_min": 440, "coverage_pct": 99.0}  # noqa: E731
    assert "need_answers" in ha.gates({}, rows, [], today, [night(4), night(6)])
    assert "need_answers" not in ha.gates({}, rows, [], today, [night(4), night(5), night(6), night(7)])


def test_workouts_before_the_first_answer_count_the_same_in_the_store_and_on_the_screen(dc):  # noqa: F811
    now = now_utc()
    t = hs.habit_today("UTC", now)
    runs = {0, 1, 2, 4, 5, 6, 9, 10, 11, 13, 16, 17, 18, 20}   # days since the first run; the first answer is on day 3
    with db.tx(dc.svc.s.db_path) as c:
        for i in runs:
            at = datetime(t.year, t.month, t.day, 10, tzinfo=timezone.utc) - timedelta(days=24 - i)
            c.execute("INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, duration_s, distance_m, received_at, "
                      "stale, real_upload) VALUES (?,?,?,?,0,'UTC','easy',1800,5000,?,0,1)",
                      (dc.uid, f"first-{i}", iso(at), iso(at + timedelta(minutes=30)), iso(at)))
        for i in range(3, 24):
            for p, v in (("alcohol", "none"), ("nutrition", "clean"), ("sugar", "none"), ("sleep_night", "great"),
                         *((("exercise", "rest"),) if i not in runs else ())):
                hs.upsert_entry(c, dc.uid, t - timedelta(days=24 - i), p, v, now, "health", f"first-{i}-{p}", now)
        for lo in (90, 24, 2):
            win = {d.day: d.result.score for d in hs.compute_days_window(c, dc.uid, "UTC", t - timedelta(days=lo), t, now)}
            if lo == 90:
                whole = win
            assert {d: whole[d] for d in win if d in whole} == {d: s for d, s in win.items() if d in whole}, lo


def test_the_streak_stops_at_ninety_whatever_history_is_asked_for(dc):  # noqa: F811
    seq(dc, "W" * 100)
    for days in (30, 183):
        assert dc.get(f"/api/habits/history?days={days}", headers=auth(dc.hub)).json()["green_streak"] == 90


def test_last_nights_own_answer_counts_for_health_age(dc):  # noqa: F811
    from companion import health_age as ha
    now = now_utc().replace(hour=8, minute=0)   # before noon: only a complete day is worked out
    t = now.date()
    with db.tx(dc.svc.s.db_path) as c:
        c.execute("DELETE FROM devices WHERE user_id=? AND app='health'", (dc.uid,))
        c.execute("INSERT OR REPLACE INTO overlay_profile (user_id, birth_year, sex, vo2, vo2_method, vo2_as_of, updated_at) "
                  "VALUES (?,1980,'m',45.0,'cooper',?,?)", (dc.uid, (t - timedelta(days=5)).isoformat(), iso(now)))
        at = now - timedelta(days=2)
        c.execute("INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, duration_s, distance_m, received_at, "
                  "stale, real_upload) VALUES (?,'ha-1',?,?,0,'UTC','easy',1800,5000,?,0,1)", (dc.uid, iso(at), iso(at + timedelta(minutes=30)), iso(at)))
        for k in range(1, 5):
            for d, p, v in ((k, "nutrition", "clean"), (k, "alcohol", "none"), (k - 1, "sleep_night", "great")):
                hs.upsert_entry(c, dc.uid, t - timedelta(days=d), p, v, now, "health", f"ha-{k}-{p}", now)
        assert "need_answers" not in ha.tile(c, dc.uid, t)[1]
    res = ha.ensure_today(dc.svc.s.db_path, dc.uid, now)
    assert res is not None and res["why"] == []


def test_the_kept_scores_follow_a_run_that_comes_in_while_switched_off(dc):  # noqa: F811
    seq(dc, "RWRWRRR")
    t = hs.habit_today("UTC", now_utc())
    days = [t - timedelta(days=n) for n in (2, 1)]
    with db.tx(dc.svc.s.db_path) as c:
        for d in days:
            hs.upsert_entry(c, dc.uid, d, "exercise", None, now_utc() + timedelta(minutes=1), "health", f"auto-{d}", now_utc())
        hs.recompute_from(c, dc.uid, days[0], now_utc(), "UTC")
    before = [stored(dc, d) for d in days]
    assert dc.post("/v1/overlay/off", headers=auth(dc.token)).json()["status"] == "off"
    add_run(dc, "while-off", days[0])
    after = [stored(dc, d) for d in days]
    assert after[0][0] > before[0][0]
    assert dc.put("/v1/overlay", json={}, headers=auth(dc.token)).status_code == 200
    with db.tx(dc.svc.s.db_path) as c:
        hs.recompute_from(c, dc.uid, days[0], now_utc(), "UTC")
    assert [stored(dc, d) for d in days] == after


def test_a_run_while_off_makes_no_scores_where_none_are_kept(dc):  # noqa: F811
    seq(dc, "WW")
    assert dc.delete("/v1/overlay/data", headers=auth(dc.token)).status_code == 200
    day = hs.habit_today("UTC", now_utc()) - timedelta(days=1)
    add_run(dc, "after-delete", day)
    assert stored(dc, day) is None
