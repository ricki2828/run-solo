"""The whole week for the Run app: every sport on the server's one strain scale. Synthetic values.
The runner runs Mon easy, Tue tempo, Thu easy, Fri long. The week under test starts Monday 2026-11-23."""
from datetime import timedelta

from companion import db
from companion.coach_week import CoachWeek
from companion.timeutil import iso
from conftest import auth
from test_coach_week import HOCKEY_SAT, HOCKEY_WED, MON, THU, TUE, add_run, at, clock, fixed, ready, wk  # noqa: F401
from test_overlay import frozen_clock, q  # noqa: F401  (fixture)
from test_overlay_sports import off, sc  # noqa: F401  (fixtures)


def session(c, day, kind="gym", hours=1.0, op=None, owner="gym", strain=5.0):
    start = at(day, 18)
    with db.tx(c.svc.s.db_path) as con:
        con.execute("INSERT INTO overlay_activities (user_id, op_id, start_utc, end_utc, kind, source, strain, estimated, created_at, "
                    "owner_app) VALUES (?,?,?,?,?,?,?,1,'t',?)",
                    (c.uid, op or f"{kind}-{day}", iso(start), iso(start + timedelta(hours=hours)), kind, "gym" if owner == "gym" else "manual", strain, owner))


def week(c, now):
    with db.ro(c.svc.s.db_path) as con:
        return c.svc.coach_week.training(con, c.uid, now)


def by_day(w, state=None):
    return [(x["date"][-2:], x["kind"], x["state"]) for x in w["sessions"] if state in (None, x["state"])]


def ask(c, token=None):
    return c.get("/v1/overlay/training-week", headers=auth(token or c.token))


def test_switched_off_there_is_no_such_page(off, monkeypatch):   # noqa: F811
    c = ready(off, monkeypatch)
    assert week(c, at(MON)) is None and ask(c).status_code == 404


def test_only_run_gets_it_and_it_is_not_in_the_reply_apps_keep_on_the_phone(wk):   # noqa: F811
    r = ask(wk)
    assert r.status_code == 200 and r.headers["cache-control"] == "no-store" and r.json()["v"] == 1
    assert ask(wk, wk.gym).status_code == 404 and ask(wk, wk.hub).status_code == 404
    session(wk, MON)
    for app in ("run", "gym", "health"):
        assert "training_week" not in wk.svc.overlay.get(wk.uid, at(TUE), app)


def test_reading_it_stores_nothing(wk):   # noqa: F811
    fixed(wk, HOCKEY_SAT)
    before = q(wk, "SELECT * FROM overlay_coach_weeks ORDER BY monday")
    week(wk, at(TUE))
    assert q(wk, "SELECT * FROM overlay_coach_weeks ORDER BY monday") == before


def test_a_runner_without_runs_gets_an_answer(sc, monkeypatch):   # noqa: F811
    with db.tx(sc.svc.s.db_path) as con:
        con.execute("UPDATE users SET zone_id='UTC' WHERE id=?", (sc.uid,))
        con.execute("DELETE FROM runs")
    w = week(sc, at(MON))
    assert w["usual"] is None and all(x["strain"] is None for x in w["sessions"])


def test_a_plan_in_the_app_shows_its_own_days_without_a_figure(wk):   # noqa: F811
    with db.tx(wk.svc.s.db_path) as con:
        con.execute("UPDATE runs SET plan_next_type='quality', plan_next_day=?, plan_next_week=1 WHERE run_id=?",
                    (TUE.isoformat(), f"r-{MON - timedelta(days=3)}"))
        for day, state in ((TUE, "planned"), (THU, "skipped")):
            con.execute("INSERT INTO week_slots (user_id, slot_id, week_monday, date, kind, title, state, source, updated_at, owner_app) "
                        "VALUES (?,?,?,?,'run','Tempo',?,'app_plan','t','run')", (wk.uid, f"run:{day}", MON.isoformat(), day.isoformat(), state))
    planned = [x for x in week(wk, at(MON))["sessions"] if x["state"] == "planned"]
    assert [(x["date"], x["strain"], x["minutes"]) for x in planned] == [(TUE.isoformat(), None, None)]


def test_the_apps_plan_stays_after_a_skipped_day(wk):   # noqa: F811
    """No run names a coming day, so the coach's own week would step in: the plan's days are the ones shown."""
    with db.tx(wk.svc.s.db_path) as con:
        for day, state, size in ((TUE, "skipped", "30 min"), (MON + timedelta(days=5), "planned", "45 min"), (MON + timedelta(days=6), "planned", "4 reps")):
            con.execute("INSERT INTO week_slots (user_id, slot_id, week_monday, date, kind, title, size, state, source, updated_at, owner_app) "
                        "VALUES (?,?,?,?,'run','Run',?,?,'app_plan','t','run')", (wk.uid, f"run:{day}", MON.isoformat(), day.isoformat(), size, state))
    planned = [x for x in week(wk, at(THU))["sessions"] if x["state"] == "planned"]
    assert [(x["date"][-2:], x["minutes"], x["strain"]) for x in planned] == [("28", 45, 6.0), ("29", None, None)]


def test_no_move_is_named_in_a_week_the_app_plans(wk):   # noqa: F811
    """After a skipped day no run names a coming day: the coach's own week, with its moves, must not come through."""
    fixed(wk, HOCKEY_WED)

    def moves():
        with db.ro(wk.svc.s.db_path) as con:
            v = wk.svc.coach_week.view(con, wk.uid, at(MON)) or {"weeks": []}
        return {w["monday"]: [d["date"] for d in w["days"] if d["from"] or d["why"]] for w in v["weeks"]}
    before = moves()
    assert before[MON.isoformat()]
    with db.tx(wk.svc.s.db_path) as con:
        con.execute("INSERT INTO week_slots (user_id, slot_id, week_monday, date, kind, title, size, state, source, updated_at, owner_app) "
                    "VALUES (?,'run:x',?,?,'run','Run','30 min','skipped','app_plan','t','run')", (wk.uid, MON.isoformat(), MON.isoformat()))
    before.pop(MON.isoformat())
    assert moves() == before   # only the planned week is left out


def test_the_usual_week_waits_for_the_app_that_began_last(wk):   # noqa: F811
    for n in range(1, 5):
        session(wk, MON - timedelta(days=7 * n), kind="hockey", owner="health")
    assert week(wk, at(TUE))["usual_weeks"] == 4
    session(wk, MON - timedelta(days=14))   # Gym began two weeks ago
    assert week(wk, at(TUE))["usual_weeks"] == 2 and week(wk, at(TUE))["usual"] is None


def test_done_and_planned_of_every_sport(wk):   # noqa: F811
    add_run(wk, MON)
    session(wk, MON)
    fixed(wk, HOCKEY_SAT)
    w = week(wk, at(TUE, 5))
    assert sorted(by_day(w, "done")) == [("23", "gym", "done"), ("23", "run", "done")]
    planned = by_day(w, "planned")
    assert ("28", "hockey", "planned") in planned and ("24", "run", "planned") in planned
    assert not [p for p in planned if p[0] == "23"]   # a day that is over, or run already, plans nothing


def test_a_run_done_today_is_not_planned_too(wk):   # noqa: F811
    add_run(wk, TUE, "tempo", 8000, hour=5)
    assert [x for x in by_day(week(wk, at(TUE, 9))) if x[:2] == ("24", "run")] == [("24", "run", "done")]


def test_a_planned_run_takes_its_time_from_recent_runs(wk):   # noqa: F811
    run = next(x for x in week(wk, at(MON, 5))["sessions"] if x["kind"] == "run" and x["state"] == "planned" and x["type"] == "easy")
    with db.ro(wk.svc.s.db_path) as con:
        km = next(s.distance_m for s in wk.svc.coach_week._build(con, wk.uid, at(MON, 5), force=True)[2] if s.day == MON) / 1000
    assert run["date"] == MON.isoformat()
    assert run["minutes"] == round(km * 340 / 60)          # the recent runs were all at 340 s/km
    assert run["strain"] == round(km * 340 / 3600 * 8, 1)  # 8 an hour


def test_without_recent_runs_a_planned_run_has_no_load():
    assert CoachWeek._pace([{"duration_s": 1800, "distance_m": 5000}] * 2) is None
    assert CoachWeek._pace([{"duration_s": 1800, "distance_m": 5000}] * 3) == 360
    assert CoachWeek._pace([{"duration_s": 60, "distance_m": 200}] * 5) is None


def test_nobody_knows_how_long_a_fixed_day_takes(wk):   # noqa: F811
    fixed(wk, HOCKEY_SAT)
    h = next(x for x in week(wk, at(MON))["sessions"] if x["kind"] == "hockey")
    assert h["strain"] is None and h["minutes"] is None


def test_usual_with_runs_alone_is_four_weeks(wk):   # noqa: F811
    w = week(wk, at(MON))
    assert w["usual_weeks"] == 4 and w["usual"] > 0


def test_weeks_from_before_the_other_apps_do_not_count_as_usual(wk):   # noqa: F811
    session(wk, MON - timedelta(days=10))   # the Friday of the week before last: only last week is whole
    w = week(wk, at(MON))
    assert w["usual"] is None and w["usual_weeks"] == 1 and w["usual_needs"] == 3


def test_usual_adds_every_sport(wk):   # noqa: F811
    runs = week(wk, at(MON))["usual"]
    for k in range(1, 5):
        session(wk, MON - timedelta(days=7 * k))
    assert week(wk, at(MON))["usual"] == round(runs + 5.0, 1)


def test_a_deleted_session_is_gone(wk):   # noqa: F811
    session(wk, MON)
    wk.svc.overlay.delete_activity(wk.uid, f"gym-{MON}", at(MON, 20), app="gym")
    assert ("23", "gym", "done") not in by_day(week(wk, at(MON, 21)))
