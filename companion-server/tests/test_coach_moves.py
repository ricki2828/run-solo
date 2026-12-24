"""A confirmed change stays with the run it was about, and the coach's default week, which could not keep a move, offers none."""
import json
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
    return next(iter(q(c, "SELECT * FROM coach_proposals ORDER BY id DESC")), None)


def confirm(c, p, day, h, m=5):
    tap(c, f"cp:{p['id']}:y", now=at(day, h, m))
    return q(c, "SELECT state FROM coach_proposals WHERE id=" + str(p["id"]))[0]["state"]


def app_plan(c, run_day, typ, day):
    with db.tx(c.svc.s.db_path) as con:
        con.execute("UPDATE runs SET plan_next_type=?, plan_next_day=?, plan_next_m=9000 WHERE run_id=?", (typ, day.isoformat(), f"r-{run_day}-6"))


def test_the_default_week_offers_no_move(week, fakes):
    answer(week, THU, "move")
    assert nxt(week, THU, 20) == (FRI, "easy")
    assert ask(week, fakes, "saturday", THU, 20) is None
    told = json.dumps(fakes.coach_calls[-1]["messages"])
    assert "cannot be moved here yet" in told and "nothing was proposed" in told
    assert nxt(week, THU, 21) == (FRI, "easy") and nxt(week, FRI, 7) == (FRI, "long")


def test_easier_stays_with_its_run(week, fakes):
    """The tempo is put off to Wednesday and made easy there. On Wednesday the week's own long run stands there."""
    tue2, wed2 = MON2 + timedelta(days=1), MON2 + timedelta(days=2)
    with db.tx(week.svc.s.db_path) as con:      # a week whose Wednesday is the long run
        con.execute("UPDATE runs SET start_utc=replace(start_utc, substr(start_utc,1,10), date(start_utc,'-2 day')) WHERE type='long'")
    ran(week, MON2)
    typ = nxt(week, tue2, 6)
    assert typ == (tue2, "quality")
    answer(week, tue2, "move")
    assert nxt(week, tue2, 9) == (wed2, "quality")
    assert confirm(week, ask(week, fakes, None, tue2, 10, "easier"), tue2, 10) == "confirmed"
    assert nxt(week, tue2, 11) == (wed2, "easy")
    assert nxt(week, wed2, 6) == (wed2, "long")


def test_confirming_next_day_never_touches_another_run(week, fakes):
    tue2, wed2 = MON2 + timedelta(days=1), MON2 + timedelta(days=2)
    with db.tx(week.svc.s.db_path) as con:
        con.execute("UPDATE runs SET start_utc=replace(start_utc, substr(start_utc,1,10), date(start_utc,'-2 day')) WHERE type='long'")
    ran(week, MON2)
    answer(week, tue2, "move")
    p = ask(week, fakes, None, tue2, 20, "easier")
    assert p["from_day"] == wed2.isoformat() and p["planned_day"] == tue2.isoformat()
    assert confirm(week, p, wed2, 7) == "expired" and "has changed since I suggested it" in fakes.tg_texts()[-1]
    assert nxt(week, wed2, 8) == (wed2, "long")


def test_a_run_of_the_app_plan_still_moves_and_stays_moved(week, fakes):
    ran(week, THU)
    app_plan(week, THU, "long", FRI)
    assert confirm(week, ask(week, fakes, "sunday", FRI, 6), FRI, 6) == "confirmed"
    assert nxt(week, FRI, 7) == nxt(week, SAT, 7) == nxt(week, SUN, 7) == (SUN, "long")
    app_plan(week, THU, "quality", SUN)      # the app plans another run on that day
    assert nxt(week, FRI, 8) == (SUN, "quality")


def test_a_move_is_not_confirmed_once_the_app_plan_is_gone(week, fakes):
    ran(week, THU)
    app_plan(week, THU, "long", FRI)
    p = ask(week, fakes, "sunday", FRI, 6)
    with db.tx(week.svc.s.db_path) as con:
        con.execute("UPDATE runs SET plan_next_type=NULL, plan_next_day=NULL")
    assert nxt(week, FRI, 7) == (FRI, "long")
    assert confirm(week, p, FRI, 7) == "expired" and nxt(week, SAT, 7) == (MON2, "easy")


def test_an_old_row_works_as_it_did_and_the_column_is_added_once(week, fakes):
    path = week.svc.s.db_path
    with db.tx(path) as con:
        con.execute("ALTER TABLE coach_proposals DROP COLUMN planned_day")
    db.init(path)
    db.init(path)
    ran(week, THU)
    app_plan(week, THU, "long", FRI)
    p = ask(week, fakes, "sunday", FRI, 6)
    with db.tx(path) as con:
        con.execute("UPDATE coach_proposals SET planned_day=NULL")
    assert confirm(week, p, FRI, 6) == "confirmed" and nxt(week, SAT, 7) == (SUN, "long")
