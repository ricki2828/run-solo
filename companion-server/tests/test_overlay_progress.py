"""Health Supreme's daily Progress score on the server (fitness-score-link plan, phase 1). Synthetic values only.

Part 1, the rollback prep: the overlay_progress table goes with every delete (the whole overlay switch-off, the hub's app
delete, DELETE /v1/me, the idle purge, the user row's cascade), is exported and is in the nightly backup, before any route
writes it. So a later rollback to this release never leaves score rows behind.

Part 2: PUT /v1/overlay/progress (the hub only) and `progress` in GET /v1/overlay (today only, with a week-on-week delta)."""
import json
import os
import sqlite3
from datetime import timedelta

import pytest

from companion import backup, db
from companion.timeutil import iso
from companion.timeutil import now_utc as real_now
from conftest import auth
from test_overlay import enrol_app, frozen_clock, now_utc, oc, on, q, today_of  # noqa: F401  (fixtures)


@pytest.fixture
def hub(oc):
    on(oc)
    oc.hub = enrol_app(oc, "health")
    return oc


def insert(c, day, score=73, parts=3, of=3, formula_v=1, at=None):
    with db.tx(c.svc.s.db_path) as con:
        con.execute("INSERT INTO overlay_progress (user_id, day, score, parts, parts_of, formula_v, computed_at) "
                    "VALUES (?,?,?,?,?,?,?)", (c.uid, day.isoformat(), score, parts, of, formula_v, iso(at or now_utc())))


def n(c):
    return q(c, "SELECT COUNT(*) n FROM overlay_progress")[0]["n"]


# ------------------------------------------------------------------------------------------------- part 1: rollback prep
def test_the_whole_overlay_switch_off_keeps_it_and_the_delete_removes_it(hub):
    insert(hub, today_of(hub))
    assert hub.delete("/v1/overlay", headers=auth(hub.token)).status_code == 200
    assert n(hub) == 1
    assert hub.delete("/v1/overlay/data", headers=auth(hub.token)).status_code == 200
    assert n(hub) == 0


def test_the_hubs_app_delete_removes_it_and_counts_it_runs_does_not(hub):
    insert(hub, today_of(hub))
    insert(hub, today_of(hub) - timedelta(days=1))
    assert "progress" not in hub.delete("/v1/overlay/app", headers=auth(hub.token)).json()
    assert n(hub) == 2
    r = hub.delete("/v1/overlay/app", headers=auth(hub.hub))
    assert r.status_code == 200 and r.json()["progress"] == 2
    assert n(hub) == 0


def test_account_delete_and_the_user_rows_cascade_remove_it(hub):
    insert(hub, today_of(hub))
    assert hub.delete("/v1/me", headers=auth(hub.token)).status_code == 200
    assert n(hub) == 0
    # the foreign key alone also takes it (a user row deleted by any other path)
    hub.token = None
    with db.tx(hub.svc.s.db_path) as con:
        con.execute("INSERT INTO users (id, channel, chat_ref, created_at) VALUES ('u_cascade','telegram','1','t')")
        con.execute("INSERT INTO overlay_progress (user_id, day, score, parts, parts_of, formula_v, computed_at) "
                    "VALUES ('u_cascade','2026-11-24',50,2,3,1,'t')")
    with db.tx(hub.svc.s.db_path) as con:
        con.execute("DELETE FROM users WHERE id='u_cascade'")
    assert n(hub) == 0


def test_the_idle_purge_removes_it(hub):
    insert(hub, today_of(hub))
    hub.svc.purge(real_now() + timedelta(days=400))   # users.created_at is the real clock
    assert n(hub) == 0


def test_export_and_backup_include_it(hub):
    insert(hub, today_of(hub) - timedelta(days=1), score=None, parts=1)
    insert(hub, today_of(hub), score=68)
    me = hub.get("/v1/me", headers=auth(hub.token)).json()
    assert me["progress"] == [
        {"day": (today_of(hub) - timedelta(days=1)).isoformat(), "score": None, "parts": 1, "of": 3, "formula_v": 1,
         "computed_at": iso(now_utc())},
        {"day": today_of(hub).isoformat(), "score": 68, "parts": 3, "of": 3, "formula_v": 1, "computed_at": iso(now_utc())}]
    snap = sqlite3.connect(":memory:")
    snap.deserialize(backup._snapshot(hub.svc.s.db_path))
    assert snap.execute("SELECT COUNT(*) FROM overlay_progress").fetchone()[0] == 2


def test_the_table_refuses_out_of_range_rows(hub):
    for bad in (dict(score=101), dict(score=-1), dict(parts=4, of=3), dict(of=0, parts=0)):
        with pytest.raises(sqlite3.IntegrityError):
            insert(hub, today_of(hub), **bad)


# ------------------------------------------------------------------------------------------------- part 2: the route and the read
FIX = os.path.join(os.path.dirname(__file__), "fixtures", "overlay_progress_reply.json")


def body(day, score=73, parts=3, of=3, formula_v=1, at=None, **over):
    return {"day": day.isoformat(), "score": score, "parts": parts, "of": of, "formula_v": formula_v,
            "computed_at": iso(at or now_utc() - timedelta(minutes=5)), **over}


def put(c, b, token=None):
    return c.put("/v1/overlay/progress", json=b, headers=auth(token or c.hub))


def row(c, day):
    r = q(c, "SELECT score, parts, parts_of, formula_v, computed_at FROM overlay_progress WHERE day=?", day.isoformat())
    return r[0] if r else None


def progress(c, token=None):
    r = c.get("/v1/overlay", headers=auth(token or c.token))
    assert r.status_code == 200, r.text
    return r.json()["progress"]


def test_put_stores_one_row_per_day_and_a_resend_is_idempotent(hub):
    t = today_of(hub)
    for _ in range(2):
        r = put(hub, body(t))
        assert r.status_code == 200 and r.json() == {"status": "applied"} and r.headers["cache-control"] == "no-store"
    assert n(hub) == 1 and row(hub, t)["score"] == 73


def test_unknown_keys_and_bad_values_are_422(hub):
    t = today_of(hub)
    for b in (body(t, hrv_ms=44), body(t, score=101), body(t, score=-1), body(t, score=7.5), body(t, score="70"),
              body(t, parts=4, of=3), body(t, of=0, parts=0), body(t, parts=11, of=11), body(t, formula_v=0),
              {k: v for k, v in body(t).items() if k != "score"}, {**body(t), "computed_at": "2026-11-24T09:00:00"}):
        assert put(hub, b).status_code == 422, b
    assert n(hub) == 0


def test_only_the_hubs_token_may_put(hub):
    gym = enrol_app(hub, "gym")
    for token in (hub.token, gym):
        r = put(hub, body(today_of(hub)), token)
        assert r.status_code == 404 and r.headers["cache-control"] == "no-store"
    assert n(hub) == 0


def test_a_gate_miss_is_404_and_writes_nothing(oc):
    hub = enrol_app(oc, "health")            # overlay never switched on
    r = put(oc, body(today_of(oc)), hub)
    assert r.status_code == 404 and r.json() == {"detail": "not found"}
    assert n(oc) == 0


def test_days_outside_the_window_are_rejected(hub):
    t = today_of(hub)
    assert put(hub, body(t + timedelta(days=1))).json() == {"status": "rejected", "reason": "day"}
    assert put(hub, body(t - timedelta(days=36))).json() == {"status": "rejected", "reason": "day"}
    assert put(hub, body(t - timedelta(days=35))).json() == {"status": "applied"}
    assert n(hub) == 1


def test_the_day_is_the_runners_local_day(hub):
    # FROZEN is 2026-11-24 10:00 UTC: already the 25th at UTC+14
    assert hub.put("/v1/me/timezone", json={"zone_id": "Pacific/Kiritimati"}, headers=auth(hub.token)).status_code == 200
    assert today_of(hub).isoformat() == "2026-11-25"
    assert put(hub, body(today_of(hub) - timedelta(days=36))).json()["status"] == "rejected"   # the window is local too
    assert put(hub, body(today_of(hub))).json() == {"status": "applied"}
    assert progress(hub)["day"] == "2026-11-25"


def test_a_future_computed_at_is_clamped_to_now_plus_two_minutes(hub):
    t = today_of(hub)
    put(hub, body(t, at=now_utc() + timedelta(days=3)))
    assert row(hub, t)["computed_at"] == iso(now_utc() + timedelta(minutes=2))
    # so a real later write (computed now + 3 min) still wins
    r = put(hub, body(t, score=60, at=now_utc() + timedelta(minutes=3)))
    assert r.json() == {"status": "applied"} and row(hub, t)["score"] == 60


def test_last_write_wins_on_computed_at_and_a_later_null_replaces_the_number(hub):
    t = today_of(hub)
    put(hub, body(t, score=80, at=now_utc() - timedelta(minutes=5)))
    assert put(hub, body(t, score=50, at=now_utc() - timedelta(minutes=30))).json() == {"status": "stale"}
    assert row(hub, t)["score"] == 80
    assert put(hub, body(t, score=None, parts=1, at=now_utc() - timedelta(minutes=1))).json() == {"status": "applied"}
    assert row(hub, t)["score"] is None and progress(hub)["score"] is None


def test_get_shows_only_todays_row(hub):
    t = today_of(hub)
    assert progress(hub) is None                                    # nothing sent
    put(hub, body(t - timedelta(days=1), score=88))
    assert progress(hub) is None                                    # never yesterday's number
    put(hub, body(t, score=None, parts=1))
    assert progress(hub) == {"day": t.isoformat(), "score": None, "parts": 1, "of": 3,
                             "computed_at": iso(now_utc() - timedelta(minutes=5)), "delta": None}


def test_run_and_hub_read_it_gym_is_refused(hub):
    put(hub, body(today_of(hub), score=64))
    gym = enrol_app(hub, "gym")
    for token in (hub.token, hub.hub):
        assert progress(hub, token)["score"] == 64
    assert hub.get("/v1/overlay", headers=auth(gym)).status_code == 404   # Gym's token no longer reads the overlay
    uid = hub.svc.authenticate_device(gym)[0]
    assert hub.svc.overlay.get(uid, app="gym")["progress"]["score"] == 64   # the service still serves Gym when it gets its link


@pytest.mark.parametrize("week_ago,delta", [
    (dict(score=60), 13),
    (dict(score=None, parts=1), None),          # no number a week ago
    (dict(score=60, formula_v=2), None),         # another formula
    (dict(score=60, parts=2), None),             # scored from fewer parts
    (dict(score=60, parts=3, of=4), None),       # out of a different number of parts
])
def test_delta_only_against_exactly_a_week_ago_with_the_same_formula_and_parts(hub, week_ago, delta):
    t = today_of(hub)
    put(hub, body(t - timedelta(days=7), **week_ago))
    put(hub, body(t - timedelta(days=6), score=10))   # a near day never counts
    put(hub, body(t - timedelta(days=8), score=10))
    put(hub, body(t, score=73))
    assert progress(hub)["delta"] == delta


def test_no_delta_without_a_row_a_week_ago_or_without_todays_number(hub):
    t = today_of(hub)
    put(hub, body(t, score=73))
    assert progress(hub)["delta"] is None
    put(hub, body(t - timedelta(days=7), score=60))
    put(hub, body(t, score=None, parts=1, at=now_utc()))
    assert progress(hub)["delta"] is None


def test_an_upload_does_not_count_as_overlay_use(hub):
    with db.tx(hub.svc.s.db_path) as c:
        c.execute("UPDATE users SET last_overlay_at='2026-01-01T00:00:00Z'")
    put(hub, body(today_of(hub)))
    assert q(hub, "SELECT last_overlay_at FROM users")[0]["last_overlay_at"] == "2026-01-01T00:00:00Z"


def test_logs_carry_the_status_never_the_score(hub, caplog):
    caplog.set_level("DEBUG", logger="companion")
    put(hub, body(today_of(hub), score=97, parts=2, formula_v=777))
    hub.get("/v1/overlay", headers=auth(hub.token))
    text = " ".join(r.getMessage() for r in caplog.records)
    assert "overlay progress" in text and "status=applied" in text
    assert "97" not in text and "777" not in text


def test_the_put_then_delete_round_trip_wipes_it(hub):
    put(hub, body(today_of(hub)))
    r = hub.delete("/v1/overlay/app", headers=auth(hub.hub))
    assert r.json()["progress"] == 1 and n(hub) == 0


def test_the_reply_matches_the_fixture_the_apps_parse(hub):
    """tests/fixtures/overlay_progress_reply.json: today's number with a delta. Regenerate after a deliberate change with
    UPDATE_FIXTURE=1 pytest tests/test_overlay_progress.py."""
    t = today_of(hub)
    put(hub, body(t - timedelta(days=7), score=61))
    put(hub, body(t, score=73))
    got = hub.get("/v1/overlay", headers=auth(hub.token)).json()
    assert got["v"] == 1 and got["progress"]["delta"] == 12
    if os.environ.get("UPDATE_FIXTURE"):
        with open(FIX, "w") as f:
            json.dump(got, f, indent=1)
            f.write("\n")
    with open(FIX) as f:
        assert got == json.load(f)
