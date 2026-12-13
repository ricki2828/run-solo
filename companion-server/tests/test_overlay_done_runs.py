"""The default week shows the runs already done this week (Home's overlay week strip drew them as empty days).

Synthetic runs only: a runner in UTC+8, one run whose UTC date is the Sunday before but whose local date is Monday,
one mid-week, one the Sunday before (last week) and a test upload this week.
"""
import json
import os
from datetime import datetime, timezone

import httpx
import pytest
from fastapi.testclient import TestClient

from companion import db
from companion import overlay as overlay_mod
from companion.app import create_app
from conftest import OWNER, auth, enrol, make_settings
from test_overlay import enrol_app

NOW = datetime(2026, 3, 13, 2, 0, tzinfo=timezone.utc)   # Friday 10:00 in Singapore; that week's Monday is 9 March
ZONE = "Asia/Singapore"
# test/overlay_done_runs_fixture_test.dart parses the same file
FIX = os.path.join(os.path.dirname(__file__), "fixtures", "overlay_done_runs_week.json")


@pytest.fixture
def oc(tmp_path, fakes, monkeypatch):
    monkeypatch.setattr(overlay_mod, "now_utc", lambda: NOW)
    s = make_settings(tmp_path, overlay=True, overlay_allowlist=frozenset({"T1"}),
                      allowed_ids=frozenset({f"telegram:{OWNER}"}))
    app = create_app(s, httpx.Client(transport=httpx.MockTransport(fakes.handler)), run_worker=False)
    with TestClient(app) as c:
        c.svc = app.state.svc
        c.token = enrol(c)
        with db.tx(c.svc.s.db_path) as con:
            c.uid = con.execute("SELECT id FROM users").fetchone()["id"]
            con.execute("UPDATE users SET zone_id=?, utc_offset_min=480 WHERE id=?", (ZONE, c.uid))
        yield c


def add_run(c, run_id, start_utc, typ="easy", real_upload=1, distance_m=5000):
    with db.tx(c.svc.s.db_path) as con:
        con.execute("INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, duration_s, "
                    "distance_m, received_at, real_upload) VALUES (?,?,?,?,480,?,?,1800,?,?,?)",
                    (c.uid, run_id, start_utc, start_utc, ZONE, typ, distance_m, start_utc, real_upload))


def week(c):
    assert c.put("/v1/overlay", headers=auth(c.token)).status_code == 200
    r = c.get("/v1/overlay", headers=auth(c.token))
    assert r.status_code == 200, r.text
    return r.json()["week"]


def test_runs_done_this_week_are_done_slots_on_their_local_day(oc):
    add_run(oc, "last-week", "2026-03-08T08:00:00Z")            # Sun 8 Mar 16:00 local: last week
    add_run(oc, "monday", "2026-03-08T17:30:00Z")               # UTC Sunday, local Mon 9 Mar 01:30
    add_run(oc, "wednesday", "2026-03-11T09:00:00Z", typ="interval", distance_m=6200)   # Wed 17:00 local
    add_run(oc, "test-upload", "2026-03-10T01:00:00Z", real_upload=0)                    # Tue: not a real run
    wk = week(oc)
    assert wk["monday"] == "2026-03-09" and wk["source"] == "default"
    done = {s["date"]: s for s in wk["slots"] if s["state"] == "done"}
    assert sorted(done) == ["2026-03-09", "2026-03-11"]
    assert done["2026-03-11"]["kind"] == "run" and done["2026-03-11"]["title"] == "Intervals"
    assert done["2026-03-11"]["size"] == "6 km"
    assert not [s for s in wk["slots"] if s["date"] in ("2026-03-08", "2026-03-10")]
    if os.environ.get("REGEN_FIXTURES"):
        with open(FIX, "w") as f:
            json.dump(wk, f, indent=1)
    with open(FIX) as f:
        assert wk == json.load(f)


def test_two_runs_on_one_day_are_one_slot(oc):
    for i, start in enumerate(("2026-02-16T01:00:00Z", "2026-02-19T01:00:00Z", "2026-02-23T01:00:00Z",
                               "2026-02-26T01:00:00Z", "2026-03-02T01:00:00Z", "2026-03-05T01:00:00Z")):
        add_run(oc, f"habit{i}", start)                          # a Mon/Thu habit, so the default week plans ahead
    add_run(oc, "am", "2026-03-13T00:00:00Z")                    # today, 08:00 local
    add_run(oc, "pm", "2026-03-13T01:00:00Z", distance_m=3000)   # today, 09:00 local
    wk = week(oc)
    today = [s for s in wk["slots"] if s["date"] == "2026-03-13"]
    assert len(today) == 1 and today[0]["state"] == "done" and today[0]["title"] == "Easy run +1"
    assert today[0]["size"] == "8 km"
    assert len({s["slot_id"] for s in wk["slots"]}) == len(wk["slots"])


def test_a_hub_reading_runs_plan_gets_no_second_dot_on_a_planned_day(oc):
    assert oc.put("/v1/overlay", headers=auth(oc.token)).status_code == 200
    plan = [{"slot_id": "w1", "date": "2026-03-11", "kind": "run", "title": "Intervals", "state": "done"}]
    r = oc.put("/v1/overlay/week-plan", json={"monday": "2026-03-09", "slots": plan}, headers=auth(oc.token))
    assert r.status_code == 200, r.text
    add_run(oc, "monday", "2026-03-08T17:30:00Z")                        # local Monday, not in Run's plan
    add_run(oc, "wednesday", "2026-03-11T09:00:00Z", typ="interval")     # the planned Wednesday
    gym = enrol_app(oc, "gym")
    assert oc.get("/v1/overlay?with=others", headers=auth(gym)).status_code == 404   # scope: Gym's token cannot read the overlay
    wk = oc.svc.overlay.get(oc.svc.authenticate_device(gym)[0], app="gym", others=True)["week"]
    assert wk["source"] == "default"
    wed = [s for s in wk["slots"] if s["date"] == "2026-03-11"]
    assert [s["slot_id"] for s in wed] == ["run:w1"]
    assert [s["state"] for s in wk["slots"] if s["date"] == "2026-03-09"] == ["done"]


HABIT = ("2026-02-20T01:00:00Z", "2026-02-27T01:00:00Z", "2026-03-06T01:00:00Z",
         "2026-02-17T01:00:00Z", "2026-02-24T01:00:00Z", "2026-03-03T01:00:00Z")   # Fridays and Tuesdays, 09:00 local


def test_a_habit_day_run_today_is_exactly_one_done_slot(oc):
    for i, start in enumerate(HABIT):
        add_run(oc, f"habit{i}", start)
    add_run(oc, "today", "2026-03-13T00:30:00Z")                 # Friday (a habit day) 08:30 local, done
    today = [s for s in week(oc)["slots"] if s["date"] == "2026-03-13"]
    assert [(s["kind"], s["state"]) for s in today] == [("run", "done")]


def test_a_planned_default_session_on_a_done_day_is_dropped(oc, monkeypatch):
    # build_week already skips days it saw a run on; this pins the overlay's own guard should that ever change
    from companion import default_week as dw
    monkeypatch.setattr(overlay_mod.dw, "build_week",
                        lambda *a, **k: [dw.DaySession(datetime(2026, 3, 13).date(), "easy", 5000)])
    add_run(oc, "today", "2026-03-13T00:30:00Z")
    today = [s for s in week(oc)["slots"] if s["date"] == "2026-03-13"]
    assert [s["state"] for s in today] == ["done"]
