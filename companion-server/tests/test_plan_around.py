"""The week around other sports: his real run days (Mon, Tue, Thu, Fri), made-up gym and hockey."""
import itertools
import random
from datetime import date, datetime, timedelta, timezone

import pytest

from companion import default_week as dw
from companion import plan_around as pa
from companion.plan_around import Other, blockers, why_text
from companion.timeutil import iso

MON = date(2026, 12, 28)
D = {n: MON + timedelta(days=i) for i, n in enumerate(("mon", "tue", "wed", "thu", "fri", "sat", "sun"))}
PLAIN = [(D["mon"], "easy"), (D["tue"], "quality"), (D["thu"], "easy"), (D["fri"], "long")]


def fixed(day, kind="hockey", **k):
    return Other(D[day], kind, planned=True, **k)


def did(day, kind="hockey", **k):
    return Other(D[day], kind, done=True, **k)


SUN_BEFORE = MON - timedelta(days=1)


def put(others, plain=PLAIN, today=SUN_BEFORE, **k):
    """A week seen for the first time on `today`."""
    return pa.step(pa.new_week(plain), others, today=today, **k).days()


def live(days, plain=PLAIN):
    """A week as it is lived: [(day, others known then, days run, days with a hard run)] -> the week after each."""
    w, out = pa.new_week(plain), []
    for day, others, ran, hard in days:
        w = pa.step(w, others, today=day, ran={D[x] for x in ran.split()}, hard_done={D[x] for x in hard.split()})
        assert pa.step(w, others, today=day, ran={D[x] for x in ran.split()}, hard_done={D[x] for x in hard.split()}) == w
        assert pa.loads(w.dumps()) == w                                     # it survives being stored
        out.append(w)
    return out


def row(week):
    return " ".join(p.type[0] for _d, p in sorted(week.days().items()))


def types(others, **k):
    return " ".join(p.type[0] for _d, p in sorted(put(others, **k).items()))


def test_the_week_on_the_card_swaps_monday_and_tuesday():
    got = put([fixed("mon", "gym", legs=True), fixed("wed"), fixed("sat", "swim")])
    assert [got[d].type for d, _t in PLAIN] == ["quality", "easy", "easy", "long"]
    assert got[D["mon"]].source_day == D["tue"]
    assert why_text(D["mon"], got[D["mon"]]) == "Tuesday is the day after legs and the day before hockey."


@pytest.mark.parametrize("others", [
    [], [fixed("mon", "gym")], [fixed("mon", "swim"), fixed("thu", "walk")], [did("mon", "gym")], [fixed("sun")]])
def test_light_sessions_and_a_far_match_change_nothing(others):
    assert types(others) == "e q e l"


def test_saturday_hockey_moves_the_long_run_to_thursday():
    got = put([fixed("sat")])
    assert types([fixed("sat")]) == "e q l e" and got[D["thu"]].source_day == D["fri"]


def test_anything_marked_hard_counts_like_hockey():
    assert types([fixed("wed", "swim", hard=True)]) == types([fixed("wed")]) == "q e e l"


def test_no_swap_that_works_makes_it_easy_and_says_what_it_was():
    others = [fixed("sat"), fixed("wed"), Other(SUN_BEFORE, "hockey", planned=True)]
    got = put(others)
    assert [got[d].type for d, _t in PLAIN] == ["easy", "easy", "long", "easy"]
    assert got[D["tue"]].eased_from == "quality"
    assert why_text(D["tue"], got[D["tue"]]) == "No hard run. Tuesday is the day before hockey."


def test_a_lost_hard_run_is_still_named_when_the_long_run_takes_its_day():
    plain = [(D["fri"], "easy"), (D["sat"], "quality"), (D["sun"], "long")]
    got = put(plain=plain, others=[fixed("sat"), Other(D["sun"] + timedelta(days=1), "hockey", planned=True)])
    assert got[D["sat"]].type == "long" and got[D["sat"]].source_day == D["sun"]
    assert got[D["sat"]].eased_from == "quality" and got[D["sat"]].eased[0][1]


def test_an_unplanned_legs_day_eases_tuesday_and_never_puts_hard_beside_long():
    got = put([did("mon", "gym", legs=True)], today=D["mon"])
    assert [got[d].type for d, _t in PLAIN] == ["easy", "easy", "easy", "long"]
    assert got[D["tue"]].eased_from == "quality"


def test_no_long_run_the_day_after_legs():
    got = put([did("thu", "gym", legs=True)], today=D["thu"])
    assert got[D["fri"]].type == "easy" and got[D["fri"]].eased_from == "long"
    assert why_text(D["fri"], got[D["fri"]]) == "No long run. Friday is the day after legs."


LEGS_HOCKEY = [fixed("mon", "gym", legs=True), fixed("wed")]
LEGS_DONE = [Other(D["mon"], "gym", legs=True, planned=True, done=True), fixed("wed")]


def test_legs_before_the_run_on_the_same_day_but_not_after_it():
    first = (SUN_BEFORE, LEGS_HOCKEY, "", "")
    assert [row(w) for w in live([first, (D["mon"], LEGS_DONE, "", "")])] == ["q e e l", "e e e l"]          # the gym came first
    assert [row(w) for w in live([first, (D["mon"], LEGS_DONE, "mon", "mon")])] == ["q e e l", "q e e l"]    # the run did


@pytest.mark.parametrize("hard", ["mon", ""])                                # "" : he tapped "right" on it
@pytest.mark.parametrize("gym", [LEGS_DONE, [*LEGS_HOCKEY, did("mon", "gym", legs=True)]])
def test_a_hard_run_done_on_its_new_day_is_not_planned_again(hard, gym):
    weeks = live([(SUN_BEFORE, LEGS_HOCKEY, "", ""), *((D[d], gym, "mon", hard) for d in ("mon", "tue", "wed", "thu", "fri"))])
    assert {row(w) for w in weeks} == {"q e e l"}


@pytest.mark.parametrize("ran", ["mon", "wed"])                              # Wednesday is not one of the plan's days
def test_a_hard_run_of_his_own_means_no_second_one_on_a_new_day(ran):
    others = [Other(SUN_BEFORE, "hockey", planned=True), fixed("mon", "gym", legs=True)]
    a, b = live([(SUN_BEFORE, others, "", ""), (D["thu"], others, ran, ran)])
    assert row(a) == "l e q e" and row(b) == "l e e e"


def test_a_hard_run_of_his_own_changes_nothing_when_no_sport_is_in_the_way():
    plain = [(D["mon"], "easy"), (D["thu"], "quality"), (D["sat"], "long")]
    assert put([did("mon", "swim")], plain, today=D["tue"], ran={D["mon"]}, hard_done={D["mon"]})[D["thu"]].type == "quality"


def test_a_missed_session_is_not_brought_back():
    assert row(live([(D["mon"], [], "", ""), (D["thu"], [did("wed")], "", "")])[-1]) == "e q e l"            # by a later match
    weeks = live([(SUN_BEFORE, LEGS_HOCKEY, "", ""), *((D[d], LEGS_HOCKEY, "", "") for d in ("tue", "wed", "thu", "fri"))])
    assert {row(w) for w in weeks} == {"q e e l"}                              # nor on the days after its new day


def test_a_fixed_day_set_up_midweek_never_moves_a_run_into_the_past():
    late = [fixed("sat")]
    w = live([(D["mon"], [], "", ""), (D["fri"], late, "", "")])[-1].days()
    assert w[D["fri"]].type == "easy" and w[D["fri"]].eased_from == "long"
    w = live([(D["mon"], [], "", ""), (D["tue"], LEGS_HOCKEY, "mon", "")])[-1].days()
    assert w[D["tue"]].eased_from == "quality" and w[D["mon"]].type == "easy"


def test_a_fixed_day_set_up_in_the_morning_can_still_use_that_day():
    assert row(live([(D["mon"], LEGS_HOCKEY, "", "")])[0]) == "q e e l"
    assert row(live([(D["mon"], LEGS_HOCKEY, "mon", "")])[0]) == "e e e l"      # not when it already has its run


def test_a_record_that_arrives_late_cannot_rewrite_the_past():
    swim = did("mon", "swim", hard=True)
    a, b = live([(D["mon"], [], "", ""), (D["wed"], [swim], "mon tue", "tue")])
    assert row(a) == row(b) == "e q e l" and not b.moved and not b.lost


def test_a_long_run_done_is_not_planned_again():
    others = [Other(SUN_BEFORE, "hockey", planned=True), fixed("mon", "gym", legs=True)]
    w = live([(SUN_BEFORE, others, "", ""), (D["tue"], others, "mon", "")])[-1]
    assert row(w) == "l e q e"
    back = pa.put_back(w, "quality", today=D["tue"], ran={D["mon"]})
    assert row(back) == "l q e e" and row(pa.step(back, others, today=D["tue"], ran={D["mon"]})) == "l q e e"
    gone = live([(SUN_BEFORE, [fixed("sat")], "", ""), (D["fri"], [], "mon tue thu", "tue")])[-1]            # hockey called off
    assert row(gone) == "e q l e"


def test_legs_first_then_the_easy_run_the_coach_asked_for_keeps_the_hard_run():
    plain = [(D["mon"], "easy"), (D["tue"], "quality"), (D["thu"], "easy"), (D["sat"], "long")]
    legs = [did("tue", "gym", legs=True)]
    weeks = live([(D["mon"], [], "", ""), (D["tue"], legs, "mon", ""), (D["wed"], legs, "mon tue", "")], plain)
    assert [row(w) for w in weeks] == ["e q e l", "e e q l", "e e q l"]


def test_the_week_keeps_its_shape_when_the_runners_habit_changes_midweek():
    weeks = {}
    hist = runs(datetime.combine(MON, datetime.min.time(), timezone.utc))
    week(MON, hist, others=LEGS_HOCKEY, weeks=weeks)
    week(D["thu"], [run_on(D["wed"], "easy"), *hist], others=LEGS_HOCKEY, weeks=weeks)
    assert [d for d, _t in weeks[MON].plain] == [d for d, _t in PLAIN]


def test_a_session_that_only_makes_room_says_so():
    got = put([Other(SUN_BEFORE, "hockey", planned=True), fixed("mon", "gym", legs=True)])
    moved = {p.type: d for d, p in got.items() if p.source_day}
    assert moved == {"long": D["mon"], "quality": D["thu"]}
    assert why_text(D["mon"], got[D["mon"]]) == "It makes room for the hard run."
    assert why_text(D["thu"], got[D["thu"]]) == "Tuesday is the day after legs."


def test_put_back_holds_for_that_session_only():
    others = [*LEGS_HOCKEY, fixed("sat")]
    w = live([(SUN_BEFORE, others, "", "")])[0]
    back = pa.step(pa.put_back(w, "quality", today=SUN_BEFORE), others, today=SUN_BEFORE)
    assert back.days()[D["tue"]].type == "quality" and not back.days()[D["tue"]].source_day
    assert back.days()[D["fri"]].type == "easy"                              # the long run still makes way for Saturday
    assert row(pa.step(back, others, today=D["mon"])) == row(back)


def test_no_run_is_moved_onto_a_day_that_already_had_another_sport():
    swim = did("mon", "swim")
    assert row(live([(D["mon"], [*LEGS_HOCKEY, swim], "", "")])[0]) == "e e e l"


def test_before_its_monday_a_week_is_placed_afresh():
    a, b = live([(SUN_BEFORE, LEGS_HOCKEY, "", ""), (SUN_BEFORE, [], "", "")])                # both called off on Sunday
    assert row(a) == "q e e l" and row(b) == "e q e l" and not b.moved


def test_put_back_sends_the_other_session_home_when_it_took_the_day():
    others = [fixed("sat"), Other(D["sun"] + timedelta(days=1), "hockey", planned=True)]
    plain = [(D["fri"], "easy"), (D["sat"], "quality"), (D["sun"], "long")]
    w = live([(SUN_BEFORE, others, "", "")], plain)[0]
    assert row(w) == "e l e"
    assert row(pa.put_back(w, "quality", today=D["thu"])) == "e q l"


def test_put_back_an_eased_run_and_not_one_that_is_over():
    w = live([(D["mon"], [did("mon", "gym", legs=True)], "mon", "")])[0]
    assert row(w) == "e e e l" and row(pa.put_back(w, "quality", today=D["mon"], ran={D["mon"]})) == "e q e l"
    assert pa.put_back(w, "quality", today=D["wed"]) is None
    assert pa.put_back(w, "quality", today=D["tue"], ran={D["tue"]}) is None
    swapped = live([(SUN_BEFORE, LEGS_HOCKEY, "", "")])[0]
    assert pa.put_back(swapped, "quality", today=D["tue"], ran={D["mon"]}) is None       # the hard run was done on Monday


def test_a_swap_never_lands_within_48_hours_of_a_hard_run():
    others = [fixed("mon", "gym", legs=True), fixed("wed")]
    assert types(others) == "q e e l" and types(others, no_hard={D["mon"]: SUN_BEFORE}) == "l e e q"
    # through the week: a hard run last Sunday evening
    sunday = {"start_utc": iso(datetime.combine(SUN_BEFORE, datetime.min.time(), timezone.utc) + timedelta(hours=18)), "zone_id": "UTC",
              "distance_m": 5000, "type": "interval", "zone_min": {}, "feel": None, "true_pace_s_per_km": None}
    w = week(MON, [sunday, *runs(datetime.combine(MON, datetime.min.time(), timezone.utc))], others=others)
    assert [s.type for s in w[:4]] == ["long", "easy", "easy", "quality"]    # kept, on Friday


def test_random_weeks_keep_the_rules():
    rng = random.Random(7)
    shapes = [PLAIN, [(D["mon"], "easy"), (D["wed"], "quality"), (D["fri"], "long")], [(D["sat"], "easy"), (D["sun"], "easy")],
              [(D["fri"], "easy"), (D["sat"], "quality"), (D["sun"], "long")]]
    for _ in range(4000):
        plain = rng.choice(shapes)
        others = [Other(MON + timedelta(days=rng.randrange(-1, 8)), rng.choice(("hockey", "gym", "swim")),
                        hard=rng.random() < .3, planned=True) for _ in range(rng.randrange(5))]
        others = [Other(o.day, o.kind, o.hard, o.kind == "gym" and rng.random() < .5, True) for o in others]
        got = put(others, plain)
        assert list(got) == [d for d, _t in plain]
        at = {p.type: d for d, p in got.items() if p.type != "easy"}
        for t in ("quality", "long"):
            assert sum(p.type == t for p in got.values()) + sum(x == t for p in got.values() for x, _why in p.eased) == \
                sum(x == t for _d, x in plain), (plain, others)
        for t, d in at.items():
            assert not blockers(t, d, others)
        home = {t: d for d, t in plain}
        if len(at) == 2 and abs((home["quality"] - home["long"]).days) > 1:
            assert abs((at["quality"] - at["long"]).days) > 1
        # the same set in any order, and as the days go by, gives the same week
        assert put(others[::-1], plain) == got
        assert all(why_text(d, p) for d, p in got.items() if p.source_day or p.eased_from)
        # only what is in the way moves
        if not any(blockers(t, d, others) for d, t in plain if t != "easy"):
            assert [p.type for p in got.values()] == [t for _d, t in plain]


def run_on(day, typ="tempo", feel=None, hour=7):
    t = datetime.combine(day, datetime.min.time(), timezone.utc) + timedelta(hours=hour)
    return {"start_utc": iso(t), "zone_id": "UTC", "distance_m": 5000, "type": typ, "zone_min": {}, "feel": feel,
            "true_pace_s_per_km": 330 if typ == "tempo" else None}


def runs(until: datetime, long_day=4):
    """Four weeks on Mon, Tue, Thu, Fri; Tuesdays are tempos."""
    out = []
    for back, (off, typ, m) in itertools.product(range(5), ((0, "easy", 5000), (1, "tempo", 5000), (3, "easy", 5000), (long_day, "long", 6500))):
        t = datetime.combine(MON - timedelta(days=7 * back) + timedelta(days=off), datetime.min.time(), timezone.utc) + timedelta(hours=7)
        if t < until:
            out.append({"start_utc": iso(t), "zone_id": "UTC", "distance_m": m, "type": typ, "zone_min": {}, "feel": None,
                        "true_pace_s_per_km": 330 if typ == "tempo" else None})
    return sorted(out, key=lambda r: r["start_utc"], reverse=True)


def week(today, hist=None, **k):
    now = datetime.combine(today, datetime.min.time(), timezone.utc) + timedelta(hours=6)
    return dw.build_week(hist if hist is not None else runs(now), memory={"runs_per_week": "4"}, zone_id="UTC", today=today,
                         now=now, **k)


def test_without_other_sports_the_week_is_the_old_one():
    assert [(s.day, s.type, s.around) for s in week(MON)[:4]] == [(d, t, None) for d, t in PLAIN]
    assert week(MON, others=[fixed("mon", "swim")]) == week(MON)


def test_build_week_carries_distance_name_and_reason_to_the_new_day():
    others = [fixed("mon", "gym", legs=True), fixed("wed")]
    w = week(MON, others=others)
    plain = week(MON)
    assert [s.type for s in w[:4]] == ["quality", "easy", "easy", "long"]
    assert (w[0].name, w[0].distance_m, w[0].pace_lo_s) == (plain[1].name, plain[1].distance_m, plain[1].pace_lo_s)
    assert w[0].around.source_day == D["tue"] and w[1].around is None
    assert w[1].distance_m == plain[0].distance_m
    assert len(w) == len(plain)


def test_the_plan_does_not_wander_as_the_week_goes_on():
    hist = runs(datetime.combine(MON, datetime.min.time(), timezone.utc))
    for ran in ([], [run_on(MON)], [run_on(MON, feel="right")]):              # missed: not caught up; run: not run twice
        weeks = {}
        week(SUN_BEFORE, hist, others=LEGS_HOCKEY, weeks=weeks)
        for day in ("tue", "wed", "thu"):
            this_week = [s for s in week(D[day], [*ran, *hist], others=LEGS_HOCKEY, weeks=weeks) if s.day <= D["sun"]]
            assert "quality" not in [s.type for s in this_week], (day, ran)
            assert this_week[-1].type == "long"


def test_a_hard_run_just_before_a_swapped_day_moves_it_again_with_its_reason():
    a, b = live([(MON - timedelta(days=3), LEGS_HOCKEY, "", "")])[0], None
    b = pa.step(a, LEGS_HOCKEY, today=D["mon"], no_hard={D["mon"]: MON - timedelta(days=2)})
    assert row(a) == "q e e l" and b.at["quality"] != D["mon"]
    day = b.at["quality"]
    assert day is None or "You did a hard run on Saturday." in why_text(day, b.days()[day])
    if day is None:
        assert "You did a hard run on Saturday." in why_text(D["mon"], b.days()[D["mon"]])


def test_undo_of_the_long_run_keeps_the_hard_run_away_from_it():
    others = [Other(SUN_BEFORE, "hockey", planned=True), fixed("mon", "gym", legs=True)]
    w = live([(SUN_BEFORE, others, "", "")])[0]
    assert row(w) == "l e q e"
    back = pa.step(pa.put_back(w, "long", today=D["mon"]), others, today=D["mon"])
    assert back.at["long"] == D["fri"] and back.at["quality"] not in (D["thu"], D["fri"])
    assert back.at["quality"] is not None or "quality" in {p.eased_from for p in back.days().values()}


def test_undo_never_drops_the_other_run_without_a_word():
    w = pa.Week(tuple(PLAIN), {"quality": D["fri"], "long": None}, moved={"quality": pa.Placed("quality", D["tue"], D["tue"], (did("mon"),))},
                lost={"long": (D["fri"], (fixed("sat"),))})
    back = pa.put_back(w, "long", today=D["wed"])
    assert back.at == {"quality": None, "long": D["fri"]}                      # Tuesday is over, Friday holds the long run
    assert why_text(D["fri"], back.days()[D["fri"]]) == "No hard run. There is no other day for it this week."


def test_a_run_replaced_by_his_own_does_not_return_when_the_sport_is_gone():
    plain = [(D["mon"], "easy"), (D["wed"], "easy"), (D["fri"], "quality"), (D["sun"], "long")]
    weeks = live([(D["mon"], [fixed("sat")], "", ""), (D["tue"], [], "mon tue", "tue")], plain)     # live() steps twice
    assert [row(w) for w in weeks] == ["e q e l", "e e e l"]


def test_two_swapped_runs_go_home_together():
    others = [Other(SUN_BEFORE, "hockey", planned=True), fixed("mon", "gym", legs=True)]
    a, b = live([(SUN_BEFORE, others, "", ""), (D["mon"], others[:1], "", "")])
    assert row(a) == "l e q e" and row(b) == "e q e l" and not b.moved


def test_two_runs_lost_on_one_day_both_keep_their_reason():
    w = pa.Week(tuple(PLAIN), {"quality": None, "long": None}, lost={"quality": (D["fri"], (did("thu"),)), "long": (D["fri"], (fixed("sat"),))})
    assert pa.loads(w.dumps()) == w
    assert why_text(D["fri"], w.days()[D["fri"]]) == ("No hard run. Friday is the day after hockey. "
                                                       "No long run. Friday is the day before hockey.")


@pytest.mark.parametrize("bad", ["", "{}", "[]", "null", '{"v": 0}', '{"v": 1}', '{"v": 1, "plain": 3, "at": {}, "moved": {}, "lost": {}, "keep": []}'])
def test_a_stored_week_that_is_not_ours_is_refused(bad):
    with pytest.raises((ValueError, KeyError, TypeError)):
        pa.loads(bad)


def test_a_lost_run_comes_back_when_the_match_is_called_off():
    weeks = live([(D["mon"], [], "", ""), (D["thu"], [fixed("sat")], "mon tue thu", "tue"), (D["thu"], [], "mon tue thu", "tue")])
    assert [row(w) for w in weeks] == ["e q e l", "e q e e", "e q e l"] and not weeks[-1].lost


def test_a_run_does_not_come_back_to_tonight():
    w = live([(D["mon"], [], "", ""), (D["tue"], [fixed("wed")], "mon", "")])[-1]
    assert w.days()[D["tue"]].eased_from == "quality"
    kept = pa.step(w, [], today=D["tue"], ran={D["mon"]}, late=True)
    assert kept.days()[D["tue"]].eased_from == "quality"
    assert pa.step(w, [], today=D["tue"], ran={D["mon"]}).days()[D["tue"]].type == "quality"      # by day it does


def test_a_moved_run_goes_home_when_the_match_is_called_off():
    a, b = live([(D["mon"], [fixed("sat")], "", ""), (D["tue"], [], "mon", "")])
    assert row(a) == "e q l e" and row(b) == "e q e l" and not b.moved


def test_a_moved_run_that_was_done_does_not_go_home():
    w = live([(D["mon"], [fixed("sat")], "", ""), (D["thu"], [], "mon tue thu", "tue")])[-1]
    assert row(w) == "e q l e"


def test_one_call_is_enough_when_one_move_frees_the_other_day():
    legs = fixed("mon", "gym", legs=True)
    live([(D["mon"], [fixed("mon")], "", ""), (D["tue"], [fixed("mon"), legs], "mon", ""),
          (D["tue"], [fixed("mon"), legs, fixed("fri")], "mon", "")])                                   # live() steps twice


def test_in_the_evening_no_run_is_moved_to_today():
    assert put(LEGS_HOCKEY, today=D["mon"], late=True)[D["tue"]].eased_from == "quality"
    weeks = {}
    now = datetime.combine(MON, datetime.min.time(), timezone.utc) + timedelta(hours=22)
    dw.build_week(monday_history(), memory={"runs_per_week": "4"}, zone_id="UTC", today=MON, now=now, others=LEGS_HOCKEY, weeks=weeks)
    assert weeks[MON].at["quality"] is None and weeks[MON].days()[D["tue"]].eased_from == "quality"


def test_his_own_hard_run_replaces_a_moved_one_and_says_so():
    others = [Other(SUN_BEFORE, "hockey", planned=True), fixed("mon", "gym", legs=True)]
    w = live([(SUN_BEFORE, others, "", ""), (D["wed"], others, "wed", "wed")])[-1]
    assert why_text(D["thu"], w.days()[D["thu"]]) == "No hard run. You did a hard run on Wednesday."


def monday_history():
    return runs(datetime.combine(MON, datetime.min.time(), timezone.utc))


def test_next_week_follows_the_runners_new_habit_until_it_begins():
    nxt = MON + timedelta(days=7)
    weeks = {nxt: pa.new_week([(nxt, "easy"), (nxt + timedelta(days=2), "quality"), (nxt + timedelta(days=6), "long")])}
    week(MON, monday_history(), others=LEGS_HOCKEY, weeks=weeks)
    assert [(d - nxt).days for d, _t in weeks[nxt].plain] == [0, 1, 3, 4]


def test_a_long_run_tapped_hard_is_not_the_weeks_hard_run():
    others, weeks = [Other(SUN_BEFORE, "hockey", planned=True), fixed("mon", "gym", legs=True)], {}
    week(SUN_BEFORE, monday_history(), others=others, weeks=weeks)
    w = week(D["wed"], [run_on(MON, "long", "hard"), *monday_history()], others=others, weeks=weeks)
    assert [s.type for s in w if s.day == D["thu"]] == ["quality"]


def test_a_day_that_had_its_run_gets_no_other_one():
    weeks = {}
    week(MON, [run_on(MON, "easy", hour=1), *monday_history()], others=LEGS_HOCKEY, weeks=weeks)
    assert weeks[MON].at["quality"] is None and weeks[MON].days()[D["tue"]].eased_from == "quality"


def test_put_back_reaches_the_week():
    others = [fixed("mon", "gym", legs=True), fixed("wed")]
    assert [s.type for s in week(MON, others=others, weeks={MON: pa.put_back(pa.step(
        pa.new_week(PLAIN), others, today=SUN_BEFORE), "quality", today=SUN_BEFORE)})[:4]] == ["easy", "quality", "easy", "long"]


@pytest.mark.parametrize("seed", range(4))
def test_day_by_day_no_second_hard_or_long_run_and_no_loss_is_silent(seed):
    """As it is used: the week is worked out every morning and after every record, runs are done or missed, sessions come in
    late or not as planned, fixed days come and go, a move is put back now and then."""
    rng = random.Random(seed)
    start = runs(datetime.combine(MON, datetime.min.time(), timezone.utc))
    for _ in range(60):
        slots, seen, hist, weeks, done, told = [], [], list(start), {}, [], set()
        for i in range(-1, 7):
            today = MON + timedelta(days=i)
            if rng.random() < .35:
                kind = rng.choice(("hockey", "gym"))
                slots.append(Other(MON + timedelta(days=rng.randrange(-1, 8)), kind, legs=kind == "gym", planned=True))
            if slots and rng.random() < .1:
                slots.pop()
            if rng.random() < .3:
                seen.append(Other(today - timedelta(days=rng.randrange(3)), "gym", legs=True, done=True))
            before = weeks.get(MON)
            w = week(today, hist, others=[*slots, *seen], weeks=weeks)
            if before and i >= 0:                                              # days gone by are as they were
                old, new = before.days(), weeks[MON].days()
                assert all(new[d].type == old[d].type for d in new if d < today)
            if rng.random() < .15:
                back = pa.put_back(weeks[MON], rng.choice(("quality", "long")), today=max(today, MON),
                                   ran={x for x, _t in done}) if MON in weeks else None
                weeks.update({MON: back} if back else {})
                w = week(today, hist, others=[*slots, *seen], weeks=weeks)
            assert all(why_text(d, p) for d, p in (weeks[MON].days().items() if MON in weeks else ()) if p.source_day or p.eased_from)
            told |= {p.eased_from for p in weeks[MON].days().values()} if MON in weeks else set()
            mine = [s for s in w if s.day == today] if i >= 0 else []
            if mine and rng.random() < .8:
                typ = {"quality": "tempo", "long": "long", "easy": "easy"}[mine[0].type]
                hist.insert(0, {**run_on(today, typ, rng.choice((None, "right"))), "distance_m": mine[0].distance_m})
                done.append((today, typ))
        got = [t for _d, t in done]
        assert got.count("tempo") <= 1 and got.count("long") <= 1, done
        for t in ("quality", "long"):                                         # it was on some day, or he was told why not
            assert MON not in weeks or weeks[MON].at[t] is not None or t in told


@pytest.mark.parametrize("feel", [None, "right"])                            # a run of his own, not one the coach planned
def test_the_weeks_hard_run_done_on_monday_is_not_planned_again_on_thursday(feel):
    others = [Other(SUN_BEFORE, "hockey", planned=True), fixed("mon", "gym", legs=True)]
    hist = runs(datetime.combine(MON, datetime.min.time(), timezone.utc))
    weeks = {}
    assert [s.day for s in week(SUN_BEFORE, hist, others=others, weeks=weeks) if s.type == "quality" and s.day >= MON][0] == D["thu"]
    later = week(D["thu"], [run_on(MON, feel=feel), *hist], others=others, weeks=weeks)
    left = [s.type for s in later if s.day <= D["sun"]]
    assert ("quality" in left) == (feel == "right")                           # "right": he says it was no hard run
