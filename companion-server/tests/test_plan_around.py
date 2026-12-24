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


def types(others, **k):
    return " ".join(p.type[0] for _d, p in sorted(place(PLAIN, others, **k).items()))


def test_the_week_on_the_card_swaps_monday_and_tuesday():
    got = place(PLAIN, [fixed("mon", "gym", legs=True), fixed("wed"), fixed("sat", "swim")])
    assert [got[d].type for d, _t in PLAIN] == ["quality", "easy", "easy", "long"]
    assert got[D["mon"]].source_day == D["tue"]
    assert why_text(D["tue"], got[D["mon"]].why) == "Tuesday is the day after legs and the day before hockey."


@pytest.mark.parametrize("others", [
    [], [fixed("mon", "gym")], [fixed("mon", "swim"), fixed("thu", "walk")], [did("mon", "gym")], [fixed("sun")]])
def test_light_sessions_and_a_far_match_change_nothing(others):
    assert types(others) == "e q e l"


def test_saturday_hockey_moves_the_long_run_to_thursday():
    got = place(PLAIN, [fixed("sat")])
    assert types([fixed("sat")]) == "e q l e" and got[D["thu"]].source_day == D["fri"]


def test_anything_marked_hard_counts_like_hockey():
    assert types([fixed("wed", "swim", hard=True)]) == types([fixed("wed")]) == "q e e l"


def test_no_swap_that_works_makes_it_easy_and_says_what_it_was():
    others = [fixed("sat"), fixed("wed"), Other(D["mon"] - timedelta(days=1), "hockey", planned=True)]
    got = place(PLAIN, others)
    assert [got[d].type for d, _t in PLAIN] == ["easy", "easy", "long", "easy"]
    assert got[D["tue"]].eased_from == "quality"
    assert why_text(D["tue"], got[D["tue"]].eased_why) == "Tuesday is the day before hockey."


def test_a_lost_hard_run_is_still_named_when_the_long_run_takes_its_day():
    plain = [(D["fri"], "easy"), (D["sat"], "quality"), (D["sun"], "long")]
    got = place(plain, [fixed("sat"), Other(D["sun"] + timedelta(days=1), "hockey", planned=True)])
    assert got[D["sat"]].type == "long" and got[D["sat"]].source_day == D["sun"]
    assert got[D["sat"]].eased_from == "quality" and got[D["sat"]].eased_why


def test_an_unplanned_legs_day_eases_tuesday_and_never_puts_hard_beside_long():
    got = place(PLAIN, [did("mon", "gym", legs=True)])
    assert [got[d].type for d, _t in PLAIN] == ["easy", "easy", "easy", "long"]
    assert got[D["tue"]].eased_from == "quality"


def test_legs_before_the_run_on_the_same_day_but_not_after_it():
    others = [fixed("mon", "gym", legs=True), fixed("wed")]
    assert types(others) == "q e e l"
    assert types([*others, did("mon", "gym", legs=True)]) == "e e e l"                     # the gym came first
    done = {(D["mon"], "quality")}
    assert types([*others, did("mon", "gym", legs=True)], run_done=done) == "q e e l"      # the run came first


def test_a_missed_hard_run_is_not_brought_back_by_a_later_match():
    assert types([did("wed")]) == "e q e l"


def test_put_back_holds_for_that_session_only():
    others = [fixed("mon", "gym", legs=True), fixed("wed"), fixed("sat")]
    assert types(others, keep={D["tue"]})[2] == "q"
    assert place(PLAIN, others, keep={D["tue"]})[D["fri"]].type == "easy"      # the long run still makes room


def test_random_weeks_keep_the_rules():
    rng = random.Random(7)
    shapes = [PLAIN, [(D["mon"], "easy"), (D["wed"], "quality"), (D["fri"], "long")], [(D["sat"], "easy"), (D["sun"], "easy")],
              [(D["fri"], "easy"), (D["sat"], "quality"), (D["sun"], "long")]]
    for _ in range(4000):
        plain = rng.choice(shapes)
        others = [Other(MON + timedelta(days=rng.randrange(-1, 8)), rng.choice(("hockey", "gym", "swim")),
                        hard=rng.random() < .3, planned=True) for _ in range(rng.randrange(5))]
        others = [Other(o.day, o.kind, o.hard, o.kind == "gym" and rng.random() < .5, True) for o in others]
        got = place(plain, others)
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
        assert place(plain, others[::-1]) == got
        # only what is in the way moves
        if not any(blockers(t, d, others) for d, t in plain if t != "easy"):
            assert [p.type for p in got.values()] == [t for _d, t in plain]


def runs(until: datetime):
    """Four weeks on Mon, Tue, Thu, Fri; Tuesdays are tempos."""
    out = []
    for back, (off, typ, m) in itertools.product(range(5), ((0, "easy", 5000), (1, "tempo", 5000), (3, "easy", 5000), (4, "long", 6500))):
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
    assert week(MON, others=(), keep={D["tue"]}) == week(MON)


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
