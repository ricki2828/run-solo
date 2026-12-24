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


# ---- the same run, whatever came between
def cards(c):
    with db.tx(c.svc.s.db_path) as con:
        con.execute("UPDATE users SET checkin_consent=99, channel='telegram'")


def wanted(c, slot, for_date, day, h, m=0):
    with db.ro(c.svc.s.db_path) as con:
        return c.svc._ci_wanted(con, dict(con.execute("SELECT * FROM users WHERE id=?", (uid_of(c),)).fetchone()), slot, for_date, at(day, h, m))


def test_made_easy_then_put_off_then_moved(week, fakes):
    ran(week, THU)
    assert confirm(week, ask(week, fakes, None, THU, 20, "easier"), THU, 20) == "confirmed"
    answer(week, FRI, "move", 7)
    p = ask(week, fakes, "sunday", FRI, 9)
    assert p["label"] == "Move Saturday's easy run to Sunday" and confirm(week, p, FRI, 9) == "confirmed"
    assert nxt(week, FRI, 10) == nxt(week, SAT, 7) == nxt(week, SUN, 7) == (SUN, "easy")


def test_a_later_answer_on_the_old_card_counts_as_the_card_says(week, fakes):
    ran(week, THU)
    assert confirm(week, ask(week, fakes, "sunday", FRI, 6), FRI, 6) == "confirmed"
    answer(week, FRI, "flat", 7, "ready")
    assert nxt(week, FRI, 8) == (SUN, "long")                       # moves nothing
    answer(week, FRI, "move", 8)
    assert nxt(week, FRI, 9) == nxt(week, SAT, 7) == (SAT, "long")
    assert confirm(week, ask(week, fakes, "monday", FRI, 9), FRI, 9) == "confirmed"
    assert nxt(week, FRI, 10) == nxt(week, SAT, 7) == nxt(week, SUN, 7) == (MON2, "long")


def test_ill_on_the_old_card_moves_it_past_the_quiet_week(week, fakes):
    ran(week, THU)
    assert confirm(week, ask(week, fakes, "sunday", FRI, 6), FRI, 6) == "confirmed"
    answer(week, FRI, "skip")
    answer(week, FRI, "ill", kind="why")
    assert nxt(week, FRI, 9)[0] == FRI + timedelta(days=8)


def test_an_app_plan_that_arrives_later_keeps_its_own_day(week, fakes):
    ran(week, THU)
    assert confirm(week, ask(week, fakes, "sunday", FRI, 6), FRI, 6) == "confirmed"
    with db.tx(week.svc.s.db_path) as con:
        con.execute("UPDATE runs SET plan_next_type='quality', plan_next_day=?, plan_next_m=9000 WHERE run_id=?", (FRI.isoformat(), f"r-{THU}-6"))
    assert nxt(week, FRI, 7) == (FRI, "quality")


def test_an_app_plan_that_arrives_before_the_confirm(week, fakes):
    ran(week, THU)
    p = ask(week, fakes, "sunday", FRI, 6)
    with db.tx(week.svc.s.db_path) as con:
        con.execute("UPDATE runs SET plan_next_type='long', plan_next_day=?, plan_next_m=9000 WHERE run_id=?", (FRI.isoformat(), f"r-{THU}-6"))
    assert confirm(week, p, FRI, 6) == "expired" and nxt(week, FRI, 7) == (FRI, "long")


def test_two_moved_runs_and_an_extra_one(week, fakes):
    answer(week, THU, "move")
    assert confirm(week, ask(week, fakes, "saturday", THU, 20), THU, 20) == "confirmed"
    assert confirm(week, ask(week, fakes, "sunday", FRI, 6), FRI, 6) == "confirmed"
    assert nxt(week, FRI, 7) == nxt(week, SAT, 7) == (SAT, "easy")
    ran(week, SAT, "easy", 6000, 9)
    assert nxt(week, SAT, 12) == nxt(week, SUN, 7) == (SUN, "long")
    ran(week, SUN, "long", 14000, 9)
    assert nxt(week, SUN, 12) == (MON2, "easy")


def test_an_ordinary_run_of_the_next_week_is_not_the_moved_one(week, fakes):
    tue2, wed2 = MON2 + timedelta(days=1), MON2 + timedelta(days=2)
    ran(week, THU)
    assert confirm(week, ask(week, fakes, "wednesday", FRI, 6), FRI, 6) == "confirmed"
    ran(week, MON2)
    ran(week, tue2, "tempo", 12000)
    assert nxt(week, wed2, 6) == (wed2, "long")
    ran(week, wed2, "long", 14000, 7)
    assert nxt(week, wed2, 12)[0] > wed2


def test_a_run_stays_on_the_day_it_was_run_after_a_flight(week, fakes):
    answer(week, THU, "move")
    assert confirm(week, ask(week, fakes, "sunday", THU, 20), THU, 20) == "confirmed"
    ran(week, FRI, "long", 14000, 9)
    with db.tx(week.svc.s.db_path) as con:
        con.execute("UPDATE users SET zone_id='America/Los_Angeles'")
    assert nxt(week, SAT, 20) == (SUN, "easy")
    ran(week, SUN, "easy", 6000, 6)
    assert nxt(week, SUN, 8) == nxt(week, SUN, 20) == (MON2, "easy")


def test_run_before_the_confirm_and_synced_after(week, fakes):
    ran(week, THU)
    assert confirm(week, ask(week, fakes, "saturday", FRI, 8), FRI, 8) == "confirmed"
    ran(week, FRI, "long", 14000, 6)
    assert nxt(week, FRI, 12) == nxt(week, SAT, 7) == (MON2, "easy")


def test_next_weeks_question_is_about_next_week(week, fakes):
    cards(week)
    ran(week, THU)
    assert wanted(week, "shape", MON2, SUN, 19, 10)
    assert confirm(week, ask(week, fakes, "monday", FRI, 6), FRI, 6) == "confirmed"
    assert nxt(week, SUN, 19) == (MON2, "long") and wanted(week, "shape", MON2, SUN, 19, 10)


@pytest.fixture
def missed(week, fakes):
    """This week's tempo was never run, so the week never has all its runs; the long run is moved to Saturday."""
    with db.tx(week.svc.s.db_path) as con:
        con.execute("DELETE FROM runs WHERE run_id=?", (f"r-{MON + timedelta(days=1)}-6",))
    ran(week, THU)
    assert confirm(week, ask(week, fakes, "saturday", FRI, 6), FRI, 6) == "confirmed"
    assert nxt(week, SAT, 7) == (SAT, "long")
    return week


def test_a_run_missed_and_the_moved_one_done_on_its_own_day(missed):
    ran(missed, FRI, "long", 14000, 18)
    assert nxt(missed, FRI, 20) == nxt(missed, SAT, 7) == (MON2, "easy")


def test_a_run_missed_and_the_moved_one_put_off_but_run_anyway(missed):
    answer(missed, SAT, "move", 7)
    assert nxt(missed, SAT, 8) == (SUN, "long")
    ran(missed, SAT, "long", 14000, 9)
    assert nxt(missed, SAT, 12) == nxt(missed, SUN, 7) == (MON2, "easy")


def test_an_extra_run_or_a_smaller_week_never_loses_it(week, fakes):
    ran(week, THU)
    assert confirm(week, ask(week, fakes, "monday", FRI, 6), FRI, 6) == "confirmed"
    ran(week, SAT, "easy", 3000)
    with db.tx(week.svc.s.db_path) as con:
        week.svc._memory_set(con, uid_of(week), "runs_per_week", "3", at(SUN, 19, 30))
        week.svc._memory_set(con, uid_of(week), "usual_days", "weekends", at(SUN, 19, 30))
    assert nxt(week, SAT, 12) == nxt(week, MON2, 5) == (MON2, "long")


def test_the_cards_of_its_new_day_are_sent(week, fakes):
    cards(week)
    tue2 = MON2 + timedelta(days=1)
    ran(week, THU)
    assert confirm(week, ask(week, fakes, "monday", FRI, 6), FRI, 6) == "confirmed"
    assert wanted(week, "ready", MON2, SUN, 20) and wanted(week, "today", MON2, MON2, 5)
    assert confirm(week, ask(week, fakes, "tuesday", SUN, 8), SUN, 8) == "confirmed"
    ran(week, MON2)
    assert wanted(week, "ready", tue2, MON2, 20) and wanted(week, "today", tue2, tue2, 5)


def test_an_earlier_day_played_again_does_not_know_it_yet(moved):
    assert nxt(moved, MON - timedelta(days=4), 20) == (FRI, "long")


def test_a_moved_run_stands_before_the_later_ones(week, fakes):
    answer(week, THU, "move")
    assert confirm(week, ask(week, fakes, "saturday", THU, 20), THU, 20) == "confirmed"
    assert confirm(week, ask(week, fakes, "tuesday", FRI, 6), FRI, 6) == "confirmed"
    tue2 = MON2 + timedelta(days=1)
    assert nxt(week, SAT, 7) == (SAT, "easy") and nxt(week, SUN, 7) == (MON2, "easy") and nxt(week, tue2, 5) == (tue2, "long")


def test_a_hard_run_that_turned_easy_can_still_be_moved(week, fakes):
    tue2, wed2, thu2 = (MON2 + timedelta(days=k) for k in (1, 2, 3))
    ran(week, THU)
    ran(week, FRI, "long", 14000)
    ran(week, MON2)
    p = ask(week, fakes, "wednesday", MON2, 12)
    assert p["label"] == "Move Tuesday's Tempo to Wednesday"
    with db.tx(week.svc.s.db_path) as con:
        con.execute("UPDATE runs SET feel='hard' WHERE run_id=?", (f"r-{MON2}-6",))
    assert nxt(week, MON2, 13) == (tue2, "easy")
    assert confirm(week, p, MON2, 13) == "confirmed"
    assert nxt(week, MON2, 14)[0] == wed2
    assert confirm(week, ask(week, fakes, "thursday", MON2, 15), MON2, 15) == "confirmed"
    assert nxt(week, wed2, 6) == (thu2, "quality")
    ran(week, wed2)
    with db.tx(week.svc.s.db_path) as con:
        con.execute("UPDATE runs SET feel='hard' WHERE run_id=?", (f"r-{wed2}-6",))
    assert nxt(week, wed2, 12) == (thu2, "easy")      # the day after a hard one


def test_a_database_from_before_gets_the_column_once(week, fakes):
    path = week.svc.s.db_path
    with db.tx(path) as con:
        con.execute("ALTER TABLE coach_proposals DROP COLUMN session")
    db.init(path)
    db.init(path)
    ran(week, THU)
    assert confirm(week, ask(week, fakes, "saturday", FRI, 6), FRI, 6) == "confirmed"
    assert nxt(week, SAT, 7) == (SAT, "long")


# ---- the cards and the confirmed moves: what is said is what happens
def tapped(c, slot, d, v, day, h, why=None):
    """The answer through the server's own function -> the card's text after it."""
    with db.tx(c.svc.s.db_path) as con:
        c.svc._ci_apply(con, uid_of(c), slot, v, d, at(day, h))
        if why:
            c.svc._ci_apply(con, uid_of(c), "why", why, d, at(day, h))
    return card(c, slot, d, day, h)


def card(c, slot, d, day, h):
    with db.ro(c.svc.s.db_path) as con:
        u = dict(con.execute("SELECT * FROM users WHERE id=?", (uid_of(c),)).fetchone())
        return str(c.svc._ci_text(con, u, slot, d, at(day, h))[:2])


@pytest.fixture
def carded(week):
    cards(week)
    ran(week, THU)
    return week


def moves(c, fakes, to, day, h, change="move"):
    p = ask(c, fakes, to, day, h, change)
    assert confirm(c, p, day, h) == "confirmed"
    return p["label"]


@pytest.mark.parametrize("why", ["tired", "ill", "sore"])
def test_the_card_of_the_new_day_names_the_moved_run(carded, fakes, why):
    moves(carded, fakes, "saturday", FRI, 6)
    assert "Long run" in card(carded, "today", SAT, SAT, 5)
    said = tapped(carded, "today", SAT, "skip", SAT, 7, why)
    assert "Long run" in said and "Easy run" not in said


def test_sore_on_the_evening_card_names_the_moved_run(carded, fakes):
    moves(carded, fakes, "sunday", FRI, 6)
    said = tapped(carded, "ready", SUN, "sore", SAT, 20)
    assert "ong run" in said and "asy run, 6" not in said


def test_a_card_names_its_own_run_beside_a_moved_one(week, fakes):
    cards(week)
    answer(week, THU, "move")
    moves(week, fakes, "saturday", THU, 20)
    assert "Long run" in card(week, "today", FRI, FRI, 5)
    said = tapped(week, "today", FRI, "move", FRI, 7)
    assert "Long run" in said and "Easy run" not in said
    with db.ro(week.svc.s.db_path) as con:
        u = dict(con.execute("SELECT * FROM users WHERE id=?", (uid_of(week),)).fetchone())
        assert week.svc._ci_moved_facts(con, u, FRI, at(FRI, 8))["type"] == "long"     # the picture too


def test_easier_does_not_undo_a_later_answer(carded, fakes):
    moves(carded, fakes, "sunday", FRI, 6)
    tapped(carded, "today", FRI, "move", FRI, 8)
    assert moves(carded, fakes, None, FRI, 10, "easier") == "Make Saturday's long run an easy run"
    assert nxt(carded, FRI, 11) == nxt(carded, SAT, 6) == (SAT, "easy")


def test_a_confirm_after_an_answer_has_the_last_word(carded, fakes):
    tapped(carded, "today", FRI, "move", FRI, 7)
    assert nxt(carded, FRI, 8) == (SAT, "long")
    assert moves(carded, fakes, "today", FRI, 9) == "Move Saturday's long run to Friday"
    assert nxt(carded, FRI, 10) == (FRI, "long")


def test_a_confirm_after_not_tomorrow_has_the_last_word(carded, fakes):
    tapped(carded, "ready", FRI, "not_tomorrow", THU, 20)
    moves(carded, fakes, "friday", THU, 21)
    assert nxt(carded, THU, 22) == nxt(carded, FRI, 6) == (FRI, "long")


def test_a_confirm_after_an_away_week_has_the_last_word(carded, fakes):
    ran(carded, FRI, "long", 14000)
    with db.tx(carded.svc.s.db_path) as con:
        con.execute("INSERT INTO checkin_answers (user_id,kind,local_date,value,created_at) VALUES (?,'shape',?,'away',?)",
                    (uid_of(carded), MON2.isoformat(), iso(at(SUN, 19))))
    assert nxt(carded, SUN, 20)[0] >= MON2 + timedelta(days=7)
    moves(carded, fakes, "wednesday", SUN, 20)
    assert nxt(carded, SUN, 21)[0] == MON2 + timedelta(days=2)


def test_fresh_on_the_old_card_does_not_bring_back_an_older_move(carded, fakes):
    tapped(carded, "today", FRI, "move", FRI, 7)
    moves(carded, fakes, "sunday", FRI, 9)
    tapped(carded, "ready", FRI, "fresh", FRI, 11)
    assert nxt(carded, FRI, 12) == (SUN, "long")


def test_put_off_on_the_new_day_then_moved_back(carded, fakes):
    moves(carded, fakes, "saturday", FRI, 6)
    tapped(carded, "today", SAT, "move", SAT, 7)
    assert nxt(carded, SUN, 5) == (SUN, "long")
    tapped(carded, "today", SUN, "move", SUN, 7)
    moves(carded, fakes, "today", SUN, 9)
    assert nxt(carded, SUN, 10) == (SUN, "long")


def test_an_earlier_tired_answer_still_keeps_it_light(carded, fakes):
    tapped(carded, "today", FRI, "skip", FRI, 7, "tired")
    moves(carded, fakes, "saturday", FRI, 9)
    assert nxt(carded, FRI, 10) == nxt(carded, SAT, 6) == (SAT, "easy")
