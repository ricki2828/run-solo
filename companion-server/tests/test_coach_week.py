"""The coach's week around other sports: stored as shown, undone, wiped, and never told to a model. Synthetic values.
The runner runs Mon easy, Tue tempo, Thu easy, Fri long. The week under test starts Monday 2026-11-23."""
import json
import pathlib
import re
from datetime import date, datetime, timedelta, timezone

import pytest

from companion import coach_week as cw
from companion import db
from companion import plan_around as pa
from companion.coach import tools
from companion.coach.ext import actions
from companion.timeutil import iso
from conftest import auth, enrol
from test_overlay import frozen_clock, q  # noqa: F401  (fixtures)
from test_overlay_sports import off, sc  # noqa: F401  (fixtures)

MON = date(2026, 11, 23)
TUE, THU, FRI, SAT, SUN = (MON + timedelta(days=k) for k in (1, 3, 4, 5, 6))
TYPES = {0: ("easy", 6000), 1: ("tempo", 8000), 3: ("easy", 6000), 4: ("long", 14000)}


def at(day, hour=8):
    return datetime(day.year, day.month, day.day, hour, tzinfo=timezone.utc)


def add_run(c, day, typ="easy", dist=6000, hour=6):
    start = at(day, hour)
    with db.tx(c.svc.s.db_path) as con:
        con.execute("INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, duration_s, distance_m, "
                    "pace_s_per_km, true_pace_s_per_km, received_at) VALUES (?,?,?,?,0,'UTC',?,?,?,340,340,'t')",
                    (c.uid, f"r-{day}", iso(start), iso(start + timedelta(hours=1)), typ, dist * 0.34, dist))


def ready(c, monkeypatch):
    with db.tx(c.svc.s.db_path) as con:
        con.execute("UPDATE users SET zone_id='UTC' WHERE id=?", (c.uid,))
    for w in range(1, 8):
        for wd, (typ, dist) in TYPES.items():
            add_run(c, MON - timedelta(days=7 * w - wd), typ, dist)
    clock(monkeypatch, at(MON - timedelta(days=1), 12))
    return c


def clock(monkeypatch, now):
    import companion.overlay as ov
    for m in (ov, cw):
        monkeypatch.setattr(m, "now_utc", lambda: now)


@pytest.fixture
def wk(sc, monkeypatch):   # noqa: F811
    return ready(sc, monkeypatch)


def fixed(c, *slots):
    body = {"slots": [{"slot_id": f"s{i}", "time": "18:00", "title": "Secret club", **s} for i, s in enumerate(slots)]}
    assert c.put("/v1/overlay/fixed-slots", json=body, headers=auth(c.hub)).status_code == 200


HOCKEY_WED, LEGS_MON = {"weekday": 2, "kind": "hockey"}, {"weekday": 0, "kind": "gym", "legs": True}
HOCKEY_SAT = {"weekday": 5, "kind": "hockey"}


def stored(c, monday=MON):
    rows = q(c, "SELECT week_json FROM overlay_coach_weeks WHERE monday=?", monday.isoformat())
    return pa.loads(rows[0]["week_json"]) if rows else None


def shown(c, now, monday=MON):
    c.svc.coach_week.refresh(c.uid, now)
    with db.ro(c.svc.s.db_path) as con:
        v = c.svc.coach_week.view(con, c.uid, now)
    return {d["date"]: d for w in (v or {"weeks": []})["weeks"] if w["monday"] == monday.isoformat() for d in w["days"]}


def row(days):
    return " ".join(d["type"][0] for _k, d in sorted(days.items()))


def next_of(c, now):
    s = c.svc.next_session(c.uid, now)["next_session"]
    return s["date"], s["type"]


def test_switched_off_nothing_is_read_stored_or_shown(off, monkeypatch):   # noqa: F811
    c = ready(off, monkeypatch)
    before = c.svc.next_session(c.uid, at(MON))["next_session"]
    with db.tx(c.svc.s.db_path) as con:    # rows left from when it was on
        con.execute("INSERT INTO overlay_fixed_slots (user_id, slot_id, weekday, time, title, updated_at, kind) VALUES (?,'fx-a',0,'18:00','x','t','hockey')", (c.uid,))
        con.execute("INSERT INTO overlay_coach_weeks (user_id, monday, week_json, updated_at) VALUES (?,?,?,'t')",
                    (c.uid, MON.isoformat(), pa.new_week([(MON, "long")]).dumps()))
    c.svc.coach_week.tick(at(MON))
    assert c.svc.next_session(c.uid, at(MON))["next_session"] == before and before["type"] == "easy"
    assert "coach_week" not in c.get("/v1/overlay", headers=auth(c.token)).json()
    assert c.post("/v1/overlay/coach-week/undo", json={"monday": MON.isoformat(), "type": "quality"}, headers=auth(c.token)).status_code == 404
    assert stored(c) is None    # forgotten once: it is not what the runner sees any more


def test_without_other_sports_the_week_is_the_old_one_and_nothing_is_stored(wk):
    assert next_of(wk, at(MON)) == (MON.isoformat(), "easy") and next_of(wk, at(TUE, 2)) == (TUE.isoformat(), "quality")
    assert shown(wk, at(MON)) == {} and q(wk, "SELECT * FROM overlay_coach_weeks") == []


def test_every_reader_shows_the_same_swapped_week(wk):
    fixed(wk, LEGS_MON, HOCKEY_WED)
    days = shown(wk, at(MON))
    assert row(days) == "q e e l"
    assert days[MON.isoformat()]["why"] == "Tuesday is the day after legs and the day before hockey."
    assert (days[MON.isoformat()]["from"], days[MON.isoformat()]["undo"]) == (TUE.isoformat(), ["quality"])
    assert next_of(wk, at(MON)) == (MON.isoformat(), "quality")
    over = wk.svc.overlay.get(wk.uid, at(MON))
    assert [s["title"] for s in over["week"]["slots"] if s["kind"] == "run"][1] == "Easy run"
    with db.ro(wk.svc.s.db_path) as con:
        user = dict(con.execute("SELECT * FROM users").fetchone())
        card = wk.svc._ci_week_facts(con, user, MON, at(MON))["days"]
        recap = wk.svc._recap_shape_line(con, wk.uid, "UTC", at(MON - timedelta(days=1), 18))
    assert [d["type"] == "easy" for d in card] == [False, True, False, True, False, False, False]
    assert recap.startswith("Next week: Mon tempo") and "Tue easy" in recap


def test_a_look_ahead_is_never_stored(wk):
    fixed(wk, LEGS_MON, HOCKEY_WED)
    before = q(wk, "SELECT * FROM overlay_coach_weeks ORDER BY monday")
    with db.ro(wk.svc.s.db_path) as con:
        wk.svc._recap_shape_line(con, wk.uid, "UTC", at(MON - timedelta(days=1), 18))
        wk.svc.coach_week.view(con, wk.uid, at(FRI))
    assert q(wk, "SELECT * FROM overlay_coach_weeks ORDER BY monday") == before


def test_what_was_shown_stays_when_the_sport_changes_later(wk, monkeypatch):
    fixed(wk, LEGS_MON, HOCKEY_WED)
    assert row(shown(wk, at(MON))) == "q e e l"
    add_run(wk, MON, "tempo", 8000, hour=9)
    days = shown(wk, at(TUE))
    clock(monkeypatch, at(TUE))
    fixed(wk)                                                                     # all fixed days removed on Tuesday
    after = shown(wk, at(TUE))
    assert row(days) == row(after) == "q e e l" and after[MON.isoformat()]["state"] == "done"


def test_a_second_read_writes_nothing(wk):
    fixed(wk, LEGS_MON, HOCKEY_WED)
    shown(wk, at(MON))
    before = q(wk, "SELECT * FROM overlay_coach_weeks ORDER BY monday")
    shown(wk, at(MON, 9))
    assert q(wk, "SELECT * FROM overlay_coach_weeks ORDER BY monday") == before and before


def test_undo_puts_the_run_back_and_it_stays(wk, monkeypatch):
    fixed(wk, LEGS_MON, HOCKEY_WED)
    clock(monkeypatch, at(MON))
    shown(wk, at(MON))
    undo = lambda typ: wk.post("/v1/overlay/coach-week/undo", json={"monday": MON.isoformat(), "type": typ}, headers=auth(wk.token)).json()   # noqa: E731
    assert undo("long") == {"status": "rejected", "reason": "nothing"}
    assert undo("quality") == {"status": "applied"}
    assert undo("quality") == {"status": "rejected", "reason": "nothing"}
    fixed(wk, LEGS_MON, HOCKEY_WED, HOCKEY_SAT)                                   # a new sport does not move it again
    days = shown(wk, at(MON, 10))
    assert days[TUE.isoformat()]["type"] == "quality" and days[TUE.isoformat()]["undo"] == []


def test_undo_is_too_late_once_its_day_is_over(wk, monkeypatch):
    fixed(wk, HOCKEY_SAT)                                                         # the long run moves from Friday to Thursday
    assert row(shown(wk, at(MON))) == "e q l e"
    add_run(wk, THU, "long", 14000)
    clock(monkeypatch, at(THU))
    r = wk.post("/v1/overlay/coach-week/undo", json={"monday": MON.isoformat(), "type": "long"}, headers=auth(wk.token))
    assert r.json() == {"status": "rejected", "reason": "over"}
    assert shown(wk, at(THU))[THU.isoformat()]["undo"] == []


@pytest.fixture
def tap(wk, monkeypatch):
    """The real Confirm button: tap(from, to, now, change) presses it on a waiting proposal and returns its state."""
    monkeypatch.setattr(actions, "_gate_ok", lambda *a, **k: True)
    monkeypatch.setattr(actions, "in_triage_window", lambda *a: False)
    monkeypatch.setattr(actions, "_ack", lambda *a: None)
    monkeypatch.setattr(actions, "_send_quiet", lambda *a, **k: None)

    def press(frm, to, now, change="move", shown=None):
        with db.tx(wk.svc.s.db_path) as con:
            pid = con.execute("INSERT INTO coach_proposals (user_id, change, from_day, to_day, label, created_at, shown_type) VALUES (?,?,?,?,'x',?,?)",
                              (wk.uid, change, frm.isoformat(), to.isoformat() if to else None, iso(now), shown)).lastrowid
            user = dict(con.execute("SELECT * FROM users").fetchone())
        inb = type("I", (), {"action": f"cx:{pid}:y", "ref": user["chat_ref"], "callback_id": "1", "message_id": 1})()
        actions._tap_proposal(wk.svc, type("Ch", (), {"send_text": None})(), inb, user, now)
        return q(wk, "SELECT state FROM coach_proposals WHERE id=?", pid)[0]["state"]
    return press


WED = date(2026, 11, 25)


def test_a_confirmed_move_wins_over_a_sport_added_later(wk, tap):
    fixed(wk, LEGS_MON)
    assert next_of(wk, at(MON)) == (MON.isoformat(), "quality")     # it moved there: Tuesday is the day after legs
    assert tap(MON, THU, at(MON)) == "confirmed"
    fixed(wk, LEGS_MON, HOCKEY_WED)
    assert stored(wk).at["quality"] == THU and shown(wk, at(TUE))[THU.isoformat()]["type"] == "quality"
    add_run(wk, TUE)
    assert next_of(wk, at(WED)) == (THU.isoformat(), "quality")


def test_a_move_confirmed_without_any_sport_survives_one_added_later(wk, tap):
    add_run(wk, MON)
    assert next_of(wk, at(TUE, 5)) == (TUE.isoformat(), "quality")
    assert tap(TUE, THU, at(TUE, 5)) == "confirmed"
    assert stored(wk).at["quality"] == THU and next_of(wk, at(TUE, 5)) == (THU.isoformat(), "quality")
    assert len(q(wk, "SELECT 1 FROM overlay_coach_weeks")) == 1      # the other weeks are simply the habit
    fixed(wk, HOCKEY_WED)
    assert stored(wk).at["quality"] == THU
    assert next_of(wk, at(TUE, 6)) == (THU.isoformat(), "quality") and shown(wk, at(TUE, 6))[THU.isoformat()]["type"] == "quality"


def test_a_run_made_easy_by_the_runner_stays_easy(wk, tap):
    fixed(wk, HOCKEY_SAT)
    add_run(wk, MON)
    assert tap(TUE, None, at(TUE, 5), "easier") == "confirmed"
    fixed(wk)
    assert shown(wk, at(TUE, 5))[TUE.isoformat()]["type"] == "easy" and next_of(wk, at(TUE, 5)) == (TUE.isoformat(), "easy")


def skip_today(c, monkeypatch, day, to):
    """The runner skips the run of `day`; the answers take it to `to`."""
    from companion import checkin_service as cs
    real = cs.ci.resolve
    monkeypatch.setattr(cs.ci, "resolve", lambda p, *a: cs.ci.Resolved(p.type, to, True, day, False, p) if p and p.day == day else real(p, *a))


@pytest.mark.parametrize("change, to", [("easier", None), ("move", SAT)])
def test_a_change_to_a_skipped_hard_run_never_touches_the_long_run(wk, tap, monkeypatch, change, to):
    with db.tx(wk.svc.s.db_path) as con:    # the habit: hard on Monday, long on Friday
        con.execute("UPDATE runs SET type=CASE WHEN type='tempo' THEN 'easy' WHEN strftime('%w', start_utc)='1' THEN 'tempo' ELSE type END")
    fixed(wk, HOCKEY_WED)
    assert next_of(wk, at(MON, 5)) == (MON.isoformat(), "quality")
    skip_today(wk, monkeypatch, MON, FRI)
    assert next_of(wk, at(MON, 6)) == (FRI.isoformat(), "quality")
    assert tap(FRI, to, at(MON, 6), change) == "confirmed"
    w = stored(wk)
    assert w.at.get("long") == FRI and w.at.get("quality") == to
    assert shown(wk, at(MON, 7))[FRI.isoformat()]["type"] == "long"
    add_run(wk, TUE)
    add_run(wk, THU)
    assert next_of(wk, at(FRI, 5)) == (FRI.isoformat(), "long")      # the confirmed change is not applied a second time, to this run


def shown_as(c, monkeypatch, day, to, typ):
    """An answer makes the run of `day` a run of `typ` on `to`."""
    from companion import checkin_service as cs
    real = cs.ci.resolve
    monkeypatch.setattr(cs.ci, "resolve", lambda p, *a: cs.ci.Resolved(typ, to, to != day, day, typ == "easy", p) if p and p.day == day else real(p, *a))


@pytest.mark.parametrize("sports, seen_on, to", [((), TUE, THU), ((HOCKEY_SAT,), SAT, SUN)])
def test_moving_a_run_shown_as_easy_moves_an_easy_run(wk, tap, monkeypatch, sports, seen_on, to):
    if sports:
        fixed(wk, *sports)
    add_run(wk, MON)
    shown_as(wk, monkeypatch, TUE, seen_on, "easy")
    assert next_of(wk, at(TUE, 5)) == (seen_on.isoformat(), "easy")
    assert tap(seen_on, to, at(TUE, 5), shown="easy") == "confirmed"
    w = stored(wk)
    assert w.days()[to].type == "easy" and "quality" not in w.at


def test_a_suggestion_about_another_kind_of_run_expires(wk, tap):
    add_run(wk, MON)
    assert next_of(wk, at(TUE, 5)) == (TUE.isoformat(), "quality")
    assert tap(TUE, THU, at(TUE, 5), shown="easy") == "expired"
    assert q(wk, "SELECT 1 FROM overlay_coach_weeks") == []
    assert tap(TUE, THU, at(TUE, 5), shown="quality") == "confirmed"


def test_switched_off_a_suggestion_is_confirmed_as_before(wk, tap):
    from dataclasses import replace
    add_run(wk, MON)
    wk.svc.coach_week.s = replace(wk.svc.s, coach_sports=False)
    assert tap(TUE, None, at(TUE, 5), "easier", shown="long") == "confirmed"      # what it was shown as counts only when on


def test_what_the_week_cannot_hold_is_not_confirmed(wk, tap):
    fixed(wk, HOCKEY_SAT)
    add_run(wk, MON)
    before = stored(wk)
    for to in (before.at["long"], MON + timedelta(days=9)):      # the long run's day, and another week
        assert tap(TUE, to, at(TUE, 5)) == "expired"
    assert stored(wk) == before and next_of(wk, at(TUE, 5)) == (TUE.isoformat(), "quality")


@pytest.mark.parametrize("who", ["hub", "gym"])
def test_unlinking_an_app_keeps_what_the_runner_chose(wk, tap, who):
    fixed(wk, LEGS_MON, HOCKEY_SAT)
    add_run(wk, MON)
    day = date.fromisoformat(next_of(wk, at(TUE, 5))[0])
    assert tap(day, WED, at(TUE, 5)) == "confirmed"
    typ = stored(wk).days()[WED].type
    assert wk.delete("/v1/overlay/app", headers=auth(getattr(wk, who))).status_code == 200
    left = stored(wk)
    assert left.days()[WED].type == typ and left.own and not left.moved and not left.lost
    assert "gym" not in left.dumps() and "hockey" not in left.dumps()


def test_a_confirm_that_does_not_say_legs_takes_it_from_the_fixed_day(wk):
    fixed(wk, {**LEGS_MON, "slot_id": "legs"})
    before = shown(wk, at(MON))
    assert before[TUE.isoformat()]["type"] == "easy"
    with db.tx(wk.svc.s.db_path) as con:
        con.execute("INSERT INTO overlay_activities (user_id, op_id, start_utc, end_utc, kind, source, strain, estimated, slot_id, created_at) "
                    "VALUES (?,'op-slot-9',?,?,'gym','slot_confirm',5,1,?,'t')",
                    (wk.uid, iso(at(MON, 18)), iso(at(MON, 19)), f"legs-{MON:%Y%m%d}"))
    assert shown(wk, at(MON, 20))[TUE.isoformat()]["type"] == "easy"


def test_a_confirmed_move_holds_with_the_switch_off(wk, tap):
    from dataclasses import replace
    add_run(wk, MON)
    assert tap(TUE, THU, at(TUE, 5)) == "confirmed"
    wk.svc.coach_week.s = replace(wk.svc.s, coach_sports=False)
    assert next_of(wk, at(TUE, 6)) == (THU.isoformat(), "quality")


def test_the_coach_is_told_when_the_week_cannot_hold_it(wk, tap):
    add_run(wk, MON)
    ctx = type("Ctx", (), {"svc": wk.svc, "user_id": wk.uid, "now": at(TUE, 5), "job_id": None})()
    with pytest.raises(ValueError, match="cannot hold"):
        actions.call("propose_plan_change", {"change": "move", "to_day": FRI.isoformat()}, ctx)
    assert q(wk, "SELECT 1 FROM coach_proposals") == []
    assert actions.call("propose_plan_change", {"change": "move", "to_day": THU.isoformat()}, ctx)["status"] == "awaiting_the_runners_confirmation"
    assert q(wk, "SELECT shown_type FROM coach_proposals") == [{"shown_type": "quality"}]
    assert q(wk, "SELECT 1 FROM overlay_coach_weeks") == []          # a suggestion stores nothing


def test_an_app_plan_leaves_only_what_the_runner_chose(wk, tap):
    fixed(wk, LEGS_MON, HOCKEY_SAT)
    assert tap(MON, WED, at(MON)) == "confirmed"
    assert "hockey" in stored(wk).dumps() or stored(wk, MON + timedelta(days=7)).moved
    with db.tx(wk.svc.s.db_path) as con:
        con.execute("UPDATE runs SET plan_next_type='quality', plan_next_day=?, plan_next_week=1 WHERE run_id=?",
                    (WED.isoformat(), f"r-{MON - timedelta(days=3)}"))
    wk.svc.coach_week.refresh(wk.uid, at(MON, 9))
    rows = q(wk, "SELECT week_json FROM overlay_coach_weeks")
    assert len(rows) == 1 and stored(wk).at["quality"] == WED and "hockey" not in rows[0]["week_json"]


def test_a_week_nobody_was_shown_is_forgotten(wk, monkeypatch):
    fixed(wk, LEGS_MON, HOCKEY_WED)
    assert stored(wk).moved or stored(wk).lost
    from dataclasses import replace
    wk.svc.coach_week.s = replace(wk.svc.s, coach_sports=False)
    wk.svc.coach_week._ticked = 0.0
    wk.svc.coach_week.tick(at(MON))
    assert stored(wk) is None


def test_sunday_evening_keeps_the_hard_run_of_monday(wk):
    with db.tx(wk.svc.s.db_path) as con:
        con.execute("UPDATE runs SET type=CASE WHEN type='tempo' THEN 'easy' WHEN strftime('%w', start_utc)='1' THEN 'tempo' ELSE type END")
    others = [pa.Other(MON + timedelta(days=2), "hockey", planned=True)]
    from companion import default_week as dw
    hist = [dict(r) for r in q(wk, "SELECT * FROM runs ORDER BY start_utc DESC")]
    sunday = at(MON - timedelta(days=1), 20)
    got = dw.build_week(hist, memory={}, zone_id="UTC", today=MON, now=sunday, others=others, weeks={})
    assert got[0].day == MON and got[0].type == "quality"


def test_an_answer_that_moves_a_hard_run_onto_a_hockey_day_makes_it_easy(wk, monkeypatch):
    from companion import checkins as ci
    planned = ci.Planned("quality", TUE, derived=True)
    res = ci.Resolved("quality", SAT, True, TUE, False, planned)
    around = {"others": [pa.Other(SAT, "hockey", planned=True)], "weeks": {}}
    ease = wk.svc.coach_week.ease_blocked
    assert (ease(res, around).type, ease(res, around).easier) == ("easy", True)
    assert ease(res, {}) is res and ease(ci.Resolved("quality", SAT, False, SAT, False, planned), around).type == "quality"


def test_the_next_session_uses_that_rule(wk, monkeypatch):
    from companion import checkin_service as cs
    fixed(wk, HOCKEY_SAT)
    real = cs.ci.resolve
    monkeypatch.setattr(cs.ci, "resolve", lambda p, *a: cs.ci.Resolved("quality", SAT, True, TUE, False, p) if p else real(p, *a))
    assert next_of(wk, at(MON)) == (SAT.isoformat(), "easy")
    fixed(wk)
    assert next_of(wk, at(MON)) == (SAT.isoformat(), "quality")


def test_a_fixed_day_that_did_not_happen_or_did(wk):
    fixed(wk, HOCKEY_SAT)
    others = lambda: [(o.day, o.kind, o.planned, o.done) for o in _others(wk)]   # noqa: E731
    assert (SAT, "hockey", True, False) in others()
    wk.put("/v1/overlay/slot-missed", json={"slot_id": f"fx-s0-{SAT:%Y%m%d}", "missed": True}, headers=auth(wk.hub))
    assert SAT not in [o[0] for o in others()]
    assert row(shown(wk, at(MON))) == "e q e l"


def _others(c, today=MON):
    with db.ro(c.svc.s.db_path) as con:
        return cw.other_sports(con, c.uid, "UTC", today)


def test_a_gym_session_on_a_fixed_gym_day_replaces_it(wk, monkeypatch):
    fixed(wk, LEGS_MON)
    clock(monkeypatch, at(MON, 20))
    start = at(MON, 18)
    wk.put("/v1/gym/session/gym-0001", json={"start": iso(start), "end": iso(start + timedelta(hours=1)), "legs": False}, headers=auth(wk.gym))
    assert MON not in [o.day for o in _others(wk)]                                # upper body: nothing to plan around that Monday
    assert MON + timedelta(days=7) in [o.day for o in _others(wk)]


def test_a_slot_without_a_kind_changes_nothing(wk):
    fixed(wk, {"weekday": 5}, {"weekday": 6, "hard": True})
    assert _others(wk) == [] and shown(wk, at(MON)) == {}


@pytest.mark.parametrize("bad", ["", "{}", "null", '{"v": 0}', '{"v": 1, "plain": [], "at": {}, "moved": {}, "lost": {}, "keep": [], "own": false}'])
def test_an_unreadable_stored_week_is_built_afresh(wk, bad):
    fixed(wk, LEGS_MON, HOCKEY_WED)
    with db.tx(wk.svc.s.db_path) as con:
        con.execute("UPDATE overlay_coach_weeks SET week_json=?", (bad,))
    assert next_of(wk, at(MON)) == (MON.isoformat(), "quality") and stored(wk).at["quality"] == MON


def test_a_replay_never_touches_the_stored_week(wk, monkeypatch):
    fixed(wk, LEGS_MON, HOCKEY_WED)
    with db.tx(wk.svc.s.db_path) as con:
        con.execute("DELETE FROM overlay_coach_weeks")
    monkeypatch.setattr(db, "origin_active", lambda: True)
    wk.svc.coach_week.refresh(wk.uid, at(MON))
    assert q(wk, "SELECT * FROM overlay_coach_weeks") == []


def test_a_plan_from_the_app_is_left_alone(wk):
    fixed(wk, LEGS_MON, HOCKEY_WED)
    with db.tx(wk.svc.s.db_path) as con:
        con.execute("DELETE FROM overlay_coach_weeks")
        con.execute("UPDATE runs SET plan_next_type='quality', plan_next_day=?, plan_next_week=1 WHERE run_id=?",
                    (TUE.isoformat(), f"r-{MON - timedelta(days=3)}"))
    assert next_of(wk, at(MON)) == (TUE.isoformat(), "quality") and shown(wk, at(MON)) == {}
    assert q(wk, "SELECT * FROM overlay_coach_weeks") == []


@pytest.mark.parametrize("who", ["hub", "gym"])
def test_unlinking_an_app_forgets_the_stored_reasons(wk, who):
    fixed(wk, LEGS_MON, HOCKEY_WED)
    assert stored(wk)
    assert wk.delete("/v1/overlay/app", headers=auth(getattr(wk, who))).status_code == 200
    assert q(wk, "SELECT * FROM overlay_coach_weeks") == []


def test_old_weeks_go(wk):
    fixed(wk, LEGS_MON, HOCKEY_WED)
    shown(wk, at(MON))
    shown(wk, at(MON + timedelta(days=7)))
    assert stored(wk) is None and stored(wk, MON + timedelta(days=7))
    with db.tx(wk.svc.s.db_path) as con:
        cw.CoachWeek.purge(con, at(MON + timedelta(days=40)))
    assert q(wk, "SELECT * FROM overlay_coach_weeks") == []


SPORT = ("hockey", "legs", "gym", "swim", "football", "secret club", "makes room")


def test_no_sport_reaches_what_a_model_reads(wk, caplog):
    fixed(wk, LEGS_MON, HOCKEY_WED, HOCKEY_SAT)
    assert "hockey" in json.dumps(shown(wk, at(MON)))                             # it is there to leak
    texts = [json.dumps(wk.svc.next_session(wk.uid, at(MON))), caplog.text]
    rt = tools.ReadTools(wk.svc, [], wk.uid, at(MON))
    texts += [json.dumps(f(), default=str) for f in (rt.get_runner, rt.get_recent_runs, rt.get_stats, rt.get_plan, rt.get_checkins)]
    assert '"quality"' in texts[5]                                                # the moved run itself is there
    with db.ro(wk.svc.s.db_path) as con:
        user = dict(con.execute("SELECT * FROM users").fetchone())
        spec = wk.svc.coach.briefing.spec_for(con, user, at(MON))
        texts += [repr(spec), json.dumps(wk.svc.coach.briefing.facts_for(con, user, spec, at(MON)), default=str)]
        _a, planned, _u, _t, res = wk.svc._ci_state(con, user, at(MON))
        texts += [repr(planned), repr(res), wk.svc._recap_shape_line(con, wk.uid, "UTC", at(MON)),
                  json.dumps(wk.svc._ci_week_facts(con, user, MON, at(MON)))]
    for text in texts:
        assert not [w for w in SPORT if w in text.lower()], text


def test_only_this_module_words_a_reason():
    """why_text names a sport. A new caller must decide first who reads it."""
    root = pathlib.Path(cw.__file__).parent
    users = {str(f.relative_to(root)) for f in root.rglob("*.py") if re.search(r"why_text|coach_week\.view|other_sports\(", f.read_text())}
    assert users == {"plan_around.py", "coach_week.py", "overlay.py"}


def test_only_the_run_app_gets_the_reasons(wk, monkeypatch):
    fixed(wk, LEGS_MON, HOCKEY_WED)
    clock(monkeypatch, at(MON))
    get = lambda tok: wk.get("/v1/overlay", headers=auth(tok)).json()   # noqa: E731
    assert [w["monday"] for w in get(wk.token)["coach_week"]["weeks"]] == [MON.isoformat(), (MON + timedelta(days=7)).isoformat()]
    assert "coach_week" not in get(wk.hub)


# ---------------------------------------------------------------- "The coach may see my other sports"
def plan(c, now):
    return tools.ReadTools(c.svc, [], c.uid, now).get_plan()


def allow(c, value=True):
    assert c.put("/v1/me/settings", json={"other_sports": value}, headers=auth(c.token)).status_code == 200


def optin(c):
    return q(c, "SELECT sports_optin FROM users")[0]["sports_optin"]


@pytest.fixture
def cl(wk, monkeypatch):
    """The coach is allowed for this runner, there are fixed days, and one swim with a heart rate was done on Sunday."""
    monkeypatch.setattr(wk.svc.coach, "gate", lambda c, uid: None)
    fixed(wk, LEGS_MON, HOCKEY_WED)
    start = at(MON - timedelta(days=1), 9)
    r = wk.post("/v1/overlay/activities", headers=auth(wk.hub), json={
        "op_id": "op-secret-1", "start": iso(start), "end": iso(start + timedelta(minutes=45)), "kind": "swim", "source": "manual",
        "estimated": False, "avg_hr": 151, "strain": 9.7, "hard": False})
    assert r.json() == {"status": "applied"}
    return wk


def test_claude_gets_other_sports_only_after_a_yes(cl):
    assert "other_sports" not in plan(cl, at(MON)) and optin(cl) == 0
    allow(cl)
    got = plan(cl, at(MON))["other_sports"]
    assert got["days"] == [
        {"date": "2026-11-22", "weekday": "Sunday", "sport": "swim", "state": "done", "minutes": 45, "hard": False},
        {"date": "2026-11-23", "weekday": "Monday", "sport": "gym", "state": "fixed day", "legs": True},
        {"date": "2026-11-25", "weekday": "Wednesday", "sport": "hockey", "state": "fixed day"},
        {"date": "2026-11-30", "weekday": "Monday", "sport": "gym", "state": "fixed day", "legs": True}]
    assert got["run_changes"][0] == {"date": "2026-11-23", "run": "quality", "why": "Tuesday is the day after legs and the day before hockey."}
    assert all(x["why"] for x in got["run_changes"])                              # an unchanged run is no change
    text = json.dumps(got)
    assert not [w for w in ("151", "9.7", "op-secret", "Secret club", "fx-") if w in text]
    allow(cl, False)
    assert "other_sports" not in plan(cl, at(MON))


def test_only_get_plan_carries_them(cl):
    allow(cl)
    rt = tools.ReadTools(cl.svc, [], cl.uid, at(MON))
    for f in (rt.get_runner, rt.get_recent_runs, rt.get_stats, rt.get_checkins):
        assert not [w for w in SPORT if w in json.dumps(f(), default=str).lower()]
    assert "hockey" not in json.dumps(cl.svc.next_session(cl.uid, at(MON)))


def test_a_yes_needs_a_yes_to_the_coach_first(cl, monkeypatch):
    monkeypatch.setattr(cl.svc.coach, "gate", lambda c, uid: "consent")
    allow(cl)
    assert optin(cl) == 0


def test_turning_the_coach_off_ends_it_at_any_consent_version(cl):
    allow(cl)
    with db.tx(cl.svc.s.db_path) as con:
        con.execute("UPDATE users SET checkin_consent=2")
    cl.svc.set_checkin_consent(cl.uid, 2, coach_chat=False)
    assert optin(cl) == 0


def test_signing_in_to_run_again_ends_it(cl):
    allow(cl)
    enrol(cl)
    assert optin(cl) == 0


def test_a_sport_of_last_week_alone_gives_no_card(wk):
    with db.tx(wk.svc.s.db_path) as con:
        t = at(MON - timedelta(days=5), 18)
        con.execute("INSERT INTO overlay_activities (user_id, op_id, start_utc, end_utc, kind, source, strain, estimated, created_at) "
                    "VALUES (?,'op-last-week',?,?,'hockey','manual',12,0,'t')", (wk.uid, iso(t), iso(t + timedelta(hours=1))))
    assert shown(wk, at(MON)) == {} and q(wk, "SELECT 1 FROM overlay_coach_weeks") == []


def test_unlinking_health_leaves_what_gym_sent_with_the_coach(cl):
    allow(cl)
    fixed(cl, HOCKEY_WED)
    with db.tx(cl.svc.s.db_path) as con:
        t = at(MON, 6)
        con.execute("INSERT INTO overlay_activities (user_id, op_id, start_utc, end_utc, kind, source, strain, estimated, created_at, legs, owner_app) "
                    "VALUES (?,'op-gym-legs',?,?,'gym','gym',8,1,'t',1,'gym')", (cl.uid, iso(t), iso(t + timedelta(hours=1))))
    assert cl.delete("/v1/overlay/app", headers=auth(cl.hub)).status_code == 200
    assert optin(cl) == 1
    assert [d["sport"] for d in plan(cl, at(MON, 9))["other_sports"]["days"]] == ["gym"]


def test_a_light_fixed_day_is_told_and_a_long_list_is_cut(cl):
    allow(cl)
    fixed(cl, {"weekday": 3, "kind": "swim"})
    with db.tx(cl.svc.s.db_path) as con:
        for i in range(130):
            t = at(MON - timedelta(days=5), 0) + timedelta(minutes=10 * i)
            con.execute("INSERT INTO overlay_activities (user_id, op_id, start_utc, end_utc, kind, source, strain, estimated, created_at) "
                        "VALUES (?,?,?,?,'walk','manual',1,0,'t')", (cl.uid, f"op-many-{i:03d}", iso(t), iso(t + timedelta(minutes=5))))
    got = plan(cl, at(MON))["other_sports"]
    assert ("swim", "fixed day", "2026-11-26") in [(d["sport"], d["state"], d["date"]) for d in got["days"]]
    assert len([d for d in got["days"] if d["state"] == "done"]) == 20 and got["older_sessions_left_out"] == 111
    assert len(json.dumps(plan(cl, at(MON)))) < 6000


@pytest.mark.parametrize("stop", ["overlay", "coach", "flag", "allowlist"])
def test_the_yes_ends_with_what_it_belongs_to(cl, monkeypatch, stop):
    allow(cl)
    if stop == "overlay":
        cl.delete("/v1/overlay", headers=auth(cl.token))
        cl.put("/v1/overlay", headers=auth(cl.token))
        fixed(cl, HOCKEY_WED)
        assert optin(cl) == 0                                                     # back on: it has to be given again
    elif stop == "coach":
        with db.tx(cl.svc.s.db_path) as con:
            cl.svc.coach.withdraw(con, cl.uid)
        assert optin(cl) == 0
    elif stop == "flag":
        object.__setattr__(cl.svc.s, "coach_sports", False)
    else:
        monkeypatch.setattr(cl.svc.coach, "gate", lambda c, uid: "allowlist")
    assert "other_sports" not in plan(cl, at(MON))


def test_a_yes_is_ignored_while_the_coach_does_not_plan_around_sports(off, monkeypatch):   # noqa: F811
    allow(off)
    assert optin(off) == 0 and "other_sports_to_coach" not in off.svc.get_me(off.uid)["profile"]


def test_the_runners_data_page_says_so(cl):
    line = lambda: [x for x in cl.svc.get_me(cl.uid)["goes_to"] if "other sports" in x]   # noqa: E731
    assert line() == [] and cl.svc.get_me(cl.uid)["profile"]["other_sports_to_coach"] is False
    allow(cl)
    assert len(line()) == 1 and cl.svc.get_me(cl.uid)["profile"]["other_sports_to_coach"] is True


def test_a_move_an_earlier_answer_would_undo_is_not_offered(wk, tap):
    for d, t in ((MON, "easy"), (TUE, "tempo"), (THU, "easy")):
        add_run(wk, d, t, TYPES[(d - MON).days][1])
    with db.tx(wk.svc.s.db_path) as con:
        con.execute("UPDATE users SET checkin_consent=99")
        con.execute("INSERT INTO checkin_answers (user_id, kind, local_date, value, created_at) VALUES (?,'today',?,'move',?)",
                    (wk.uid, FRI.isoformat(), iso(at(FRI, 7))))
    assert next_of(wk, at(FRI, 8)) == (SAT.isoformat(), "long")
    ctx = type("Ctx", (), {"svc": wk.svc, "user_id": wk.uid, "now": at(FRI, 8), "job_id": None})()
    with pytest.raises(ValueError, match="own answer"):
        actions.call("propose_plan_change", {"change": "move", "to_day": FRI.isoformat()}, ctx)
    assert tap(SAT, FRI, at(FRI, 9)) == "expired" and q(wk, "SELECT 1 FROM overlay_coach_weeks WHERE monday=?", MON.isoformat()) == []
    pid = actions.call("propose_plan_change", {"change": "move", "to_day": SUN.isoformat()}, ctx)["proposal_id"]
    assert q(wk, "SELECT planned_day, shown_type FROM coach_proposals WHERE id=?", pid) == [{"planned_day": FRI.isoformat(), "shown_type": "long"}]
    assert tap(SAT, SUN, at(FRI, 9)) == "confirmed"
    assert next_of(wk, at(FRI, 10)) == next_of(wk, at(SAT, 6)) == next_of(wk, at(SUN, 6)) == (SUN.isoformat(), "long")


def test_no_move_is_offered_or_confirmed_while_switched_off(wk, tap):
    from dataclasses import replace
    add_run(wk, MON)
    ctx = type("Ctx", (), {"svc": wk.svc, "user_id": wk.uid, "now": at(TUE, 5), "job_id": None})()
    wk.svc.coach_week.s = replace(wk.svc.s, coach_sports=False)
    with pytest.raises(ValueError, match="cannot be moved here yet"):
        actions.call("propose_plan_change", {"change": "move", "to_day": THU.isoformat()}, ctx)
    assert tap(TUE, THU, at(TUE, 5)) == "expired" and next_of(wk, at(TUE, 6)) == (TUE.isoformat(), "quality")


@pytest.fixture
def say(wk, tap):
    """The coach's own tool and then Confirm, with the switch set for that moment. Runs up to Friday are done."""
    from dataclasses import replace
    for d, t in ((MON, "easy"), (TUE, "tempo"), (THU, "easy")):
        add_run(wk, d, t, TYPES[(d - MON).days][1])

    def go(change, to, now, on=True):
        go.switch(on)
        ctx = type("Ctx", (), {"svc": wk.svc, "user_id": wk.uid, "now": now, "job_id": None})()
        pid = actions.call("propose_plan_change", {"change": change, **({"to_day": to.isoformat()} if to else {})}, ctx)["proposal_id"]
        user = q(wk, "SELECT * FROM users")[0]
        inb = type("I", (), {"action": f"cx:{pid}:y", "ref": user["chat_ref"], "callback_id": "1", "message_id": 1})()
        actions._tap_proposal(wk.svc, type("Ch", (), {"send_text": None})(), inb, dict(user), now)
        assert q(wk, "SELECT state FROM coach_proposals WHERE id=?", pid) == [{"state": "confirmed"}]

    go.switch = lambda on: setattr(wk.svc.coach_week, "s", replace(wk.svc.s, coach_sports=on))
    return go


def test_two_moves_are_still_one_run_on_its_own_day_once_switched_off(wk, say):
    say("move", SAT, at(FRI, 6))
    say("move", SUN, at(FRI, 7))
    assert next_of(wk, at(FRI, 8)) == (SUN.isoformat(), "long")
    say.switch(False)
    assert next_of(wk, at(FRI, 8)) == (SUN.isoformat(), "long")


def test_made_easy_after_a_move_stays_easy_once_switched_off(wk, say):
    say("move", SAT, at(FRI, 6))
    say("easier", None, at(FRI, 7))
    assert next_of(wk, at(FRI, 8)) == (SAT.isoformat(), "easy")
    say.switch(False)
    assert next_of(wk, at(FRI, 8)) == (SAT.isoformat(), "easy")


def test_made_easy_while_off_stays_easy_once_on_again(wk, say):
    say("move", SAT, at(FRI, 6))
    say("easier", None, at(FRI, 7), on=False)
    assert next_of(wk, at(FRI, 8)) == (SAT.isoformat(), "easy")
    say.switch(True)
    assert next_of(wk, at(FRI, 8)) == next_of(wk, at(SAT, 6)) == (SAT.isoformat(), "easy")


def test_a_run_moved_onto_a_freed_day_is_not_taken_for_the_run_that_left_it(wk, tap):
    from dataclasses import replace
    add_run(wk, MON)

    def say(change, to, now, on):
        wk.svc.coach_week.s = replace(wk.svc.s, coach_sports=on)
        ctx = type("Ctx", (), {"svc": wk.svc, "user_id": wk.uid, "now": now, "job_id": None})()
        pid = actions.call("propose_plan_change", {"change": change, **({"to_day": to.isoformat()} if to else {})}, ctx)["proposal_id"]
        inb = type("I", (), {"action": f"cx:{pid}:y", "ref": q(wk, "SELECT chat_ref FROM users")[0]["chat_ref"], "callback_id": "1", "message_id": 1})()
        actions._tap_proposal(wk.svc, type("Ch", (), {"send_text": None})(), inb, dict(q(wk, "SELECT * FROM users")[0]), now)
    say("move", SAT, at(TUE, 6), True)       # the tempo leaves Tuesday
    say("move", TUE, at(TUE, 7), True)       # Thursday's easy run takes it
    say("easier", None, at(TUE, 8), False)   # said about the tempo, once off
    assert next_of(wk, at(TUE, 9)) == (SAT.isoformat(), "easy")
