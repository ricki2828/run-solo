"""The week around other sports: his real run days (Mon, Tue, Thu, Fri), made-up gym and hockey."""
import itertools
import random
from datetime import date, datetime, timedelta, timezone

import pytest

from companion import default_week as dw
from companion.plan_around import Other, blockers, place, why_text
from companion.timeutil import iso

MON = date(2026, 12, 28)
D = {n: MON + timedelta(days=i) for i, n in enumerate(("mon", "tue", "wed", "thu", "fri", "sat", "sun"))}
PLAIN = [(D["mon"], "easy"), (D["tue"], "quality"), (D["thu"], "easy"), (D["fri"], "long")]


def fixed(day, kind="hockey", **k):
    return Other(D[day], kind, planned=True, **k)


def did(day, kind="hockey", **k):
    return Other(D[day], kind, done=True, **k)


SUN_BEFORE = MON - timedelta(days=1)


def put(others, plain=PLAIN, today=MON, **k):
    return place(plain, others, today=today, **k)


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
    assert why_text(D["tue"], got[D["tue"]]) == "No hard run: Tuesday is the day before hockey."


def test_a_lost_hard_run_is_still_named_when_the_long_run_takes_its_day():
    plain = [(D["fri"], "easy"), (D["sat"], "quality"), (D["sun"], "long")]
    got = put(plain=plain, others=[fixed("sat"), Other(D["sun"] + timedelta(days=1), "hockey", planned=True)])
    assert got[D["sat"]].type == "long" and got[D["sat"]].source_day == D["sun"]
    assert got[D["sat"]].eased_from == "quality" and got[D["sat"]].eased_why


def test_an_unplanned_legs_day_eases_tuesday_and_never_puts_hard_beside_long():
    got = put([did("mon", "gym", legs=True)], today=D["mon"])
    assert [got[d].type for d, _t in PLAIN] == ["easy", "easy", "easy", "long"]
    assert got[D["tue"]].eased_from == "quality"


def test_no_long_run_the_day_after_legs():
    got = put([did("thu", "gym", legs=True)], today=D["thu"])
    assert got[D["fri"]].type == "easy" and got[D["fri"]].eased_from == "long"
    assert why_text(D["fri"], got[D["fri"]]) == "No long run: Friday is the day after legs."


def test_legs_before_the_run_on_the_same_day_but_not_after_it():
    others = [fixed("mon", "gym", legs=True), fixed("wed")]
    after = [Other(D["mon"], "gym", legs=True, planned=True, done=True), fixed("wed")]
    assert types(others) == "q e e l"
    assert types(after) == "e e e l"                                        # the gym came first
    assert types(after, hard_done={D["mon"]}) == "q e e l"                  # the run came first


@pytest.mark.parametrize("record", ["one row", "two rows"])
@pytest.mark.parametrize("day", ["mon", "tue", "wed", "thu", "fri"])
def test_a_hard_run_done_on_its_new_day_is_not_planned_again(record, day):
    gym = ([Other(D["mon"], "gym", legs=True, planned=True, done=True)] if record == "one row" else
           [fixed("mon", "gym", legs=True), did("mon", "gym", legs=True)])
    got = put([*gym, fixed("wed")], today=D[day], hard_done={D["mon"]})
    assert [got[d].type for d, _t in PLAIN] == ["quality", "easy", "easy", "long"]


def test_a_hard_run_on_any_day_of_the_week_is_the_weeks_hard_run():
    for ran in ("mon", "wed"):                                              # Wednesday is not one of the plan's days
        got = put([Other(SUN_BEFORE, "hockey", done=True), did("mon", "gym", legs=True)], today=D["thu"], hard_done={D[ran]})
        assert "quality" not in [p.type for d, p in got.items() if d > D["mon"]]


def test_a_missed_session_is_not_brought_back():
    assert types([did("wed")], today=D["thu"]) == "e q e l"                  # by a later match
    others = [fixed("mon", "gym", legs=True), fixed("wed")]
    for day in ("tue", "wed", "thu", "fri"):                                # nor on the days after its new day
        assert types(others, today=D[day]) == "q e e l"


def test_a_fixed_day_set_up_midweek_never_moves_a_run_into_the_past():
    late = Other(D["sat"], "hockey", planned=True, known_from=D["fri"])
    got = put([late], today=D["fri"])
    assert got[D["fri"]].type == "easy" and got[D["fri"]].eased_from == "long"
    assert [put([late], today=D[x])[D["fri"]].type for x in ("mon", "wed")] == ["long", "long"]     # not known yet
    legs = [Other(D["mon"], "gym", legs=True, planned=True, known_from=D["tue"]),
            Other(D["wed"], "hockey", planned=True, known_from=D["tue"])]
    got = put(legs, today=D["tue"])
    assert got[D["tue"]].eased_from == "quality" and got[D["mon"]].type == "easy"


def test_a_session_that_only_makes_room_says_so():
    got = put([Other(SUN_BEFORE, "hockey", planned=True), fixed("mon", "gym", legs=True)])
    moved = {p.type: d for d, p in got.items() if p.source_day}
    assert moved == {"long": D["mon"], "quality": D["thu"]}
    assert why_text(D["mon"], got[D["mon"]]) == "It makes room for the hard run."
    assert why_text(D["thu"], got[D["thu"]]) == "Tuesday is the day after legs."


def test_put_back_holds_for_that_session_only():
    others = [fixed("mon", "gym", legs=True), fixed("wed"), fixed("sat")]
    got = put(others, keep={(D["tue"], "quality")})
    assert got[D["tue"]].type == "quality"
    assert got[D["fri"]].type == "easy"                                     # the long run still makes way for Saturday
    assert types(others, keep={(D["tue"], "long")}) == types(others)        # another session's undo is not this one's


def test_a_swap_never_lands_within_48_hours_of_a_hard_run():
    others = [fixed("mon", "gym", legs=True), fixed("wed")]
    assert types(others) == "q e e l" and types(others, no_hard={D["mon"]}) == "l e e q"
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
            assert sum(p.type == t for p in got.values()) + sum(p.eased_from == t for p in got.values()) == \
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
    assert week(MON, others=(), keep={(D["tue"], "quality")}) == week(MON)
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
    others = [fixed("mon", "gym", legs=True), fixed("wed")]
    hist = runs(datetime.combine(MON, datetime.min.time(), timezone.utc))
    hard_monday = {"start_utc": iso(datetime.combine(MON, datetime.min.time(), timezone.utc) + timedelta(hours=7)), "zone_id": "UTC",
                   "distance_m": 5000, "type": "tempo", "zone_min": {}, "feel": None, "true_pace_s_per_km": 330}
    for ran in ([], [hard_monday]):                          # missed Monday: not caught up; run on Monday: not run twice
        for day in ("tue", "wed", "thu"):
            this_week = [s for s in week(D[day], [*ran, *hist], others=others) if s.day <= D["sun"]]
            assert "quality" not in [s.type for s in this_week], (day, ran)
            assert this_week[-1].type == "long"


def test_put_back_reaches_the_week():
    others = [fixed("mon", "gym", legs=True), fixed("wed")]
    assert [s.type for s in week(MON, others=others, keep={(D["tue"], "quality")})[:4]] == ["easy", "quality", "easy", "long"]


def test_day_by_day_no_week_ever_holds_two_hard_runs_and_no_loss_is_silent():
    """The app as it is used: every morning the week is worked out again, the runner does or misses the run."""
    rng = random.Random(11)
    start = runs(datetime.combine(MON, datetime.min.time(), timezone.utc))
    for _ in range(250):
        fixed_days = [Other(MON + timedelta(days=rng.randrange(-1, 7)), rng.choice(("hockey", "gym")), planned=True,
                            known_from=rng.choice((None, MON + timedelta(days=rng.randrange(5))))) for _ in range(rng.randrange(3))]
        fixed_days = [Other(o.day, o.kind, False, o.kind == "gym", True, o.known_from) for o in fixed_days]
        extra = [Other(MON + timedelta(days=rng.randrange(6)), "gym", legs=True, done=True) for _ in range(rng.randrange(2))]
        hist, hard, told, planned_hard = list(start), 0, False, 0
        for i in range(7):
            today = MON + timedelta(days=i)
            w = [s for s in week(today, hist, others=[*fixed_days, *(o for o in extra if o.day < today)]) if s.day <= D["sun"]]
            told = told or any(s.around and s.around.eased_from == "quality" for s in w)
            planned_hard += any(s.type == "quality" for s in w)
            mine = [s for s in w if s.day == today]
            if mine and rng.random() < .8:
                typ = {"quality": "tempo", "long": "long", "easy": "easy"}[mine[0].type]
                hard += typ == "tempo"
                t = datetime.combine(today, datetime.min.time(), timezone.utc) + timedelta(hours=7)
                hist.insert(0, {"start_utc": iso(t), "zone_id": "UTC", "distance_m": mine[0].distance_m, "type": typ, "zone_min": {},
                                "feel": rng.choice((None, "right")), "true_pace_s_per_km": 330 if typ == "tempo" else None})
        assert hard <= 1
        assert planned_hard or told, (fixed_days, extra)


@pytest.mark.parametrize("feel", [None, "right"])                            # "right" is not a hard day, but it was the tempo
def test_the_weeks_hard_run_done_on_monday_is_not_planned_again_on_thursday(feel):
    others = [Other(SUN_BEFORE, "hockey", planned=True), fixed("mon", "gym", legs=True)]
    hist = runs(datetime.combine(MON, datetime.min.time(), timezone.utc))
    assert [s.day for s in week(MON, hist, others=others) if s.type == "quality"][0] == D["thu"]
    later = week(D["thu"], [run_on(MON, feel=feel), *hist], others=others)
    assert "quality" not in [s.type for s in later if s.day <= D["sun"]]


def test_an_easy_run_instead_of_the_hard_one_uses_up_that_day():
    plain = [(D["mon"], "easy"), (D["tue"], "quality"), (D["thu"], "easy"), (D["sat"], "long")]
    legs = [did("tue", "gym", legs=True)]
    assert put(legs, plain, today=D["tue"])[D["thu"]].type == "quality"      # not run yet, legs came first: it moves
    assert put(legs, plain, today=D["wed"], ran={D["tue"]})[D["thu"]].type == "easy"
    hist = runs(datetime.combine(MON, datetime.min.time(), timezone.utc), long_day=5)
    assert week(D["wed"], hist, others=legs)[0].type == "quality"
    assert week(D["wed"], [run_on(D["tue"], "easy"), *hist], others=legs)[0].type == "easy"
