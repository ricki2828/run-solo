"""The stored habit score follows what an app takes away, and the deck shows it by the habit day (to 04:00), not the calendar day.
Synthetic values. FROZEN is Tuesday 2026-11-24 10:00 UTC."""
import json
from datetime import date, datetime, timedelta, timezone

import pytest

from companion import db, deck_fitness as df, habit_score as hs
from companion.timeutil import iso
from conftest import auth
from test_overlay import frozen_clock, now_utc, q  # noqa: F401  (fixtures)
from test_overlay_activities import add, entry
from test_overlay_sports import gym, sc  # noqa: F401  (fixtures)


def zone(c):
    return q(c, "SELECT zone_id FROM users")[0]["zone_id"]


def answer(c, days_ago):
    day = hs.habit_today(zone(c), now_utc()) - timedelta(days=days_ago)
    edits = [{"op_id": f"op-{p}-{days_ago:04d}", "day": day.isoformat(), "pillar": p, "value": v, "edited_at": iso(now_utc())}
             for p, v in (("nutrition", "clean"), ("sugar", "none"), ("alcohol", "none"))]
    assert c.post("/v1/overlay/habits/v2", json={"edits": edits}, headers=auth(c.hub)).status_code == 200
    return day


def stored(c):
    return {r["day"]: (r["score"], r["status"], json.loads(r["parts_json"]))
            for r in q(c, "SELECT day, score, status, parts_json FROM habit_score_daily")}


def worked_out_fresh(c, first):
    """What the scores are when they are all worked out again now."""
    with db.ro(c.svc.s.db_path) as con:
        got = hs.compute_days_window(con, c.uid, zone(c), first, hs.habit_today(zone(c), now_utc()), now_utc())
    return {d.day.isoformat(): (d.result.score, d.result.status, json.loads(json.dumps(d.result.parts))) for d in got
            if d.result.logged_pillars}


@pytest.mark.parametrize("switched_off", [False, True])
@pytest.mark.parametrize("what", ["gym", "activity", "strain", "sleep"])
def test_scores_follow_when_an_app_deletes_what_it_sent(sc, what, switched_off):  # noqa: F811
    first = answer(sc, 2)
    answer(sc, 1)
    if what == "gym":
        assert gym(sc, hours_ago=48).status_code == 200
    elif what == "activity":
        assert add(sc, entry("op-man-001", 48, kind="hockey")).status_code == 200
    elif what == "strain":
        with db.tx(sc.svc.s.db_path) as c:
            c.execute("INSERT INTO overlay_vitals (user_id, day, metric, owner_app, value, computed_at) VALUES (?,?,'strain','health',18,'t')",
                      (sc.uid, first.isoformat()))
            hs.recompute_from(c, sc.uid, first, now_utc(), zone(sc))
    else:
        assert sc.post("/v1/overlay/measured", json={"day": first.isoformat(), "source": "strap", "computed_at": iso(now_utc()),
                                                     "sleep_min": 300, "sleep_mid_min": 180, "coverage_pct": 99.0},
                       headers=auth(sc.hub)).status_code == 200
    before = stored(sc)
    assert before == worked_out_fresh(sc, first)
    if switched_off:
        assert sc.post("/v1/overlay/off", headers=auth(sc.token)).status_code == 200
    assert sc.delete("/v1/overlay/app", headers=auth(sc.gym if what == "gym" else sc.hub)).status_code == 200
    assert stored(sc) != before
    assert stored(sc) == worked_out_fresh(sc, first)


@pytest.mark.parametrize("hour, want", [(1, "2026-11-22"), (3, "2026-11-22"), (4, None), (12, None)])
def test_the_deck_keeps_last_nights_score_until_the_habit_day_ends(sc, hour, want):  # noqa: F811
    """Before 04:00 on the 24th the habit day is still the 23rd, so the day before is the 22nd."""
    with db.tx(sc.svc.s.db_path) as c:
        c.execute("UPDATE users SET zone_id='UTC'")
        c.execute("INSERT INTO habit_score_daily (user_id, day, formula_v, score, band, status, base_score, alcohol_mult, logged_n, "
                  "total_n, used_neutral_rest, parts_json, computed_at) VALUES (?,'2026-11-22',?,80,'green','final',80,1,5,5,0,'{}','t')",
                  (sc.uid, hs.FORMULA_V))
    now = datetime(2026, 11, 24, hour, tzinfo=timezone.utc)
    got = df.read_fitness(sc.svc.s.db_path, sc.uid, now)
    tile = got["metrics"]["habit_score"]
    assert (tile["value"], tile["as_of"]) == ((80, want) if want else (None, None))
    assert got["day"] == date(2026, 11, 24).isoformat()   # the other figures stay on the calendar day


def put(c, day, score, status="final"):
    with db.tx(c.svc.s.db_path) as con:
        con.execute("INSERT OR REPLACE INTO habit_score_daily (user_id, day, formula_v, score, band, status, base_score, alcohol_mult, "
                    "logged_n, total_n, used_neutral_rest, parts_json, computed_at) VALUES (?,?,?,?,'green',?,80,1,5,5,0,'{}','t')",
                    (c.uid, day, hs.FORMULA_V, score, status))


def trend_of(c, now):
    return df.read_trend(c.svc.s.db_path, c.uid, "habit_score", now)


def test_the_trend_has_today_from_the_first_answer_on(sc):  # noqa: F811
    day = answer(sc, 0).isoformat()
    got = trend_of(sc, now_utc())
    assert [d for d, _ in got["points"]] == [day] and got["live_day"] == got["day"] == day
    assert (got["avg_7d"], got["avg_30d"]) == (None, None)   # today can still change


def test_a_day_without_a_whole_score_is_no_point_and_a_real_zero_is(sc, monkeypatch):  # noqa: F811
    monkeypatch.setattr(hs, "ensure_finalized", lambda *a: None)   # the rows as they stand
    put(sc, "2026-11-20", 0)
    put(sc, "2026-11-21", None, "unlogged")
    put(sc, "2026-11-22", 40, "incomplete")
    got = trend_of(sc, now_utc())
    assert got["points"] == [["2026-11-20", 0]]
    assert (got["live_day"], got["avg_7d"], got["avg_30d"]) == (None, 0, 0)


@pytest.mark.parametrize("hour, day, live", [(3, "2026-11-23", "2026-11-23"), (4, "2026-11-24", None)])
def test_the_trend_uses_the_habit_day_to_0400(sc, monkeypatch, hour, day, live):  # noqa: F811
    monkeypatch.setattr(hs, "ensure_finalized", lambda *a: None)
    with db.tx(sc.svc.s.db_path) as c:
        c.execute("UPDATE users SET zone_id='UTC'")
    put(sc, "2026-11-22", 60)
    put(sc, "2026-11-23", 90, "provisional" if hour < 4 else "final")
    got = trend_of(sc, datetime(2026, 11, 24, hour, tzinfo=timezone.utc))
    assert (got["day"], got["live_day"]) == (day, live)
    assert [v for _, v in got["points"]] == [60, 90]
    assert got["avg_7d"] == (60 if hour < 4 else 75)


def test_switched_off_the_trend_gives_no_score_and_no_average(sc):  # noqa: F811
    put(sc, "2026-11-20", 70)
    answer(sc, 0)
    before, kept = trend_of(sc, now_utc()), stored(sc)
    assert len(before["points"]) == 2
    assert sc.post("/v1/overlay/off", headers=auth(sc.token)).status_code == 200
    off = trend_of(sc, now_utc())
    assert (off["points"], off["live_day"], off["avg_7d"], off["avg_30d"]) == ([], None, None, None)
    assert stored(sc) == kept
    assert sc.put("/v1/overlay", headers=auth(sc.token)).status_code == 200
    assert trend_of(sc, now_utc()) == before
