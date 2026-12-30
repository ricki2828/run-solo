"""Health Supreme S4 / B1: a real contract-v1 reply with the v2 content, pinned as a fixture. The same file is parsed by
test/overlay_server_v2_fixture_test.dart (the package shipped in Run APK 4b78c35).

Regenerate after a deliberate contract change: UPDATE_FIXTURE=1 pytest tests/test_overlay_contract_v2.py"""
import json
import os
from datetime import timedelta

from companion import db
from companion.timeutil import iso
from conftest import auth
from test_overlay import frozen_clock, now_utc, oc, today_of  # noqa: F401  (fixtures)
from test_overlay_activities import SLOTS, TUE_SLOT, add, add_run, entry, hub  # noqa: F401
from test_overlay_measured import night, post

FIX = os.path.join(os.path.dirname(__file__), "fixtures", "overlay_v2_reply.json")
ACTIVITIES_FIX = os.path.join(os.path.dirname(__file__), "fixtures", "overlay_activities_reply.json")


def matches(got, path):
    if os.environ.get("UPDATE_FIXTURE"):
        with open(path, "w") as f:
            json.dump(got, f, indent=1)
            f.write("\n")
    with open(path) as f:
        assert got == json.load(f)


def test_v2_reply_matches_the_fixture(hub):
    today = today_of(hub)
    hub.put("/v1/overlay/profile", json={"birth_year": 1982, "sex": "m", "vo2": {"value": 45, "method": "vdot",
                                                                              "as_of": today.isoformat()}},
            headers=auth(hub.token))
    for k in range(1, 5):
        day = today - timedelta(days=k)
        with db.tx(hub.svc.s.db_path) as c:
            for row, v in (("food", "yes"), ("sleep", "yes"), ("alcohol", "none")):
                hub.svc.overlay.upsert_habit(c, hub.uid, day, row, v, now_utc(), "health", None, now_utc())
    add_run(hub, "r1", 48)
    for k in range(0, 8):
        assert post(hub, night(today - timedelta(days=k)), hub.hub).status_code == 200
    assert add(hub, entry("op-fixture1", 3, kind="hockey", source="slot_confirm", slot_id=TUE_SLOT)).status_code == 200
    got = hub.get("/v1/overlay", headers=auth(hub.hub)).json()
    assert got["v"] == 1 and got["formula_v"] == 3 and got["generated_at"] == iso(now_utc())
    factors = {f["key"]: f for f in got["health_age"]["factors"]}
    assert {f["status"] for f in factors.values()} <= {"ok", "estimated", "missing"}
    assert factors["rhr"]["source"] == "measured" and "sleep" not in factors
    assert got.pop("habit_score")["v"] == 1   # its shape is held by fixtures/shared_habit_sample.json
    matches(got, FIX)
    assert "habit_score" not in hub.get("/v1/overlay", headers=auth(hub.token)).json()   # only for the hub


def test_the_activities_reply_matches_the_fixture(hub):
    """B6: one of each source the read route returns, with an estimated and a measured strain."""
    add_run(hub, "r1", 48)
    for e in (entry("op-fixture1", 3, kind="hockey", source="slot_confirm", slot_id=TUE_SLOT, strain=12.4, avg_hr=128),
              entry("op-fixture2", 26, minutes=45),
              entry("op-fixture3", 20, kind="cycle", source="strap_auto", strain=6.2)):
        assert add(hub, e).json() == {"status": "applied"}
    got = hub.get("/v1/overlay/activities?from=2026-11-22&to=2026-11-24", headers=auth(hub.hub)).json()
    assert sorted(x["source"] for x in got["sessions"]) == ["manual", "run", "slot_confirm", "strap_auto"]
    matches(got, ACTIVITIES_FIX)
