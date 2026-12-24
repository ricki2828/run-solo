"""A confirmed move stays with the run it was about: another run on that day never moves, and the default week does not forget
it once its own day has passed."""
from datetime import date, datetime, timedelta, timezone

import pytest

from companion import db
from companion.timeutil import iso
from test_coach_actions import coach_text, coach_tools, q, run_worker, say, tap, uid_of
from test_coach_chat import cc   # noqa: F401

Z = timedelta(hours=13)   # Auckland in October
MON = date(2026, 10, 19)
MON2, THU, FRI, SAT, SUN = (MON + timedelta(days=k) for k in (7, 3, 4, 5, 6))


def at(day, h, m=0):
    return datetime(day.year, day.month, day.day, h, m, tzinfo=timezone.utc) - Z


def ran(c, day, typ="easy", dist=6000, h=6):
    s = at(day, h)
    with db.tx(c.svc.s.db_path) as con:
        con.execute("INSERT INTO runs (user_id,run_id,start_utc,end_utc,utc_offset_min,zone_id,type,duration_s,distance_m,pace_s_per_km,"
                    "true_pace_s_per_km,received_at) VALUES (?,?,?,?,780,'Pacific/Auckland',?,?,?,340,340,'t')",
                    (uid_of(c), f"r-{day}-{h}", iso(s), iso(s + timedelta(hours=1)), typ, dist * .34, dist))


def answer(c, day, value, h=8, kind="today"):
    with db.tx(c.svc.s.db_path) as con:
        con.execute("INSERT INTO checkin_answers (user_id,kind,local_date,value,created_at) VALUES (?,?,?,?,?)",
                    (uid_of(c), kind, day.isoformat(), value, iso(at(day, h))))


@pytest.fixture
def week(cc):   # noqa: F811
    """Mon easy, Tue tempo, Thu easy, Fri long: a habit of seven weeks, and this week's first two done."""
    with db.tx(cc.svc.s.db_path) as con:
        con.execute("UPDATE users SET zone_id='Pacific/Auckland' WHERE id=?", (uid_of(cc),))
    for w in range(1, 8):
        for k, (t, d) in {0: ("easy", 6000), 1: ("tempo", 8000), 3: ("easy", 6000), 4: ("long", 14000)}.items():
            ran(cc, MON - timedelta(days=7 * w - k), t, d)
    ran(cc, MON)
    ran(cc, MON + timedelta(days=1), "tempo", 8000)
    return cc


def nxt(c, day, h):
    s = c.svc.next_session(uid_of(c), at(day, h))["next_session"]
    return date.fromisoformat(s["date"]), s["type"]


def ask(c, fakes, to_day, day, h, change="move"):
    args = {"change": change, "reason": "x"} | ({"to_day": to_day} if to_day else {})
    fakes.coach_queue = [coach_tools(("propose_plan_change", args)), coach_text("It's your call.")]
    say(c, "can we shuffle my week?", now=at(day, h))
    run_worker(c, now=at(day, h) + timedelta(seconds=10))
    return q(c, "SELECT * FROM coach_proposals ORDER BY id")[-1]


def confirm(c, p, day, h, m=5):
    tap(c, f"cp:{p['id']}:y", now=at(day, h, m))
    return q(c, "SELECT state FROM coach_proposals WHERE id=" + str(p["id"]))[0]["state"]


def test_confirming_next_day_never_moves_another_run(week, fakes):
    answer(week, THU, "move")
    assert nxt(week, THU, 20) == (FRI, "easy")
    p = ask(week, fakes, "saturday", THU, 20)
    assert p["label"] == "Move Friday's easy run to Saturday"
    assert nxt(week, FRI, 7) == (FRI, "long")
    assert confirm(week, p, FRI, 7) == "expired"
    assert nxt(week, FRI, 8) == (FRI, "long")
    assert "has changed since I suggested it" in fakes.tg_texts()[-1]


def test_confirmed_the_same_evening_it_moves_only_that_run(week, fakes):
    answer(week, THU, "move")
    assert confirm(week, ask(week, fakes, "saturday", THU, 20), THU, 20) == "confirmed"
    assert nxt(week, THU, 21) == (SAT, "easy")
    assert nxt(week, FRI, 7) == (FRI, "long")
    ran(week, FRI, "long", 14000, 9)
    assert nxt(week, FRI, 12) == (SAT, "easy")


@pytest.fixture
def moved(week, fakes):
    ran(week, THU)
    assert nxt(week, FRI, 6) == (FRI, "long")
    assert confirm(week, ask(week, fakes, "saturday", FRI, 6), FRI, 6) == "confirmed"
    return week


def test_a_moved_run_is_still_there_on_its_new_day(moved):
    assert nxt(moved, FRI, 8) == nxt(moved, SAT, 7) == (SAT, "long")
    s = moved.svc.next_session(uid_of(moved), at(SAT, 7))["next_session"]
    assert s["moved"] is True and s["original_date"] == FRI.isoformat() and s["distance_m"] > 6000
    ran(moved, SAT, "long", 14000, 9)
    assert nxt(moved, SAT, 12) == (MON2, "easy")


def test_run_on_its_own_day_after_all_or_never_run_it_goes(moved):
    assert nxt(moved, SUN, 7) == (MON2, "easy")   # its new day has gone by too
    ran(moved, FRI, "long", 14000, 18)
    assert nxt(moved, SAT, 7) == (MON2, "easy")


def test_moved_again_on_the_new_day(moved, fakes):
    p = ask(moved, fakes, "sunday", SAT, 7)
    assert p["label"] == "Move Saturday's long run to Sunday"
    assert confirm(moved, p, SAT, 7) == "confirmed"
    assert nxt(moved, SAT, 8) == nxt(moved, SUN, 7) == (SUN, "long")


def test_an_easy_run_done_on_a_day_it_had_left_goes(week, fakes):
    answer(week, THU, "move")
    assert confirm(week, ask(week, fakes, "saturday", THU, 20), THU, 20) == "confirmed"
    ran(week, FRI, "easy", 6000, 9)
    assert nxt(week, SAT, 7) == (MON2, "easy")


def test_check_in_answers_count_on_the_new_day(moved):
    answer(moved, SAT, "flat", 6, "ready")
    assert nxt(moved, SAT, 7) == (SAT, "easy")
    answer(moved, SAT, "move", 8)
    assert nxt(moved, SAT, 9)[0] > SAT


def test_made_easy_on_the_new_day(moved, fakes):
    assert confirm(moved, ask(moved, fakes, None, SAT, 7, "easier"), SAT, 7) == "confirmed"
    assert nxt(moved, SAT, 8) == (SAT, "easy")


def test_a_proposal_from_before_works_as_it_did(week, fakes):
    ran(week, THU)
    p = ask(week, fakes, "saturday", FRI, 6)
    with db.tx(week.svc.s.db_path) as con:
        con.execute("UPDATE coach_proposals SET session=NULL")
    assert confirm(week, p, FRI, 6) == "confirmed"
    assert nxt(week, FRI, 8) == (SAT, "long")
    assert nxt(week, SAT, 7) == (MON2, "easy")
