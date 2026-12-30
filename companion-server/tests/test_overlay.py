"""Fitness overlay Phase 1, server (PR-A): contract OVERLAY_API.md, spec eng-review fitness-overlay-p1.

The overlay's clock is frozen at FROZEN (companion.overlay.now_utc is patched for every test), so "today" and the editable
days never depend on the wall clock."""
import sqlite3
from datetime import date, datetime, timedelta, timezone

import httpx
import pytest
from fastapi.testclient import TestClient

from companion import db
from companion import overlay as overlay_mod
from companion.app import create_app
from companion.overlay import CLEARED, clamp_edited_at, editable_days
from companion.timeutil import iso, to_local
from conftest import OWNER, auth, chat_code, confirm, enrol, make_settings, post_tg, status, tg_update

_upd = iter(range(910000, 990000))
OTHER = "444555666"
FROZEN = datetime(2026, 11, 24, 10, 0, tzinfo=timezone.utc)


def now_utc() -> datetime:
    return FROZEN


@pytest.fixture(autouse=True)
def frozen_clock(monkeypatch):
    monkeypatch.setattr(overlay_mod, "now_utc", now_utc)


def mk(tmp_path, fakes, **over):
    base = dict(overlay=True, overlay_allowlist=frozenset({"T1"}),
                allowed_ids=frozenset({f"telegram:{OWNER}", f"telegram:{OTHER}"}))
    base.update(over)
    s = make_settings(tmp_path, **base)
    app = create_app(s, httpx.Client(transport=httpx.MockTransport(fakes.handler)), run_worker=False)
    return app


@pytest.fixture
def oc(tmp_path, fakes):
    app = mk(tmp_path, fakes)
    with TestClient(app) as c:
        c.svc = app.state.svc
        c.token = enrol(c)
        with db.ro(c.svc.s.db_path) as con:
            c.uid = con.execute("SELECT id FROM users").fetchone()["id"]
        yield c


def q(c, sql, *args):
    with db.ro(c.svc.s.db_path) as con:
        return [dict(r) for r in con.execute(sql, args)]


def on(c, token=None):
    r = c.put("/v1/overlay", headers=auth(token or c.token))
    assert r.status_code == 200, r.text
    return r.json()


def today_of(c) -> date:
    z = q(c, "SELECT zone_id FROM users WHERE id=?", c.uid)[0]["zone_id"]
    return to_local(now_utc(), z).date()


def edit(op, day, row, value, edited_at=None):
    return {"op_id": op, "day": day.isoformat(), "row": row, "value": value,
            "edited_at": (edited_at or now_utc()).isoformat()}


# ================================================================= gate (B6: every miss is 404, never 403)
def test_every_gate_miss_is_404_and_the_switch_turns_it_on(oc):
    h = auth(oc.token)
    for m, p, body in (("get", "/v1/overlay", None), ("post", "/v1/overlay/habits", {"edits": [edit("op-00001", today_of(oc) - timedelta(days=1), "food", "yes")]}),
                       ("put", "/v1/overlay/week-plan", {"monday": "2026-11-23", "slots": []}), ("put", "/v1/overlay/profile", {})):
        r = getattr(oc, m)(p, headers=h, **({"json": body} if body is not None else {}))
        assert r.status_code == 404, (p, r.status_code)   # opted out: 404
    body = on(oc)
    assert body["v"] == 1 and body["formula_v"] == 3 and body["health_age"] is None
    assert oc.get("/v1/overlay", headers=h).status_code == 200
    assert oc.get("/v1/overlay", headers=h).headers["cache-control"] == "no-store"
    assert oc.get("/v1/overlay", headers=auth("nope-nope-nope")).status_code == 401


def test_flag_off_or_not_allowlisted_is_404_and_delete_still_works(tmp_path, fakes):
    for i, over in enumerate(({"overlay": False}, {"overlay_allowlist": frozenset({"T9"})}, {"overlay_allowlist": frozenset()})):
        app = mk(tmp_path / f"g{i}", fakes, **over)
        with TestClient(app) as c:
            t = enrol(c)
            assert c.put("/v1/overlay", headers=auth(t)).status_code == 404
            assert c.get("/v1/overlay", headers=auth(t)).status_code == 404
            ns = c.get("/v1/me/next-session", headers=auth(t)).json()
            assert "overlay" not in ns
            assert c.delete("/v1/overlay", headers=auth(t)).json() == {"status": "off", "data": "kept"}


def test_switching_on_then_the_flag_going_off_is_404_not_403(tmp_path, fakes):
    app = mk(tmp_path, fakes)
    with TestClient(app) as c:
        t = enrol(c)
        assert c.put("/v1/overlay", headers=auth(t)).status_code == 200
        object.__setattr__(c.app.state.svc.s, "overlay_allowlist", frozenset())
        for r in (c.get("/v1/overlay", headers=auth(t)), c.put("/v1/overlay/profile", json={}, headers=auth(t))):
            assert r.status_code == 404


def test_next_session_says_overlay_when_available(oc):
    ns = oc.get("/v1/me/next-session", headers=auth(oc.token)).json()
    assert ns["overlay"] is True and ns["v"] == 1


def test_allowlist_by_uid_and_telegram_ref(tmp_path, fakes):
    for i, kind in enumerate(("uid", "ref")):
        app = mk(tmp_path / f"a{i}", fakes, overlay_allowlist=frozenset({"nobody"}))
        with TestClient(app) as c:
            t = enrol(c)
            svc = app.state.svc
            with db.ro(svc.s.db_path) as con:
                uid = con.execute("SELECT id FROM users").fetchone()["id"]
            assert c.put("/v1/overlay", headers=auth(t)).status_code == 404
            object.__setattr__(svc.s, "overlay_allowlist", frozenset({uid if kind == "uid" else f"telegram:{OWNER}"}))
            assert c.put("/v1/overlay", headers=auth(t)).status_code == 200


def test_rate_limit_is_429_after_120_calls(oc):
    on(oc)
    codes = [oc.get("/v1/overlay", headers=auth(oc.token)).status_code for _ in range(120)]
    assert codes.count(200) == 119   # the PUT counted too
    assert codes[-1] == 429


# ================================================================= habits (B7)
def test_habit_edit_applied_stale_rejected_and_idempotent(oc):
    on(oc)
    y = today_of(oc) - timedelta(days=1)
    t0 = now_utc() - timedelta(minutes=10)
    r = oc.post("/v1/overlay/habits", json={"edits": [
        edit("op-aaaa01", y, "food", "yes", t0),
        edit("op-aaaa02", y, "alcohol", "yes", t0),                  # yes is not an alcohol value
        edit("op-aaaa03", today_of(oc), "food", "yes", t0),            # today is not editable
        edit("op-aaaa04", today_of(oc) - timedelta(days=4), "food", "yes", t0),   # M-4 is not editable
    ]}, headers=auth(oc.token)).json()
    assert [x["status"] for x in r["results"]] == ["applied", "rejected", "rejected", "rejected"]
    assert [x.get("reason") for x in r["results"]] == [None, "value", "day", "day"]
    assert r["habits"] == [{"day": y.isoformat(), "row": "food", "value": "yes", "edited_at": iso(t0), "source": "run"}]
    # an older edit from another device is stale; a retry of the stored op is applied without a change
    r = oc.post("/v1/overlay/habits", json={"edits": [edit("op-bbbb01", y, "food", "no", t0 - timedelta(minutes=1)),
                                                      edit("op-aaaa01", y, "food", "yes", t0)]}, headers=auth(oc.token)).json()
    assert [x["status"] for x in r["results"]] == ["stale", "applied"]
    assert q(oc, "SELECT value, seq FROM daily_habits") == [{"value": "yes", "seq": 1}]


def test_equal_edited_at_the_later_arrival_wins(oc):
    on(oc)
    y = today_of(oc) - timedelta(days=2)
    t0 = now_utc() - timedelta(minutes=5)
    oc.post("/v1/overlay/habits", json={"edits": [edit("op-cccc01", y, "sleep", "yes", t0)]}, headers=auth(oc.token))
    r = oc.post("/v1/overlay/habits", json={"edits": [edit("op-cccc02", y, "sleep", "no", t0)]}, headers=auth(oc.token)).json()
    assert r["results"][0]["status"] == "applied"
    assert q(oc, "SELECT value, seq FROM daily_habits") == [{"value": "no", "seq": 2}]


def test_clearing_writes_a_tombstone_an_older_edit_cannot_resurrect(oc):
    on(oc)
    y = today_of(oc) - timedelta(days=1)
    t0 = now_utc() - timedelta(minutes=10)
    oc.post("/v1/overlay/habits", json={"edits": [edit("op-dddd01", y, "alcohol", "few", t0)]}, headers=auth(oc.token))
    r = oc.post("/v1/overlay/habits", json={"edits": [edit("op-dddd02", y, "alcohol", None, t0 + timedelta(minutes=5))]},
                headers=auth(oc.token)).json()
    assert r["habits"][0]["value"] is None
    r = oc.post("/v1/overlay/habits", json={"edits": [edit("op-dddd03", y, "alcohol", "lot", t0 + timedelta(minutes=1))]},
                headers=auth(oc.token)).json()
    assert r["results"][0]["status"] == "stale"
    assert q(oc, "SELECT value FROM daily_habits") == [{"value": CLEARED}]


def test_edited_at_is_clamped_to_now_minus_4d_and_now_plus_2min():
    now = datetime(2026, 11, 24, 7, 0, tzinfo=timezone.utc)
    assert clamp_edited_at(now + timedelta(hours=5), now) == now + timedelta(minutes=2)
    assert clamp_edited_at(now - timedelta(days=30), now) == now - timedelta(days=4)
    assert clamp_edited_at(now - timedelta(hours=1), now) == now - timedelta(hours=1)
    assert editable_days(date(2026, 11, 24)) == [date(2026, 11, 21), date(2026, 11, 22), date(2026, 11, 23)]


def test_a_far_future_edited_at_cannot_lock_a_row(oc):
    """Without the clamp a phone with a wrong clock (year 2099) would win every later edit for ever."""
    on(oc)
    y = today_of(oc) - timedelta(days=1)
    oc.post("/v1/overlay/habits", json={"edits": [edit("op-eeee01", y, "food", "no", datetime(2099, 1, 1, tzinfo=timezone.utc))]},
            headers=auth(oc.token))
    r = oc.post("/v1/overlay/habits", json={"edits": [edit("op-eeee02", y, "food", "yes", now_utc() + timedelta(minutes=3))]},
                headers=auth(oc.token)).json()
    assert r["results"][0]["status"] == "applied"
    assert q(oc, "SELECT value FROM daily_habits")[0]["value"] == "yes"


def test_habits_schema_is_strict(oc):
    on(oc)
    y = (today_of(oc) - timedelta(days=1)).isoformat()
    bad = [
        {"edits": []},
        {"edits": [{"op_id": "op-1", "day": y, "row": "food", "value": "yes", "edited_at": iso(now_utc())}]},     # op_id too short
        {"edits": [{"op_id": "op-ffff01", "day": y, "row": "mood", "value": "yes", "edited_at": iso(now_utc())}]},
        {"edits": [{"op_id": "op-ffff01", "day": y, "row": "food", "value": "yes", "edited_at": "2026-11-24T07:00:00"}]},  # naive
        {"edits": [{"op_id": "op-ffff01", "day": y, "row": "food", "value": "yes", "edited_at": iso(now_utc()), "x": 1}]},
        {"edits": [edit(f"op-gggg{i:02d}", today_of(oc) - timedelta(days=1), "food", "yes") for i in range(21)]},
    ]
    for b in bad:
        assert oc.post("/v1/overlay/habits", json=b, headers=auth(oc.token)).status_code == 422, b


def test_gym_device_edits_are_refused_and_the_service_still_stamps_source_gym(oc):
    on(oc)
    g = enrol_app(oc, "gym")
    y = today_of(oc) - timedelta(days=1)
    r = oc.post("/v1/overlay/habits", json={"edits": [edit("op-hhhh01", y, "food", "yes")]}, headers=auth(g))
    assert r.status_code == 404 and q(oc, "SELECT COUNT(*) n FROM daily_habits")[0]["n"] == 0   # token scope: Gym reads only
    r = oc.svc.overlay.apply_edits(oc.uid, [overlay_mod.HabitEdit(**edit("op-hhhh01", y, "food", "yes"))], "gym")
    assert r["habits"][0]["source"] == "gym"


# ================================================================= week plan (B3) and profile (B2)
def test_week_plan_replaces_app_plan_slots_and_get_shows_this_week(oc):
    on(oc)
    today = today_of(oc)
    mon = today - timedelta(days=today.weekday())
    slots = [{"slot_id": "w1s1", "date": mon.isoformat(), "kind": "run", "title": "Easy run", "size": "40 min"},
             {"slot_id": "w2s1", "date": (mon + timedelta(days=8)).isoformat(), "kind": "race_sim", "title": "Race sim"}]
    r = oc.put("/v1/overlay/week-plan", json={"monday": mon.isoformat(), "slots": slots}, headers=auth(oc.token))
    assert r.json() == {"status": "ok", "slots": 2}
    wk = oc.get("/v1/overlay", headers=auth(oc.token)).json()["week"]
    assert wk["source"] == "app_plan" and [s["slot_id"] for s in wk["slots"]] == ["w1s1"]
    oc.put("/v1/overlay/week-plan", json={"monday": mon.isoformat(), "slots": []}, headers=auth(oc.token))
    assert q(oc, "SELECT COUNT(*) n FROM week_slots")[0]["n"] == 0
    assert oc.get("/v1/overlay", headers=auth(oc.token)).json()["week"]["source"] == "default"


def test_week_plan_validation(oc):
    on(oc)
    h = auth(oc.token)
    mon = date(2026, 11, 23)
    s = {"slot_id": "w1s1", "date": "2026-11-24", "kind": "run", "title": "Easy run"}
    for body in ({"monday": "2026-11-24", "slots": []},                                     # not a Monday
                 {"monday": mon.isoformat(), "slots": [{**s, "date": "2026-12-08"}]},        # past two weeks
                 {"monday": mon.isoformat(), "slots": [s, s]},                               # duplicate id
                 {"monday": mon.isoformat(), "slots": [{**s, "title": "see https://x.io"}]},
                 {"monday": mon.isoformat(), "slots": [{**s, "kind": "swim"}]},
                 {"monday": mon.isoformat(), "slots": [{**s, "slot_id": f"s{i}"} for i in range(29)]}):
        assert oc.put("/v1/overlay/week-plan", json=body, headers=h).status_code == 422, body


def test_profile_set_omit_and_null_delete(oc):
    on(oc)
    h = auth(oc.token)
    assert oc.put("/v1/overlay/profile", json={"birth_year": 1982, "sex": "m",
                                               "vo2": {"value": 48.5, "method": "vdot", "as_of": "2026-11-20"}}, headers=h).status_code == 200
    assert oc.put("/v1/overlay/profile", json={"sex": "f"}, headers=h).status_code == 200
    p = q(oc, "SELECT birth_year, sex, vo2, vo2_method, vo2_as_of FROM overlay_profile")[0]
    assert p == {"birth_year": 1982, "sex": "f", "vo2": 48.5, "vo2_method": "vdot", "vo2_as_of": "2026-11-20"}
    with db.tx(oc.svc.s.db_path) as c:   # a stored number from before the switch went off
        c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, factors_json, computed_at) "
                  "VALUES (?,?,?,?,?,?,?,?)",
                  (oc.uid, (today_of(oc) - timedelta(days=1)).isoformat(), 1, 44, -1.0, 43, "[]", iso(now_utc())))
    assert oc.put("/v1/overlay/profile", json={"vo2": None}, headers=h).status_code == 200
    assert len(q(oc, "SELECT * FROM health_age_daily")) == 1   # profile still complete: the snapshot stays
    oc.put("/v1/overlay/profile", json={"birth_year": None, "sex": None}, headers=h)
    p = q(oc, "SELECT birth_year, sex, vo2 FROM overlay_profile")[0]
    assert p == {"birth_year": None, "sex": None, "vo2": None}
    assert q(oc, "SELECT * FROM health_age_daily") == []   # review r2: Health Age off deletes the stored numbers
    assert oc.get("/v1/overlay", headers=h).json()["health_age"] is None
    for b in ({"birth_year": 1800}, {"sex": "x"}, {"vo2": {"value": 5, "method": "vdot", "as_of": "2026-11-20"}},
              {"vo2": {"value": 50, "method": "lab", "as_of": "2026-11-20"}}, {"birth_year": "1982"}, {"weight": 70}):
        assert oc.put("/v1/overlay/profile", json=b, headers=h).status_code == 422, b


def test_an_older_vo2_never_replaces_a_newer_one(oc):
    on(oc)
    h = auth(oc.token)

    def put(value, as_of, **other):
        r = oc.put("/v1/overlay/profile", json={"vo2": {"value": value, "method": "vdot", "as_of": as_of}, **other}, headers=h)
        assert r.status_code == 200
        return q(oc, "SELECT vo2, vo2_as_of, sex FROM overlay_profile")[0]

    assert put(48.0, "2026-11-20")["vo2"] == 48.0
    assert put(40.0, "2026-11-19", sex="f") == {"vo2": 48.0, "vo2_as_of": "2026-11-20", "sex": "f"}   # the other keys apply
    assert put(49.0, "2026-11-20")["vo2"] == 49.0
    assert put(50.0, "2026-11-21") == {"vo2": 50.0, "vo2_as_of": "2026-11-21", "sex": "f"}
    oc.put("/v1/overlay/profile", json={"vo2": None}, headers=h)
    assert put(40.0, "2026-11-01")["vo2"] == 40.0   # after a delete there is nothing to be older than


@pytest.mark.parametrize("off", [("DELETE", "/v1/overlay"), ("POST", "/v1/overlay/off")])   # installed apps; new apps
def test_switching_off_hides_and_keeps_every_row_and_on_brings_it_back(oc, off):
    on(oc)
    h = auth(oc.token)
    y = today_of(oc) - timedelta(days=1)
    oc.post("/v1/overlay/habits", json={"edits": [edit("op-keep01", y, "food", "yes")]}, headers=h)
    oc.put("/v1/overlay/profile", json={"birth_year": 1982, "sex": "m"}, headers=h)
    before = oc.get("/v1/overlay", headers=h).json()["habits"]
    assert before
    assert oc.request(*off, headers=h).json() == {"status": "off", "data": "kept"}
    assert oc.get("/v1/overlay", headers=h).status_code == 404
    assert oc.post("/v1/overlay/habits", json={"edits": [edit("op-keep02", y, "food", "no")]}, headers=h).status_code == 404
    assert oc.get("/v1/me", headers=h).json()["habits"][0]["value"] == "yes"   # the export still shows what is kept
    assert oc.request(*off, headers=h).status_code == 200                      # again: the same answer
    assert oc.put("/v1/overlay", headers=h).json()["habits"] == before
    assert q(oc, "SELECT birth_year, sex FROM overlay_profile") == [{"birth_year": 1982, "sex": "m"}]


def test_deleting_the_data_works_switched_off_or_with_the_flag_off(oc):
    on(oc)
    h = auth(oc.token)
    y = today_of(oc) - timedelta(days=1)
    for flag in (True, False):
        object.__setattr__(oc.svc.s, "overlay", True)
        on(oc)
        oc.post("/v1/overlay/habits", json={"edits": [edit(f"op-del-{flag}1", y, "food", "yes")]}, headers=h)
        oc.delete("/v1/overlay", headers=h)
        object.__setattr__(oc.svc.s, "overlay", flag)
        assert q(oc, "SELECT COUNT(*) n FROM daily_habits")[0]["n"] == 1
        assert oc.delete("/v1/overlay/data", headers=h).json() == {"status": "deleted"}
        assert q(oc, "SELECT COUNT(*) n FROM daily_habits")[0]["n"] == 0
    assert oc.delete("/v1/overlay/data").status_code == 401


def test_delete_data_wipes_the_four_tables_and_switches_off(oc):
    on(oc)
    h = auth(oc.token)
    y = today_of(oc) - timedelta(days=1)
    oc.post("/v1/overlay/habits", json={"edits": [edit("op-iiii01", y, "food", "yes")]}, headers=h)
    oc.put("/v1/overlay/profile", json={"birth_year": 1982}, headers=h)
    oc.put("/v1/overlay/week-plan", json={"monday": (y - timedelta(days=y.weekday())).isoformat(),
                                          "slots": [{"slot_id": "a", "date": y.isoformat(), "kind": "run", "title": "x"}]}, headers=h)
    with db.tx(oc.svc.s.db_path) as c:
        c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, factors_json, computed_at) "
                  "VALUES (?,?,?,?,?,?,?,?)", (oc.uid, y.isoformat(), 1, 44, -1.0, 43, "[]", iso(now_utc())))
    assert oc.delete("/v1/overlay/data", headers=h).json() == {"status": "deleted"}
    for t in ("daily_habits", "week_slots", "overlay_profile", "health_age_daily"):
        assert q(oc, f"SELECT COUNT(*) n FROM {t}")[0]["n"] == 0, t
    assert q(oc, "SELECT overlay_optin FROM users")[0]["overlay_optin"] == 0
    assert oc.get("/v1/overlay", headers=h).status_code == 404


def test_export_has_the_overlay_keys(oc):
    on(oc)
    h = auth(oc.token)
    oc.post("/v1/overlay/habits", json={"edits": [edit("op-jjjj01", today_of(oc) - timedelta(days=1), "sleep", "no")]}, headers=h)
    me = oc.get("/v1/me", headers=h).json()
    assert me["habits"][0]["row"] == "sleep" and me["week_slots"] == [] and me["health_age"] == []
    assert me["overlay_profile"] is None


def test_logs_never_carry_a_habit_value(oc, caplog):
    on(oc)
    caplog.set_level("INFO", logger="companion")
    oc.post("/v1/overlay/habits", json={"edits": [edit("op-kkkk01", today_of(oc) - timedelta(days=1), "alcohol", "lot")]},
            headers=auth(oc.token))
    text = " ".join(r.getMessage() for r in caplog.records)
    assert "overlay habits" in text and "lot" not in text and "alcohol" not in text


# ================================================================= tables: NULL inserts and the delete walk
NULL_CASES = [
    ("daily_habits", "user_id, day, row, value, edited_at, source, seq", ["u", "2026-11-23", "food", "yes", "t", "run", 1]),
    ("week_slots", "user_id, slot_id, week_monday, date, kind, title, state, source, updated_at",
     ["u", "a", "2026-11-23", "2026-11-23", "run", "x", "planned", "app_plan", "t"]),
    ("overlay_profile", "user_id, updated_at", ["u", "t"]),
    ("health_age_daily", "user_id, local_date, formula_v, offset_y, factors_json, computed_at", ["u", "2026-11-23", 1, 0.0, "[]", "t"]),
]


@pytest.mark.parametrize("table,cols,vals", NULL_CASES)
def test_every_not_null_column_refuses_null(oc, table, cols, vals):
    names = [x.strip() for x in cols.split(",")]
    vals = [oc.uid if v == "u" else v for v in vals]
    con = db.connect(oc.svc.s.db_path)
    try:
        for i, n in enumerate(names):
            bad = list(vals)
            bad[i] = None
            with pytest.raises(sqlite3.IntegrityError):
                con.execute(f"INSERT INTO {table} ({cols}) VALUES ({','.join('?' * len(names))})", bad)
        con.execute(f"INSERT INTO {table} ({cols}) VALUES ({','.join('?' * len(names))})", vals)   # the full row is fine
        con.rollback()
    finally:
        con.close()


def test_check_constraints_refuse_bad_values_and_nullable_checks_allow_null_only_where_meant(oc):
    con = db.connect(oc.svc.s.db_path)
    try:
        for sql, args in (("INSERT INTO daily_habits VALUES (?,?,?,?,?,?,?,?)", (oc.uid, "d", "mood", "yes", "t", "run", None, 1)),
                          ("INSERT INTO daily_habits VALUES (?,?,?,?,?,?,?,?)", (oc.uid, "d", "food", "maybe", "t", "run", None, 1)),
                          ("INSERT INTO daily_habits VALUES (?,?,?,?,?,?,?,?)", (oc.uid, "d", "food", "yes", "t", "web", None, 1)),
                          ("INSERT INTO overlay_profile (user_id, sex, updated_at) VALUES (?,?,?)", (oc.uid, "x", "t")),
                          ("INSERT INTO overlay_profile (user_id, vo2_method, updated_at) VALUES (?,?,?)", (oc.uid, "lab", "t")),
                          ("INSERT INTO devices (token_hash, user_id, created_at, app) VALUES (?,?,?,?)", ("h", oc.uid, "t", "web")),
                          ("INSERT INTO devices (token_hash, user_id, created_at, app) VALUES (?,?,?,?)", ("h2", oc.uid, "t", None))):
            with pytest.raises(sqlite3.IntegrityError):
                con.execute(sql, args)
        # sex and vo2_method are deliberately nullable (B2: not on the server)
        con.execute("INSERT INTO overlay_profile (user_id, sex, vo2_method, updated_at) VALUES (?,?,?,?)", (oc.uid, None, None, "t"))
        con.rollback()
    finally:
        con.close()


def test_delete_me_removes_overlay_rows(oc):
    on(oc)
    h = auth(oc.token)
    oc.post("/v1/overlay/habits", json={"edits": [edit("op-llll01", today_of(oc) - timedelta(days=1), "food", "yes")]}, headers=h)
    oc.put("/v1/overlay/profile", json={"birth_year": 1980}, headers=h)
    assert oc.delete("/v1/me", headers=h).status_code == 200
    for t in ("daily_habits", "overlay_profile"):
        assert q(oc, f"SELECT COUNT(*) n FROM {t}")[0]["n"] == 0


def test_the_nightly_backup_keeps_the_overlay_tables(oc, tmp_path):
    """B5c (Ricki, 24-Nov): the overlay tables are backed up; a restore brings every row back."""
    from companion.backup import PRIVATE_TABLES, backup, restore
    assert not {"daily_habits", "week_slots", "overlay_profile", "health_age_daily"} & set(PRIVATE_TABLES)
    on(oc)
    h = auth(oc.token)
    y = today_of(oc) - timedelta(days=1)
    oc.post("/v1/overlay/habits", json={"edits": [edit("op-bkup01", y, "food", "yes")]}, headers=h)
    oc.put("/v1/overlay/profile", json={"birth_year": 1982, "sex": "m"}, headers=h)
    oc.put("/v1/overlay/week-plan", json={"monday": (y - timedelta(days=y.weekday())).isoformat(),
                                          "slots": [{"slot_id": "a", "date": y.isoformat(), "kind": "run", "title": "x"}]}, headers=h)
    with db.tx(oc.svc.s.db_path) as c:
        c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, factors_json, computed_at) "
                  "VALUES (?,?,?,?,?,?,?,?)", (oc.uid, y.isoformat(), 1, 44, -1.0, 43, "[]", iso(now_utc())))
    key = tmp_path / "k.key"
    key.write_bytes(b"k" * 32)
    enc = backup(oc.svc.s.db_path, str(tmp_path / "bk"), str(key))
    out = str(tmp_path / "restored.db")
    restore(enc, out, str(key))
    c = sqlite3.connect(out)
    for t in ("daily_habits", "week_slots", "overlay_profile", "health_age_daily"):
        assert c.execute(f"SELECT COUNT(*) FROM {t} WHERE user_id=?", (oc.uid,)).fetchone()[0] == 1, t


# ================================================================= B1: a Gym enrol never revokes Run
def enrol_app(c, app, ref=OWNER):
    st = c.post("/v1/enrol/start", json={"app": app}).json()
    assert post_tg(c, tg_update(next(_upd), f"/start {st['nonce']}", ref)).status_code == 200
    assert status(c, st)["state"] == "awaiting_code"
    r = confirm(c, st, chat_code(c, st["nonce"]))
    assert r.status_code == 200, r.text
    return r.json()["token"]


def test_b1_a_gym_confirm_leaves_runs_token_and_consent_intact(oc):
    h = auth(oc.token)
    assert oc.put("/v1/me/consent", json={"consent_version": 2}, headers=h).status_code == 200
    assert oc.put("/v1/me/settings", json={"weather": True}, headers=h).status_code == 200
    g = enrol_app(oc, "gym")
    assert oc.get("/v1/me", headers=h).status_code == 200              # Run's token still works
    assert oc.get("/v1/me", headers=auth(g)).status_code == 404        # Gym's works, but not on account routes (token scope)
    assert oc.get("/v1/overlay", headers=auth(g)).status_code == 404   # a known Gym token: refused by scope, not 401
    u = q(oc, "SELECT checkin_consent, weather_optin FROM users")[0]
    assert u == {"checkin_consent": 2, "weather_optin": 1}
    assert sorted(r["app"] for r in q(oc, "SELECT app FROM devices")) == ["gym", "run"]
    # a second Gym enrol rotates Gym's token only
    g2 = enrol_app(oc, "gym")
    assert oc.get("/v1/me", headers=auth(g)).status_code == 401
    assert oc.get("/v1/me", headers=auth(g2)).status_code == 404 and oc.get("/v1/me", headers=h).status_code == 200   # 404 = known


def test_b1_a_run_reenrol_still_rotates_runs_token_and_resets_consent(oc):
    h = auth(oc.token)
    oc.put("/v1/me/consent", json={"consent_version": 2}, headers=h)
    g = enrol_app(oc, "gym")
    r2 = enrol(oc)
    assert oc.get("/v1/me", headers=h).status_code == 401
    assert oc.get("/v1/me", headers=auth(r2)).status_code == 200 and oc.get("/v1/me", headers=auth(g)).status_code == 404   # 404 = known token, other app
    assert q(oc, "SELECT checkin_consent FROM users")[0]["checkin_consent"] is None


def test_b1_enrol_start_body_is_optional_and_strict(oc):
    assert oc.post("/v1/enrol/start").status_code == 200
    assert oc.post("/v1/enrol/start", json={}).status_code == 200
    assert oc.post("/v1/enrol/start", json={"app": "web"}).status_code == 422
    assert oc.post("/v1/enrol/start", json={"app": "gym", "x": 1}).status_code == 422


def test_b1_old_devices_table_gets_the_app_column_as_run(tmp_path):
    p = str(tmp_path / "old.db")
    c = sqlite3.connect(p)
    c.executescript("CREATE TABLE users (id TEXT PRIMARY KEY, channel TEXT NOT NULL, chat_ref TEXT NOT NULL, created_at TEXT NOT NULL);"
                    "CREATE TABLE devices (token_hash TEXT PRIMARY KEY, user_id TEXT NOT NULL, created_at TEXT NOT NULL);"
                    "CREATE TABLE enrolments (nonce TEXT PRIMARY KEY, created_at TEXT NOT NULL, expires_at TEXT NOT NULL, poll_hash TEXT NOT NULL);"
                    "INSERT INTO users VALUES ('u_a','telegram','1','2026-01-01T00:00:00Z');"
                    "INSERT INTO devices VALUES ('h','u_a','2026-01-01T00:00:00Z');")
    c.commit()
    c.close()
    db.init(p)
    c = sqlite3.connect(p)
    assert c.execute("SELECT app FROM devices").fetchone()[0] == "run"
    assert "app" in [r[1] for r in c.execute("PRAGMA table_info(enrolments)")]
    assert {"overlay_optin", "last_overlay_at"} <= {r[1] for r in c.execute("PRAGMA table_info(users)")}
    db.init(p)   # idempotent


# ================================================================= B5b: the idle purge
T0 = datetime(2026, 11, 24, 12, 0, tzinfo=timezone.utc)


def _idle_user(c, uid, ref, created, last_run, last_overlay):
    with db.tx(c.svc.s.db_path) as con:
        con.execute("INSERT INTO users (id, channel, chat_ref, created_at, last_run_utc, last_overlay_at, tester_no) "
                    "VALUES (?,?,?,?,?,?,?)", (uid, "telegram", ref, iso(created), last_run and iso(last_run),
                                                last_overlay and iso(last_overlay), 900 + int(ref[-2:])))
        con.execute("INSERT INTO devices (token_hash, user_id, created_at) VALUES (?,?,?)", (f"h{uid}", uid, iso(created)))


def test_b5b_a_user_with_null_last_overlay_at_is_still_purged_at_183_days(oc):
    old = T0 - timedelta(days=200)
    _idle_user(oc, "u_nullovl", "900000001", old, T0 - timedelta(days=184), None)
    _idle_user(oc, "u_nullall", "900000002", old, None, None)
    oc.svc.purge(T0)
    left = {r["id"] for r in q(oc, "SELECT id FROM users")}
    assert "u_nullovl" not in left and "u_nullall" not in left


def test_b5b_overlay_use_keeps_an_otherwise_idle_runner(oc):
    old = T0 - timedelta(days=300)
    _idle_user(oc, "u_ovl", "900000003", old, T0 - timedelta(days=250), T0 - timedelta(days=10))
    _idle_user(oc, "u_ovlonly", "900000004", old, None, T0 - timedelta(days=10))
    oc.svc.purge(T0)
    left = {r["id"] for r in q(oc, "SELECT id FROM users")}
    assert {"u_ovl", "u_ovlonly"} <= left


def test_b5b_overlay_writes_stamp_last_overlay_at(oc):
    on(oc)
    oc.post("/v1/overlay/habits", json={"edits": [edit("op-mmmm01", today_of(oc) - timedelta(days=1), "food", "yes")]},
            headers=auth(oc.token))
    assert q(oc, "SELECT last_overlay_at FROM users")[0]["last_overlay_at"] is not None


def test_b5a_the_14_day_checkin_purge_leaves_habits_alone(oc):
    on(oc)
    with db.tx(oc.svc.s.db_path) as c:
        c.execute("INSERT INTO daily_habits VALUES (?,?,?,?,?,?,?,?)", (oc.uid, "2026-08-01", "food", "yes", "2026-08-02T07:00:00Z", "run", None, 1))
        c.execute("UPDATE users SET last_run_utc=? WHERE id=?", (iso(T0), oc.uid))
    oc.svc.purge(T0)
    assert q(oc, "SELECT COUNT(*) n FROM daily_habits")[0]["n"] == 1


# ================================================================= coach: get_checkins carries a 28-d habits block while the overlay is on
def test_coach_get_checkins_has_habits_only_while_the_overlay_is_on(oc):
    from companion.coach.tools import ReadTools
    import json as _json
    schemas = _json.load(open(oc.svc.s.coach_dir + "/tools.json"))
    schemas = schemas["tools"] if isinstance(schemas, dict) else schemas
    y = today_of(oc) - timedelta(days=1)
    tools = ReadTools(oc.svc, schemas, oc.uid, now_utc())
    assert "habits" not in tools.get_checkins()
    on(oc)
    h = auth(oc.token)
    oc.post("/v1/overlay/habits", json={"edits": [edit("op-cg0001", y, "food", "no")]}, headers=h)
    assert "habits" not in tools.get_checkins()   # round 2: the overlay is on but the coach gate is not: no habits block
    oc.svc.coach.gate = lambda c, uid: None       # the coach gate passes (this app has no coach configured)
    h = auth(oc.token)
    oc.post("/v1/overlay/habits", json={"edits": [edit("op-nnnn01", y, "food", "no"), edit("op-nnnn02", y, "alcohol", "lot"),
                                                  edit("op-nnnn03", y, "sleep", None)]}, headers=h)   # a cleared row is unanswered
    with db.tx(oc.svc.s.db_path) as c:   # older than 28 days: left out
        c.execute("INSERT INTO daily_habits VALUES (?,?,?,?,?, 'run', NULL, 9)", (oc.uid, (y - timedelta(days=40)).isoformat(), "food", "yes", iso(now_utc())))
    got = ReadTools(oc.svc, schemas, oc.uid, now_utc()).get_checkins()["habits"]
    assert got["days"] == [{"day": y.isoformat(), "weekday": got["days"][0]["weekday"], "food": "no", "alcohol": "lot"}]
    assert "unknown" in got["meaning"]["missing"]
    oc.delete("/v1/overlay", headers=h)
    assert "habits" not in ReadTools(oc.svc, schemas, oc.uid, now_utc()).get_checkins()


def test_tools_json_mentions_the_habits_block():
    import json as _json
    import os as _os
    p = _os.path.join(_os.path.dirname(__file__), "..", "..", "coach", "tools.json")
    d = _json.load(open(p))
    tools = d["tools"] if isinstance(d, dict) else d
    desc = next(t["description"] for t in tools if t["name"] == "get_checkins")
    assert "habits" in desc and "28 days" in desc


def test_the_app_columns_refuse_null(oc):
    con = db.connect(oc.svc.s.db_path)
    try:
        with pytest.raises(sqlite3.IntegrityError):
            con.execute("INSERT INTO devices (token_hash, user_id, created_at, app) VALUES (?,?,?,?)", ("hn", oc.uid, "t", None))
        with pytest.raises(sqlite3.IntegrityError):
            con.execute("INSERT INTO enrolments (nonce, created_at, expires_at, poll_hash, app) VALUES (?,?,?,?,?)", ("n", "t", "t", "p", None))
        with pytest.raises(sqlite3.IntegrityError):
            con.execute("INSERT INTO enrolments (nonce, created_at, expires_at, poll_hash, app) VALUES (?,?,?,?,?)", ("n2", "t", "t", "p", "web"))
        with pytest.raises(sqlite3.IntegrityError):
            con.execute("UPDATE users SET overlay_optin=NULL WHERE id=?", (oc.uid,))
        con.rollback()
    finally:
        con.close()


# ================================================================= copy: a separate habits line, only with the overlay and the coach on
def test_goes_to_has_the_habits_line_only_with_overlay_and_coach_on(oc):
    from companion.service import HABITS_TO_COACH
    svc = oc.svc
    assert HABITS_TO_COACH in svc._model_recipients(True, True)
    for coach_on, overlay_on in ((True, False), (False, True), (False, False)):
        assert HABITS_TO_COACH not in svc._model_recipients(coach_on, overlay_on)
    on(oc)   # overlay on, coach off (no coach in this app): the export lists no habits line
    assert HABITS_TO_COACH not in oc.get("/v1/me", headers=auth(oc.token)).json()["goes_to"]


# ================================================================= review round 4
def test_b7_window_uses_the_runners_zone_not_utc(oc, monkeypatch):
    """12:00Z on 24-Nov is 01:00 on 25-Nov in Auckland (NZDT, +13). Local M = 25-Nov: 24-Nov (local M-1) is editable and
    21-Nov (local M-4) is not. In UTC, M would be 24-Nov: 24-Nov would be rejected and 21-Nov accepted."""
    noon = datetime(2026, 11, 24, 12, 0, tzinfo=timezone.utc)
    monkeypatch.setattr(overlay_mod, "now_utc", lambda: noon)
    assert oc.put("/v1/me/timezone", json={"zone_id": "Pacific/Auckland"}, headers=auth(oc.token)).status_code == 200
    on(oc)
    r = oc.post("/v1/overlay/habits", json={"edits": [edit("op-zone01", date(2026, 11, 24), "food", "yes", noon),
                                                      edit("op-zone02", date(2026, 11, 21), "food", "yes", noon)]},
                headers=auth(oc.token)).json()
    assert [x["status"] for x in r["results"]] == ["applied", "rejected"]
    assert oc.get("/v1/overlay", headers=auth(oc.token)).json()["today"] == "2026-11-25"


def test_an_op_id_replay_never_overwrites_a_newer_edit(oc):
    """Review P3-1: A, then B with the same edited_at (B wins), then A again: answered applied, B stays."""
    on(oc)
    y = today_of(oc) - timedelta(days=1)
    t = now_utc() - timedelta(minutes=1)
    a = edit("op-replA1", y, "food", "yes", t)
    oc.post("/v1/overlay/habits", json={"edits": [a]}, headers=auth(oc.token))
    oc.post("/v1/overlay/habits", json={"edits": [edit("op-replB1", y, "food", "no", t)]}, headers=auth(oc.token))
    r = oc.post("/v1/overlay/habits", json={"edits": [a]}, headers=auth(oc.token)).json()
    assert r["results"] == [{"op_id": "op-replA1", "status": "applied"}]
    assert q(oc, "SELECT value, op_id FROM daily_habits") == [{"value": "no", "op_id": "op-replB1"}]


def test_applied_op_ids_are_purged_after_8_days_and_go_with_the_overlay(oc):
    on(oc)
    oc.post("/v1/overlay/habits", json={"edits": [edit("op-purg01", today_of(oc) - timedelta(days=1), "food", "yes")]},
            headers=auth(oc.token))
    assert len(q(oc, "SELECT * FROM habit_ops")) == 1
    with db.tx(oc.svc.s.db_path) as c:
        c.execute("UPDATE users SET last_run_utc=?", (iso(FROZEN),))
    oc.svc.purge(FROZEN + timedelta(days=7))
    assert len(q(oc, "SELECT * FROM habit_ops")) == 1
    oc.svc.purge(FROZEN + timedelta(days=9))
    assert q(oc, "SELECT * FROM habit_ops") == []
    oc.post("/v1/overlay/habits", json={"edits": [edit("op-purg02", today_of(oc) - timedelta(days=1), "food", "no")]},
            headers=auth(oc.token))
    oc.delete("/v1/overlay/data", headers=auth(oc.token))
    assert q(oc, "SELECT * FROM habit_ops") == []


def test_habit_ops_columns_refuse_null(oc):
    cols = ["user_id", "op_id", "day", "row", "applied_at"]
    vals = [oc.uid, "op-x", "2026-11-23", "food", "t"]
    con = db.connect(oc.svc.s.db_path)
    try:
        for i in range(len(cols)):
            bad = list(vals)
            bad[i] = None
            with pytest.raises(sqlite3.IntegrityError):
                con.execute(f"INSERT INTO habit_ops ({','.join(cols)}) VALUES (?,?,?,?,?)", bad)
        con.rollback()
    finally:
        con.close()


def test_delete_is_never_rate_limited(oc):
    """Review P3-2: after the 120 calls an hour are used up, switching off still works."""
    on(oc)
    codes = [oc.get("/v1/overlay", headers=auth(oc.token)).status_code for _ in range(120)]
    assert codes[-1] == 429
    assert oc.delete("/v1/overlay", headers=auth(oc.token)).status_code == 200
    assert oc.post("/v1/overlay/off", headers=auth(oc.token)).status_code == 200
    assert oc.delete("/v1/overlay/data", headers=auth(oc.token)).status_code == 200


def test_week_text_refuses_bidi_and_zero_width_characters(oc):
    """Review P3-3 / r2: the overlay._HIDDEN set (bidi controls, invisible spaces, line separators) is refused in title and size."""
    on(oc)
    s = {"slot_id": "w1s1", "date": "2026-11-24", "kind": "run", "title": "Easy run"}
    for bad in ({"title": "Easy\u202erun"}, {"title": "Easy\u200brun"}, {"size": "40\u2066min"}, {"title": "\ufeffEasy"},
                {"title": "Easy\u2028run"}, {"title": "Easy\u200erun"}):
        r = oc.put("/v1/overlay/week-plan", json={"monday": "2026-11-23", "slots": [{**s, **bad}]}, headers=auth(oc.token))
        assert r.status_code == 422, bad
    assert oc.put("/v1/overlay/week-plan", json={"monday": "2026-11-23", "slots": [{**s, "title": "Läuft é ✓"}]},
                  headers=auth(oc.token)).status_code == 200
    # Review r2: the ZWJ inside emoji and the soft hyphen are not refused (only bidi, invisible spaces, separators).
    for ok in ("Run \U0001f3c3\u200d\u2640\ufe0f", "Tempo\u00adrun"):
        assert oc.put("/v1/overlay/week-plan", json={"monday": "2026-11-23", "slots": [{**s, "title": ok}]},
                      headers=auth(oc.token)).status_code == 200, ok
