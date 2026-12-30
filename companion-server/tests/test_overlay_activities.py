"""Health Supreme S3: activities, the read route, fixed slots (B4, B5, B6) and B7's every-table walk. Synthetic values."""
from datetime import timedelta

import pytest

from companion import activities as act
from companion import db
from companion.overlay import OVERLAY_TABLES
from companion.timeutil import iso
from companion.timeutil import now_utc as real_now
from conftest import auth
from test_overlay import enrol_app, frozen_clock, now_utc, oc, on, q, today_of  # noqa: F401  (fixtures)
from test_overlay_measured import night, post

# FROZEN is Tuesday 2026-11-24 10:00 UTC
TUE_SLOT = "fx-prac-20261124"
SLOTS = {"slots": [{"slot_id": "match", "weekday": 6, "time": "11:00", "title": "Hockey match", "match": True},
                   {"slot_id": "prac", "weekday": 1, "time": "07:00", "title": "Hockey practice"}]}


@pytest.fixture
def hub(oc):
    on(oc)
    oc.hub = enrol_app(oc, "health")
    assert oc.put("/v1/overlay/fixed-slots", json=SLOTS, headers=auth(oc.hub)).json() == {"status": "ok", "slots": 2}
    return oc


def entry(op, hours_ago, minutes=60, source="manual", kind="walk", **over):
    start = now_utc() - timedelta(hours=hours_ago)
    return {"op_id": op, "start": iso(start), "end": iso(start + timedelta(minutes=minutes)), "kind": kind, "source": source,
            "estimated": False, **over}


def add(c, body):
    return c.post("/v1/overlay/activities", json=body, headers=auth(c.hub))


def read(c, first="2026-11-23", last="2026-11-29", token=None):
    r = c.get(f"/v1/overlay/activities?from={first}&to={last}", headers=auth(token or c.hub))
    assert r.status_code == 200, r.text
    return r.json()


def add_run(c, run_id, hours_ago, minutes=60):
    start = now_utc() - timedelta(hours=hours_ago)
    with db.tx(c.svc.s.db_path) as con:
        con.execute("INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, duration_s, distance_m, "
                    "received_at) VALUES (?,?,?,?,0,'UTC','easy',?,5000,'t')",
                    (c.uid, run_id, iso(start), iso(start + timedelta(minutes=minutes)), minutes * 60))


def week_slots(c, token):
    return c.get("/v1/overlay", headers=auth(token)).json()["week"]


def test_gate_misses_are_404(oc):
    h = auth(oc.token)
    for r in (oc.post("/v1/overlay/activities", json=entry("op-act-000", 2), headers=h),
              oc.delete("/v1/overlay/activities/op-act-000", headers=h),
              oc.get("/v1/overlay/activities?from=2026-11-23&to=2026-11-29", headers=h),
              oc.put("/v1/overlay/fixed-slots", json=SLOTS, headers=auth(enrol_app(oc, "health")))):
        assert r.status_code == 404


def test_retry_delete_and_a_queued_retry_cannot_resurrect(hub):
    e = entry("op-act-001", 3, strain=7.5, avg_hr=120)
    assert add(hub, e).json() == {"status": "applied"}
    assert add(hub, e).json() == {"status": "applied"}
    assert read(hub)["weeks"][0]["strain"] == 7.5
    for _ in range(2):
        assert hub.delete("/v1/overlay/activities/op-act-001", headers=auth(hub.hub)).json() == {"status": "deleted"}
    assert add(hub, e).json() == {"status": "deleted"}
    assert read(hub) == {"v": 1, "from": "2026-11-23", "to": "2026-11-29", "sessions": [], "weeks": []}
    assert q(hub, "SELECT avg_hr, strain, start_utc FROM overlay_activities") == [{"avg_hr": None, "strain": None, "start_utc": None}]
    # deleted before its POST arrived
    hub.delete("/v1/overlay/activities/op-act-002", headers=auth(hub.hub))
    assert add(hub, entry("op-act-002", 5)).json() == {"status": "deleted"}


def test_one_session_per_overlapping_window_by_precedence(hub):
    add(hub, entry("op-auto-01", 3, source="strap_auto", strain=4))
    add(hub, entry("op-man-001", 3, strain=5))
    assert [s["source"] for s in read(hub)["sessions"]] == ["manual"]
    add(hub, entry("op-slot-01", 3, source="slot_confirm", kind="hockey", slot_id=TUE_SLOT, strain=12))
    assert [s["source"] for s in read(hub)["sessions"]] == ["slot_confirm"]
    add_run(hub, "r-overlap", 3)
    out = read(hub)
    assert [s["source"] for s in out["sessions"]] == ["run"]
    assert out["weeks"] == [{"monday": "2026-11-23", "strain": 8.0, "estimated_strain": 8.0, "sessions": 1,
                             "estimated_sessions": 1}]
    # deleting never removes the run; back-to-back sessions do not overlap
    add(hub, entry("op-man-002", 2, strain=3))
    assert read(hub)["weeks"][0]["strain"] == 11.0 and len(read(hub)["sessions"]) == 2


def test_the_read_routes_shape(hub):
    add_run(hub, "r-shape", 3)
    assert read(hub)["sessions"] == [{"day": "2026-11-24", "op_id": None, "run_id": "r-shape", "start": "2026-11-24T07:00:00Z",
                                      "end": "2026-11-24T08:00:00Z", "kind": "run", "source": "run", "avg_hr": None,
                                      "strain": 8.0, "estimated": True, "slot_id": None}]


def test_delete_gives_the_slot_back_and_the_total_follows(hub):
    add(hub, entry("op-slot-02", 3, source="slot_confirm", kind="hockey", slot_id=TUE_SLOT, strain=12))
    add(hub, entry("op-auto-02", 3, source="strap_auto", strain=9))
    assert read(hub)["weeks"][0]["strain"] == 12.0
    hub.delete("/v1/overlay/activities/op-slot-02", headers=auth(hub.hub))
    assert read(hub)["weeks"][0]["strain"] == 9.0
    assert [s["state"] for s in week_slots(hub, hub.hub)["slots"] if s["slot_id"] == TUE_SLOT] == ["planned"]


def test_no_strain_is_estimated_from_duration_and_kind(hub):
    add(hub, entry("op-walk-01", 3, minutes=90))
    add(hub, entry("op-prac-01", 24 * 7 + 3, minutes=90, kind="hockey", source="slot_confirm", slot_id="fx-prac-20261117"))
    add(hub, entry("op-mtch-01", 50, minutes=90, kind="hockey", source="slot_confirm", slot_id="fx-match-20261122"))
    got = {r["op_id"]: (r["strain"], r["estimated"]) for r in q(hub, "SELECT op_id, strain, estimated FROM overlay_activities")}
    assert got == {"op-walk-01": (4.5, 1), "op-prac-01": (12.0, 1), "op-mtch-01": (16.0, 1)}
    assert act.estimate_strain("hockey_match", 24 * 3600) == 21.0


def test_weeks_cover_whole_weeks_and_sessions_only_the_range(hub):
    add(hub, entry("op-mon-0001", 30, strain=5))      # Monday
    add(hub, entry("op-tue-0001", 3, strain=6))       # Tuesday
    out = read(hub, "2026-11-24", "2026-11-24")
    assert [s["day"] for s in out["sessions"]] == ["2026-11-24"] and out["weeks"][0]["strain"] == 11.0
    assert hub.get("/v1/overlay/activities?from=2026-11-23&to=2026-11-29", headers=auth(hub.token)).status_code == 404   # hub only
    for bad in ("from=2026-11-29&to=2026-11-23", "from=2026-01-01&to=2026-11-23", "from=2026-11-23",
                "from=0001-01-01&to=0001-01-02"):
        assert hub.get(f"/v1/overlay/activities?{bad}", headers=auth(hub.hub)).status_code == 422


@pytest.mark.parametrize("over", [{"end": "2026-11-24T00:00:00Z"}, {"start": "2026-11-24T07:00:00"}, {"kind": "run"},
                                  {"source": "run"}, {"strain": 22}, {"avg_hr": 20}, {"slot_id": TUE_SLOT},
                                  {"source": "slot_confirm"}, {"notes": "x"}])
def test_schema_is_strict(hub, over):
    assert add(hub, {**entry("op-bad-0001", 3), **over}).status_code == 422


def test_rejected_times_and_slots(hub):
    for e in (entry("op-future-1", -3), entry("op-ancient-1", 24 * 37)):
        assert add(hub, e).json() == {"status": "rejected", "reason": "time"}
    for sid in ("fx-nope-20261124", "fx-prac-20261123", "fx-prac-20261399"):
        e = entry("op-slotbad1", 3, source="slot_confirm", kind="hockey", slot_id=sid)
        assert add(hub, e).json() == {"status": "rejected", "reason": "slot"}
    assert q(hub, "SELECT COUNT(*) n FROM overlay_activities")[0]["n"] == 0


def test_a_confirm_must_start_on_the_slots_day_and_only_one_lives(hub):
    def confirm(op, hours_ago, sid=TUE_SLOT):
        return add(hub, entry(op, hours_ago, source="slot_confirm", kind="hockey", slot_id=sid)).json()
    refused = {"status": "rejected", "reason": "slot"}
    assert confirm("op-wrongday1", 27) == refused                        # Monday's activity, Tuesday's slot
    assert confirm("op-wrongwk01", 3, "fx-prac-20261117") == refused     # today's activity, last week's slot
    assert confirm("op-first-001", 3) == {"status": "applied"}
    assert confirm("op-first-001", 3) == {"status": "applied"}           # a retry is not a second confirm
    assert confirm("op-second-01", 1) == refused
    hub.delete("/v1/overlay/activities/op-first-001", headers=auth(hub.hub))
    assert confirm("op-second-01", 1) == {"status": "applied"}


def test_one_confirm_marks_the_slot_done_and_runs_week_plan_cannot_remove_it(hub):
    wk = week_slots(hub, hub.token)
    assert wk["source"] == "default"
    assert [(s["slot_id"], s["state"]) for s in wk["slots"] if s["kind"] == "fixed"] == [
        (TUE_SLOT, "planned"), ("fx-match-20261129", "planned")]
    add(hub, entry("op-slot-03", 3, source="slot_confirm", kind="hockey", slot_id=TUE_SLOT))
    mon = "2026-11-23"
    slot = {"slot_id": "w1s1", "date": mon, "kind": "run", "title": "Easy run"}
    for slots in ([slot], []):
        assert hub.put("/v1/overlay/week-plan", json={"monday": mon, "slots": slots}, headers=auth(hub.token)).status_code == 200
        wk = week_slots(hub, hub.token)
        fixed = {s["slot_id"]: s for s in wk["slots"] if s["kind"] == "fixed"}
        assert fixed[TUE_SLOT]["state"] == "done" and fixed[TUE_SLOT]["time"] == "07:00" and len(fixed) == 2
        assert wk["source"] == ("app_plan" if slots else "default")
        assert [s["date"] for s in wk["slots"]] == sorted(s["date"] for s in wk["slots"])
        body = hub.get("/v1/overlay", headers=auth(hub.token)).json()
        assert [s["slot_id"] for s in body["next_week"]["slots"]] == ["fx-prac-20261201", "fx-match-20261206"]
        assert body["next_week"]["source"] == "none"


def test_only_the_hub_writes_fixed_slots(hub):
    assert hub.put("/v1/overlay/fixed-slots", json={"slots": []}, headers=auth(hub.token)).status_code == 404   # token scope
    assert q(hub, "SELECT COUNT(*) n FROM overlay_fixed_slots")[0]["n"] == 2


def test_uploads_do_not_count_as_overlay_use(hub):
    with db.tx(hub.svc.s.db_path) as c:
        c.execute("UPDATE users SET last_overlay_at='2026-01-01T00:00:00Z'")
    add(hub, entry("op-quiet-01", 3))
    hub.delete("/v1/overlay/activities/op-quiet-01", headers=auth(hub.hub))
    hub.put("/v1/overlay/fixed-slots", json=SLOTS, headers=auth(hub.hub))
    assert q(hub, "SELECT last_overlay_at FROM users")[0]["last_overlay_at"] == "2026-01-01T00:00:00Z"


def test_export(hub):
    add(hub, entry("op-exp-0001", 3))
    me = hub.get("/v1/me", headers=auth(hub.token)).json()
    assert me["activities"][0]["op_id"] == "op-exp-0001" and len(me["fixed_slots"]) == 2


def test_the_hubs_app_delete_purges_its_rows_only(hub):
    fill_every_overlay_table(hub)
    r = hub.delete("/v1/overlay/app", headers=auth(hub.token))          # Run's switch-off leaves the hub's rows
    assert "measured" not in r.json()
    assert all(counts(hub, ("overlay_measured", "overlay_activities", "overlay_fixed_slots", "overlay_progress", "overlay_vitals")).values())
    r = hub.delete("/v1/overlay/app", headers=auth(hub.hub))
    assert r.json() == {"status": "ok", "app": "health", "slots": 0, "workout_summaries": 0, "measured": 1, "activities": 1,
                        "fixed_slots": 2, "slots_missed": 1, "progress": 1, "vitals": 1}
    assert not any(counts(hub, ("overlay_measured", "overlay_activities", "overlay_fixed_slots", "overlay_progress", "overlay_vitals")).values())
    assert all(counts(hub, ("daily_habits", "overlay_profile", "health_age_daily")).values())


def test_another_apps_plan_does_not_decide_week_source(hub):
    mon = "2026-11-23"
    hub.put("/v1/overlay/week-plan", json={"monday": mon, "slots": [
        {"slot_id": "w1s1", "date": "2026-11-24", "kind": "run", "title": "Easy run"}]}, headers=auth(hub.token))
    seen = hub.get("/v1/overlay?with=others", headers=auth(hub.hub)).json()
    assert seen["week"]["source"] == "default" and seen["next_week"]["source"] == "none"
    ids = [s["slot_id"] for s in seen["week"]["slots"]]
    assert "run:w1s1" in ids
    with db.ro(hub.svc.s.db_path) as con:   # the hub's own default week is still built beside Run's rows
        zone = con.execute("SELECT zone_id FROM users WHERE id=?", (hub.uid,)).fetchone()[0]
    alone = hub.get("/v1/overlay", headers=auth(hub.hub)).json()["week"]["slots"]
    assert [i for i in ids if not i.startswith("run:")] == [s["slot_id"] for s in alone], zone
    assert week_slots(hub, hub.token)["source"] == "app_plan"


# ------------------------------------------------------------------------------------------------- B7: every user table
def fill_every_overlay_table(c):
    y = today_of(c) - timedelta(days=1)
    c.post("/v1/overlay/habits", json={"edits": [{"op_id": "op-fill-0001", "day": y.isoformat(), "row": "food", "value": "yes",
                                                  "edited_at": iso(now_utc())}]}, headers=auth(c.hub))
    c.post("/v1/overlay/habits/v2", json={"edits": [{"op_id": "op-fill-v2-0001", "day": y.isoformat(), "pillar": "sugar",
                                                     "value": "none", "edited_at": iso(now_utc())}]}, headers=auth(c.hub))
    c.put("/v1/overlay/week-plan", json={"monday": "2026-11-23", "slots": [
        {"slot_id": "w1s1", "date": "2026-11-24", "kind": "run", "title": "Easy run"}]}, headers=auth(c.token))
    c.put("/v1/overlay/profile", json={"birth_year": 1982, "sex": "m"}, headers=auth(c.token))
    post(c, night(today_of(c)), c.hub)
    add(c, entry("op-fill-0002", 3))
    with db.tx(c.svc.s.db_path) as con:
        con.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, offset_y, factors_json, computed_at) "
                    "VALUES (?,'2026-11-23',2,0,'[]','t')", (c.uid,))
        con.execute("INSERT INTO overlay_progress (user_id, day, score, parts, parts_of, formula_v, computed_at) "
                    "VALUES (?,'2026-11-23',70,3,3,1,'t')", (c.uid,))
        con.execute("INSERT INTO overlay_slot_missed (user_id, slot_id, created_at) VALUES (?,'fx-match-20261122','t')", (c.uid,))
        con.execute("INSERT INTO overlay_coach_weeks (user_id, monday, week_json, updated_at) VALUES (?,'2026-11-23','{}','t')", (c.uid,))
        con.execute("INSERT INTO overlay_vitals (user_id, day, metric, owner_app, value, low, high, computed_at) "
                    "VALUES (?,'2026-11-23','recovery','health',60,NULL,NULL,'t')", (c.uid,))
        con.execute("INSERT INTO whoop_daily (user_id, day, recovery, strain, rhr, hrv_ms, sleep_min, sleep_mid_min) "
                    "VALUES (?,'2026-10-15',65.0,10.5,55.0,62.0,420.0,180.0)", (c.uid,))
        con.execute("INSERT INTO whoop_runs (user_id, start_utc, duration_s, z45_min) "
                    "VALUES (?,'2026-10-15T06:00:00Z',1800,12.0)", (c.uid,))


def counts(c, tables):
    with db.ro(c.svc.s.db_path) as con:
        return {t: con.execute(f"SELECT COUNT(*) FROM {t} WHERE user_id=?", (c.uid,)).fetchone()[0] for t in tables}


@pytest.mark.parametrize("path", ["overlay_data", "account_delete", "idle_purge"])
def test_every_user_keyed_table_is_emptied(hub, path):
    fill_every_overlay_table(hub)
    assert all(counts(hub, OVERLAY_TABLES).values()), counts(hub, OVERLAY_TABLES)
    with db.ro(hub.svc.s.db_path) as con:
        every = db.user_tables(con)
    assert set(OVERLAY_TABLES) <= set(every)
    assert {t for t in every if t.startswith("overlay_")} <= set(OVERLAY_TABLES)
    if path == "overlay_data":
        for m, p in (("DELETE", "/v1/overlay"), ("POST", "/v1/overlay/off")):   # switching off empties none of them
            before = counts(hub, OVERLAY_TABLES)
            assert hub.request(m, p, headers=auth(hub.token)).status_code == 200
            assert counts(hub, OVERLAY_TABLES) == before
        assert hub.delete("/v1/overlay/data", headers=auth(hub.token)).status_code == 200   # Run's token only (token scope)
        tables = OVERLAY_TABLES
    elif path == "account_delete":
        hub.delete("/v1/me", headers=auth(hub.token))
        tables = every
    else:
        hub.svc.purge(real_now() + timedelta(days=400))   # users.created_at is the real clock
        tables = every
    left = {t: n for t, n in counts(hub, tables).items() if n and t not in db.ANONYMISE_ON_DELETE}
    assert left == {}


@pytest.mark.parametrize("off", ["optin", "flag", "allowlist"])
def test_a_held_session_can_be_deleted_whatever_is_off(hub, off):
    assert add(hub, entry("op-off-001", 5)).status_code == 200
    if off == "optin":
        assert hub.post("/v1/overlay/off", headers=auth(hub.token)).status_code == 200
    elif off == "flag":
        object.__setattr__(hub.svc.s, "overlay", False)
    else:
        object.__setattr__(hub.svc.s, "overlay_allowlist", frozenset())
    assert hub.delete("/v1/overlay/activities/op-off-002", headers=auth(hub.hub)).status_code == 404   # not held
    assert hub.delete("/v1/overlay/activities/op-off-001", headers=auth(hub.hub)).json() == {"status": "deleted"}
    assert q(hub, "SELECT start_utc FROM overlay_activities WHERE op_id='op-off-001'")[0]["start_utc"] is None


def test_vitals_deleted_while_switched_off_take_their_points_with_them(hub, monkeypatch):
    from companion import habit_score as hs
    days = []
    monkeypatch.setattr(hs, "recompute_from", lambda c, uid, day, *a: days.append(day.isoformat()) or [])
    with db.tx(hub.svc.s.db_path) as c:
        c.execute("INSERT INTO overlay_vitals (user_id, day, metric, owner_app, value, computed_at) "
                  "SELECT id, '2026-11-20', 'strain', 'health', 9, '2026-11-20T10:00:00Z' FROM users")
    assert hub.post("/v1/overlay/off", headers=auth(hub.token)).status_code == 200
    assert hub.delete("/v1/overlay/vitals", headers=auth(hub.hub)).json()["removed"] == 1
    assert days == ["2026-11-20"]
