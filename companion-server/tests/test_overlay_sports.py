"""Other sports for the coach, the input half: new kinds, gym sessions sent by Gym itself, fixed days with a kind, and "it did
not happen". Synthetic values. FROZEN is Tuesday 2026-11-24 10:00 UTC."""
import sqlite3
from datetime import timedelta

import pytest
from fastapi.testclient import TestClient

from companion import db
from companion.timeutil import iso
from conftest import auth, enrol
from test_overlay import enrol_app, frozen_clock, mk, now_utc, on, q  # noqa: F401  (fixtures)
from test_overlay_activities import add, add_run, entry, read, week_slots

SLOTS = {"slots": [{"slot_id": "legs", "weekday": 0, "time": "18:00", "title": "Gym", "kind": "gym", "legs": True},
                   {"slot_id": "match", "weekday": 6, "time": "11:00", "title": "Match", "match": True, "kind": "hockey"}]}
SUN, MON = "fx-match-20261122", "fx-legs-20261123"


def client(tmp_path, fakes, flag):
    c = TestClient(mk(tmp_path, fakes, coach_sports=flag))
    c.__enter__()
    c.svc = c.app.state.svc
    c.token = enrol(c)
    c.uid = q(c, "SELECT id FROM users")[0]["id"]
    on(c)
    c.hub, c.gym = enrol_app(c, "health"), enrol_app(c, "gym")
    return c


@pytest.fixture
def sc(tmp_path, fakes):
    c = client(tmp_path, fakes, True)
    yield c
    c.__exit__(None, None, None)


@pytest.fixture
def off(tmp_path, fakes):
    c = client(tmp_path, fakes, False)
    yield c
    c.__exit__(None, None, None)


def gym(c, op="gym-0001", hours_ago=5, minutes=60, token=None, **over):
    start = now_utc() - timedelta(hours=hours_ago)
    body = {"start": iso(start), "end": iso(start + timedelta(minutes=minutes)), "legs": True, **over}
    return c.put(f"/v1/gym/session/{op}", json=body, headers=auth(token or c.gym))


def slots(c, body=SLOTS):
    return c.put("/v1/overlay/fixed-slots", json=body, headers=auth(c.hub))


def missed(c, slot_id, value=True):
    return c.put("/v1/overlay/slot-missed", json={"slot_id": slot_id, "missed": value}, headers=auth(c.hub)).json()


def caps(c):
    return c.get("/v1/overlay", headers=auth(c.hub)).json()["caps"]


def test_switched_off_nothing_new_is_taken_or_stored(off):
    assert caps(off) == {"plan_ownership": True}
    assert add(off, entry("op-swim-01", 3, kind="swim")).json() == {"status": "rejected", "reason": "kind"}
    assert gym(off).status_code == 404
    assert missed(off, SUN) == {"status": "rejected", "reason": "off"}
    assert add(off, entry("op-walk-01", 3, hard=True)).json() == {"status": "applied"}
    assert slots(off).json() == {"status": "ok", "slots": 2}
    assert q(off, "SELECT op_id, hard, legs FROM overlay_activities") == [{"op_id": "op-walk-01", "hard": None, "legs": None}]
    assert {(r["kind"], r["hard"], r["legs"]) for r in q(off, "SELECT * FROM overlay_fixed_slots")} == {(None, None, None)}


def test_the_new_kinds_and_words_are_stored(sc):
    assert caps(sc)["coach_sports"] is True
    for i, (kind, over) in enumerate((("gym", {"legs": True}), ("swim", {"hard": False}), ("football", {"hard": True}))):
        assert add(sc, entry(f"op-new-0{i}", 3 + 2 * i, kind=kind, **over)).json() == {"status": "applied"}
    assert [(r["kind"], r["hard"], r["legs"], r["owner_app"]) for r in q(sc, "SELECT * FROM overlay_activities ORDER BY op_id")] == [
        ("gym", None, 1, "health"), ("swim", 0, None, "health"), ("football", 1, None, "health")]
    assert all(s["strain"] > 0 and s["estimated"] for s in read(sc)["sessions"])
    assert add(sc, entry("op-bad-001", 3, kind="swim", legs=True)).status_code == 422
    assert slots(sc, {"slots": [{**SLOTS["slots"][1], "legs": True}]}).status_code == 422


def test_a_gym_session_is_stored_replaced_and_deleted_for_good(sc):
    assert gym(sc).json() == {"status": "applied"}
    assert gym(sc, legs=False, hard=True, minutes=90).json() == {"status": "applied"}
    rows = q(sc, "SELECT kind, source, legs, hard, owner_app, avg_hr FROM overlay_activities")
    assert rows == [{"kind": "gym", "source": "gym", "legs": 0, "hard": 1, "owner_app": "gym", "avg_hr": None}]
    s = read(sc)["sessions"][0]
    assert (s["source"], s["kind"], s["op_id"], s["strain"]) == ("gym", "gym", None, 7.5)
    assert sc.delete("/v1/gym/session/gym-0001", headers=auth(sc.gym)).json() == {"status": "deleted"}
    assert gym(sc).json() == {"status": "deleted"} and read(sc)["sessions"] == []
    assert q(sc, "SELECT start_utc, legs, hard FROM overlay_activities") == [{"start_utc": None, "legs": None, "hard": None}]


def test_a_gym_session_outside_the_window_or_with_more_than_times_is_refused(sc):
    assert gym(sc, hours_ago=-1).json() == {"status": "rejected", "reason": "time"}
    assert gym(sc, hours_ago=24 * 37).json() == {"status": "rejected", "reason": "time"}
    assert gym(sc, sets=[1]).status_code == 422 and gym(sc, note="x").status_code == 422
    assert gym(sc, minutes=0).status_code == 422
    assert q(sc, "SELECT * FROM overlay_activities") == []


def test_gym_wins_over_the_bands_copy(sc):
    add(sc, entry("op-auto-01", 5, source="strap_auto", kind="other", strain=4))
    gym(sc)
    assert [s["source"] for s in read(sc)["sessions"]] == ["gym"]


def test_a_gym_delete_counts_while_switched_off(sc):
    gym(sc)
    object.__setattr__(sc.svc.s, "coach_sports", False)
    assert sc.delete("/v1/gym/session/gym-0001", headers=auth(sc.gym)).json() == {"status": "deleted"}
    object.__setattr__(sc.svc.s, "coach_sports", True)
    assert gym(sc).json() == {"status": "deleted"} and read(sc)["sessions"] == []


def test_gym_never_spends_the_hubs_calls(off):
    assert [gym(off).status_code for _ in range(121)][-2:] == [404, 429]
    assert off.get("/v1/overlay", headers=auth(off.hub)).status_code == 200


def test_a_run_inside_a_gym_session_counts_too(sc):
    gym(sc, hours_ago=5, minutes=90)
    add_run(sc, "r-treadmill", 4.8, minutes=20)
    assert sorted(s["source"] for s in read(sc)["sessions"]) == ["gym", "run"] and read(sc)["weeks"][0]["sessions"] == 2


def test_a_confirm_under_a_gym_session_can_still_be_taken_back(sc):
    slots(sc)
    add(sc, entry("op-slot-01", 16, source="slot_confirm", kind="gym", legs=True, slot_id=MON))
    gym(sc, hours_ago=16)
    s = read(sc)["sessions"]
    assert [(x["source"], x["op_id"], x["confirms"]) for x in s] == [("gym", None, [{"op_id": "op-slot-01", "slot_id": MON}])]
    add_run(sc, "r-warmup", 16.2, minutes=30)                                      # starts before the gym session
    assert [("confirms" in x) for x in read(sc)["sessions"]] == [False, True]
    sc.delete("/v1/overlay/activities/op-slot-01", headers=auth(sc.hub))
    assert not any("confirms" in x for x in read(sc)["sessions"])


def test_two_confirms_under_one_gym_session_both_stay():
    from companion.activities import dedupe
    row = lambda src, a, b, op: {"source": src, "start": a, "end": b, "op_id": op, "slot_id": op}   # noqa: E731
    got = dedupe([row("slot_confirm", "10", "11", "a"), row("slot_confirm", "12", "13", "b"), row("gym", "09", "14", None)])
    assert [(x["source"], [k["op_id"] for k in x["confirms"]]) for x in got] == [("gym", ["a", "b"])]


def test_a_start_at_the_edge_of_the_calendar_is_refused(sc):
    edge = {"start": "0001-01-01T00:00:00+14:00", "end": "0001-01-01T01:00:00+14:00"}
    assert gym(sc, **edge).status_code == 422 and add(sc, {**entry("op-edge-01", 3), **edge}).status_code == 422


def test_an_app_touches_only_its_own_rows(sc):
    gym(sc)
    add(sc, entry("op-man-001", 9))
    sc.delete("/v1/overlay/activities/gym-0001", headers=auth(sc.hub))
    sc.delete("/v1/gym/session/op-man-001", headers=auth(sc.gym))
    assert gym(sc, op="op-man-001").json() == {"status": "rejected", "reason": "op_id"}
    assert add(sc, entry("gym-0001", 9)).json() == {"status": "rejected", "reason": "op_id"}
    assert len(read(sc)["sessions"]) == 2
    assert sc.delete("/v1/overlay/app", headers=auth(sc.gym)).json()["gym_sessions"] == 1
    assert [r["op_id"] for r in q(sc, "SELECT op_id FROM overlay_activities")] == ["op-man-001"]


def test_unlinking_health_keeps_the_gym_sessions(sc):
    gym(sc)
    add(sc, entry("op-man-001", 9))
    slots(sc)
    missed(sc, SUN)
    out = sc.delete("/v1/overlay/app", headers=auth(sc.hub)).json()
    assert (out["activities"], out["fixed_slots"], out["slots_missed"]) == (1, 2, 1)
    assert [r["op_id"] for r in q(sc, "SELECT op_id FROM overlay_activities")] == ["gym-0001"]
    assert sc.delete("/v1/overlay/data", headers=auth(sc.token)).status_code == 200
    assert q(sc, "SELECT * FROM overlay_activities") == [] == q(sc, "SELECT * FROM overlay_slot_missed")


def test_a_fixed_day_that_did_not_happen(sc):
    slots(sc)
    assert missed(sc, SUN) == {"status": "applied"} == missed(sc, SUN)
    assert [r["slot_id"] for r in q(sc, "SELECT slot_id FROM overlay_slot_missed")] == [SUN]
    assert missed(sc, SUN, False) == {"status": "applied"} and q(sc, "SELECT * FROM overlay_slot_missed") == []
    assert missed(sc, "fx-match-20261129") == {"status": "applied"}                        # called off in advance
    for bad, why in (("fx-match-20261123", "slot"), ("fx-nope-20261122", "slot"), ("fx-match-20269999", "slot"),
                     ("fx-match-20261220", "time"), ("fx-match-20261018", "time")):
        assert missed(sc, bad) == {"status": "rejected", "reason": why}, bad


def test_a_confirm_and_a_missed_day_exclude_each_other(sc):
    slots(sc)
    missed(sc, MON)
    body = entry("op-slot-01", 16, source="slot_confirm", kind="gym", legs=True, slot_id=MON)    # Monday 18:00
    assert add(sc, body).json() == {"status": "applied"} and q(sc, "SELECT * FROM overlay_slot_missed") == []
    assert missed(sc, MON) == {"status": "rejected", "reason": "slot"}
    assert [s["state"] for s in week_slots(sc, sc.hub)["slots"] if s["slot_id"] == MON] == ["done"]


def test_replacing_the_fixed_days_drops_the_answers_of_the_changed_ones(sc):
    slots(sc)
    missed(sc, SUN)
    missed(sc, MON)
    slots(sc, {"slots": [SLOTS["slots"][0], {**SLOTS["slots"][1], "weekday": 5}]})              # the match is on Saturdays now
    assert [r["slot_id"] for r in q(sc, "SELECT slot_id FROM overlay_slot_missed")] == [MON]


def test_the_export_holds_the_new_fields(sc):
    slots(sc)
    gym(sc)
    missed(sc, SUN)
    with db.ro(sc.svc.s.db_path) as c:
        out = sc.svc.overlay.export(c, sc.uid)
    assert (out["activities"][0]["legs"], out["activities"][0]["owner_app"]) == (1, "gym")
    assert {s["kind"] for s in out["fixed_slots"]} == {"gym", "hockey"} and out["slots_missed"][0]["slot_id"] == SUN


def test_an_old_activity_table_is_widened_once_and_keeps_its_rows(tmp_path):
    path, old = str(tmp_path / "old.db"), db.SCHEMA
    for table, narrow, wide in db._WIDEN_CHECKS:
        if table == "overlay_activities":
            assert wide in old
            old = old.replace(wide, narrow)
    for line in ("  hard INTEGER, ", "  legs INTEGER, ", "  owner_app TEXT NOT NULL DEFAULT 'health'", "  kind TEXT, hard INTEGER, legs INTEGER,"):
        assert old.count("\n" + line) == 1, line
        a = old.index("\n" + line)
        old = old[:a] + old[old.index("\n", a + 1):]
    c = sqlite3.connect(path)
    c.executescript(old)
    c.execute("INSERT INTO users (id, channel, chat_ref, created_at) VALUES ('u_old','telegram','1','2026-01-01T00:00:00Z')")
    c.execute("INSERT INTO overlay_activities (user_id, op_id, start_utc, end_utc, kind, source, strain, estimated, created_at) "
              "VALUES ('u_old','op-old-01','2026-01-01T00:00:00Z','2026-01-01T01:00:00Z','hockey','manual',9,0,'t')")
    c.execute("INSERT INTO overlay_fixed_slots (user_id, slot_id, weekday, time, title, updated_at) VALUES ('u_old','fx-a',1,'07:00','x','t')")
    c.commit()
    c.close()
    db.init(path)
    db.init(path)
    with db.tx(path) as c:
        r = dict(c.execute("SELECT kind, strain, hard, legs, owner_app FROM overlay_activities").fetchone())
        assert r == {"kind": "hockey", "strain": 9.0, "hard": None, "legs": None, "owner_app": "health"}
        assert c.execute("SELECT kind FROM overlay_fixed_slots").fetchone()["kind"] is None
        c.execute("INSERT INTO overlay_activities (user_id, op_id, start_utc, end_utc, kind, source, strain, estimated, created_at) "
                  "VALUES ('u_old','op-new-01','a','b','gym','gym',9,0,'t')")
        with pytest.raises(sqlite3.IntegrityError):
            c.execute("INSERT INTO overlay_activities (user_id, op_id, created_at) VALUES ('u_old','op-new-02','t')")
        c.execute("DELETE FROM users")
        assert c.execute("SELECT COUNT(*) FROM overlay_activities").fetchone()[0] == 0           # the cascade survived the rebuild


def test_the_hub_reads_its_fixed_days_back_as_it_sent_them(sc):
    slots = [{"slot_id": "legs", "weekday": 0, "time": "07:00", "title": "Gym", "match": False, "kind": "gym", "hard": False, "legs": True},
             {"slot_id": "match", "weekday": 6, "time": "11:00", "title": "Hockey match", "match": True, "kind": "hockey"},
             {"slot_id": "old", "weekday": 6, "time": "12:00", "title": "No sport said"}]
    assert sc.put("/v1/overlay/fixed-slots", json={"slots": slots}, headers=auth(sc.hub)).status_code == 200
    assert missed(sc, SUN)["status"] == "applied"
    got = sc.get("/v1/overlay", headers=auth(sc.hub)).json()["fixed_slots"]
    assert [{k: v for k, v in s.items() if k != "missed" and v is not None} for s in got] == [
        slots[0], slots[1], {**slots[2], "match": False}]
    assert [s["missed"] for s in got] == [[], ["2026-11-22"], []]
    body = [{k: v for k, v in s.items() if k != "missed" and v is not None} for s in got]
    assert sc.put("/v1/overlay/fixed-slots", json={"slots": body}, headers=auth(sc.hub)).status_code == 200      # and back unchanged
    assert sc.get("/v1/overlay", headers=auth(sc.hub)).json()["fixed_slots"] == got
    assert "fixed_slots" not in sc.get("/v1/overlay", headers=auth(sc.token)).json()                              # not for Run


def test_switched_off_the_hub_reply_has_no_fixed_days(off):
    assert "fixed_slots" not in off.get("/v1/overlay", headers=auth(off.hub)).json()


def test_a_session_moved_to_a_later_day_leaves_the_old_day(sc):
    """The habit score of the day it was first saved on is worked out again too."""
    from datetime import datetime, timezone

    from companion import habit_score as hs
    t = hs.habit_today("UTC", now_utc())
    with db.ro(sc.svc.s.db_path) as c:
        zone = c.execute("SELECT zone_id FROM users").fetchone()["zone_id"]
    noon = lambda d: (now_utc() - datetime(d.year, d.month, d.day, 12, tzinfo=timezone.utc)).total_seconds() / 3600  # noqa: E731
    first, later = t - timedelta(days=3), t - timedelta(days=2)
    day = lambda d: hs.habit_today(zone, datetime(d.year, d.month, d.day, 12, tzinfo=timezone.utc)).isoformat()  # noqa: E731

    def parts():
        with db.ro(sc.svc.s.db_path) as c:
            return {r["day"]: r["parts_json"] for r in c.execute("SELECT day, parts_json FROM habit_score_daily")}
    with db.tx(sc.svc.s.db_path) as c:   # an answer on both days, so that they have a score
        uid = c.execute("SELECT id FROM users").fetchone()["id"]
        for d in (first, later):
            for p, v in (("alcohol", "none"), ("nutrition", "clean"), ("sugar", "none"), ("sleep_night", "great")):
                hs.upsert_entry(c, uid, d, p, v, now_utc(), "health", f"move-{d}-{p}", now_utc())
    assert gym(sc, op="gym-move1", hours_ago=noon(first)).json() == {"status": "applied"}
    before = parts()
    assert gym(sc, op="gym-move1", hours_ago=noon(later)).json() == {"status": "applied"}
    after = parts()
    assert before[day(first)] != after[day(first)], "the old day still has the workout"
    assert after[day(later)] == before[day(first)]
