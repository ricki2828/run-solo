"""S5: per-app ownership of overlay week-plan slots (eng-review gym-supreme-programs B3/B4). Contract: OVERLAY_API.md.

Token scoping (fitness-score-link plan) refuses the week-plan route to a gym token (404). Gym's rows are still written
through the service with app "gym", so the ownership rules below stay tested for when Gym is given the route."""
import sqlite3
from datetime import timedelta

from companion import db
from companion.overlay import WeekPlanIn
from conftest import auth
from test_overlay import enrol_app, on, oc, q, today_of, frozen_clock  # noqa: F401  (fixtures)


def mon_of(oc):
    t = today_of(oc)
    return t - timedelta(days=t.weekday())


def put(oc, token, slots, mon=None):
    body = {"monday": (mon or mon_of(oc)).isoformat(), "slots": slots}
    r = oc.put("/v1/overlay/week-plan", json=body, headers=auth(token))
    uid, app = oc.svc.authenticate_device(token)
    if app == "gym":   # refused at the route (token scope); written as Gym through the service
        assert r.status_code == 404, r.text
        assert oc.svc.overlay.put_week_plan(uid, WeekPlanIn(**body), "gym") == len(slots)
        return r
    assert r.status_code == 200, r.text
    return r


def slot(sid, day, **kw):
    return {"slot_id": sid, "date": day.isoformat(), "kind": kw.pop("kind", "run"), "title": kw.pop("title", "x"), **kw}


def get(oc, token, others=False):
    uid, app = oc.svc.authenticate_device(token)
    if app == "gym":   # GET /v1/overlay is refused to Gym's token (scope); read as Gym through the service
        assert oc.get("/v1/overlay", headers=auth(token)).status_code == 404
        out = oc.svc.overlay.get(uid, app="gym", others=others)
        assert out is not None
        return out
    r = oc.get("/v1/overlay" + ("?with=others" if others else ""), headers=auth(token))
    assert r.status_code == 200, r.text
    return r.json()


def ids(wk):
    return [s["slot_id"] for s in wk["slots"]]


def both(oc):
    on(oc)
    return oc.token, enrol_app(oc, "gym")


# ---------------------------------------------------------------- migration
LEGACY = ("CREATE TABLE users (id TEXT PRIMARY KEY, channel TEXT NOT NULL, chat_ref TEXT NOT NULL, created_at TEXT NOT NULL);"
          "CREATE TABLE week_slots (user_id TEXT NOT NULL, slot_id TEXT NOT NULL, week_monday TEXT NOT NULL, date TEXT NOT NULL,"
          " kind TEXT NOT NULL, title TEXT NOT NULL, size TEXT, state TEXT NOT NULL, source TEXT NOT NULL, filled_by TEXT,"
          " updated_at TEXT NOT NULL, PRIMARY KEY (user_id, slot_id));"
          "INSERT INTO users VALUES ('u_a','telegram','1','2026-01-01T00:00:00Z');")


def _legacy_db(tmp_path):
    p = str(tmp_path / "old.db")
    c = sqlite3.connect(p)
    c.executescript(LEGACY)
    for sid, src in (("w1s1", "app_plan"), ("w1s2", "app_plan"), ("d20261124", "default"), ("m1", "manual")):
        c.execute("INSERT INTO week_slots VALUES ('u_a',?,'2026-11-23','2026-11-24','run','t',NULL,'planned',?,'run','2026-11-24T00:00:00Z')",
                  (sid, src))
    c.commit()
    c.close()
    return p


def test_migration_backfills_run_and_prefixes_once(tmp_path):
    p = _legacy_db(tmp_path)
    for _ in range(3):   # idempotent: never a double prefix
        db.init(p)
        c = sqlite3.connect(p)
        rows = dict(c.execute("SELECT slot_id, owner_app FROM week_slots").fetchall())
        c.close()
        assert rows == {"run:w1s1": "run", "run:w1s2": "run", "d20261124": None, "m1": None}


def test_migration_tolerates_a_column_that_already_exists(tmp_path):
    p = _legacy_db(tmp_path)
    c = sqlite3.connect(p)
    c.execute("ALTER TABLE week_slots ADD COLUMN owner_app TEXT")   # the "duplicate column" path
    c.commit()
    c.close()
    db.init(p)
    db.init(p)
    c = sqlite3.connect(p)
    assert {r[1] for r in c.execute("PRAGMA table_info(week_slots)")} >= {"owner_app", "effort"}
    assert c.execute("SELECT COUNT(*) FROM week_slots WHERE owner_app='run'").fetchone()[0] == 2


def test_a_legacy_run_row_is_served_unprefixed_after_migration(oc):
    on(oc)
    mon = mon_of(oc)
    with db.tx(oc.svc.s.db_path) as c:   # a pre-S5 row, then re-run the migration as a deploy would
        c.execute("INSERT INTO week_slots VALUES (?,?,?,?,?,?,?,?,?,?,?,NULL,NULL)",
                  (oc.uid, "w1s1", mon.isoformat(), mon.isoformat(), "run", "Easy", None, "planned", "app_plan", "run", "2026-11-24T00:00:00Z"))
    db.init(oc.svc.s.db_path)
    assert q(oc, "SELECT slot_id, owner_app FROM week_slots") == [{"slot_id": "run:w1s1", "owner_app": "run"}]
    assert ids(get(oc, oc.token)["week"]) == ["w1s1"]


# ---------------------------------------------------------------- PUT scoped to the token's app
def test_gym_put_keeps_run_rows_and_run_put_keeps_gym_rows(oc):
    run, gym = both(oc)
    mon = mon_of(oc)
    put(oc, run, [slot("a", mon, effort="long"), slot("b", mon + timedelta(days=1))])
    put(oc, gym, [slot("a", mon, kind="gym", title="Push")])        # same client id from both apps
    assert sorted(r["slot_id"] for r in q(oc, "SELECT slot_id FROM week_slots")) == ["gym:a", "run:a", "run:b"]
    put(oc, gym, [])                                                 # a Gym clear never deletes Run's rows
    assert sorted(r["slot_id"] for r in q(oc, "SELECT slot_id FROM week_slots")) == ["run:a", "run:b"]
    put(oc, gym, [slot("g1", mon, kind="gym")])
    put(oc, run, [])                                                 # and vice versa
    assert q(oc, "SELECT slot_id, owner_app, filled_by FROM week_slots") == [{"slot_id": "gym:g1", "owner_app": "gym", "filled_by": "gym"}]


def test_the_owner_comes_from_the_token_and_filled_by_follows_it(oc):
    run, gym = both(oc)
    put(oc, run, [slot("a", mon_of(oc))])
    put(oc, gym, [slot("a", mon_of(oc))])
    assert {r["slot_id"]: (r["owner_app"], r["filled_by"]) for r in q(oc, "SELECT * FROM week_slots")} == {
        "run:a": ("run", "run"), "gym:a": ("gym", "gym")}


def test_a_request_field_cannot_name_the_owner_and_extra_forbid_holds(oc):
    run, _ = both(oc)
    mon = mon_of(oc)
    h = auth(run)
    assert oc.put("/v1/overlay/week-plan", json={"monday": mon.isoformat(), "slots": [], "owner_app": "gym"}, headers=h).status_code == 422
    assert oc.put("/v1/overlay/week-plan", json={"monday": mon.isoformat(), "slots": [{**slot("a", mon), "owner_app": "gym"}]},
                  headers=h).status_code == 422
    assert oc.put("/v1/overlay/week-plan", json={"monday": mon.isoformat(), "slots": [{**slot("a", mon), "effort": "sprint"}]},
                  headers=h).status_code == 422
    assert oc.put("/v1/overlay/week-plan", json={"monday": mon.isoformat(), "slots": [{**slot("a", mon), "slot_id": "run:a"}]},
                  headers=h).status_code == 422    # a client id never carries a colon


def test_an_old_client_payload_without_effort_is_200_and_unchanged(oc):
    on(oc)
    mon = mon_of(oc)
    r = put(oc, oc.token, [{"slot_id": "w1s1", "date": mon.isoformat(), "kind": "run", "title": "Easy run", "size": "40 min", "state": "planned"}])
    assert r.json() == {"status": "ok", "slots": 1}
    assert get(oc, oc.token)["week"]["slots"] == [
        {"slot_id": "w1s1", "date": mon.isoformat(), "kind": "run", "title": "Easy run", "size": "40 min", "state": "planned", "source": "app_plan"}]


def test_effort_is_stored_and_returned(oc):
    on(oc)
    mon = mon_of(oc)
    put(oc, oc.token, [slot("a", mon, effort="hard"), slot("b", mon + timedelta(days=1))])
    s = {x["slot_id"]: x for x in get(oc, oc.token)["week"]["slots"]}
    assert s["a"]["effort"] == "hard" and "effort" not in s["b"]


# ---------------------------------------------------------------- GET: own rows, next_week, caps, ?with=others
def test_caps_and_next_week_are_in_get(oc):
    on(oc)
    g = get(oc, oc.token)
    assert g["caps"] == {"plan_ownership": True}
    nxt = mon_of(oc) + timedelta(days=7)
    assert g["next_week"] == {"monday": nxt.isoformat(), "source": "none", "slots": []}
    put(oc, oc.token, [slot("n1", nxt, effort="long")])
    assert get(oc, oc.token)["next_week"]["slots"][0]["slot_id"] == "n1"
    assert get(oc, oc.token)["next_week"]["source"] == "app_plan"
    assert on(oc)["caps"] == {"plan_ownership": True}      # PUT /v1/overlay carries it too


def test_get_default_hides_foreign_rows_and_with_others_shows_them_prefixed(oc):
    run, gym = both(oc)
    mon = mon_of(oc)
    put(oc, run, [slot("a", mon)])
    put(oc, gym, [slot("g", mon + timedelta(days=1), kind="gym")])
    assert ids(get(oc, run)["week"]) == ["a"] and ids(get(oc, gym)["week"]) == ["g"]
    o = get(oc, run, others=True)["week"]["slots"]
    assert [(s["slot_id"], s["owner_app"]) for s in o] == [("a", "run"), ("gym:g", "gym")]
    o = get(oc, gym, others=True)["week"]["slots"]
    assert [(s["slot_id"], s["owner_app"]) for s in o] == [("run:a", "run"), ("g", "gym")]
    assert "owner_app" not in get(oc, run)["week"]["slots"][0]
    # next week follows the same rule
    nxt = mon + timedelta(days=7)
    put(oc, gym, [slot("g", mon + timedelta(days=1), kind="gym"), slot("g2", nxt, kind="gym")])
    assert get(oc, run)["next_week"]["slots"] == []
    assert ids(get(oc, run, others=True)["next_week"]) == ["gym:g2"]


def test_with_value_other_than_others_is_422(oc):
    on(oc)
    assert oc.get("/v1/overlay?with=everything", headers=auth(oc.token)).status_code == 422


def test_gym_only_week_leaves_run_on_its_default_plan(oc):
    run, gym = both(oc)
    put(oc, gym, [slot("g", mon_of(oc), kind="gym")])
    assert get(oc, run)["week"]["source"] == "default"


def test_owner_less_rows_are_returned_unchanged_and_never_deleted_by_a_put(oc):
    run, _ = both(oc)
    mon = mon_of(oc)
    with db.tx(oc.svc.s.db_path) as c:
        c.execute("INSERT INTO week_slots (user_id, slot_id, week_monday, date, kind, title, state, source, updated_at) "
                  "VALUES (?,?,?,?,?,?,?,?,?)", (oc.uid, "coach_1", mon.isoformat(), mon.isoformat(), "rest", "Rest", "planned", "coach", "2026-11-24T00:00:00Z"))
    put(oc, run, [slot("a", mon)])
    put(oc, run, [])
    assert q(oc, "SELECT slot_id, owner_app FROM week_slots") == [{"slot_id": "coach_1", "owner_app": None}]
    assert ids(get(oc, run)["week"]) == ["coach_1"]


# ---------------------------------------------------------------- DELETE /v1/overlay/app
def test_delete_app_from_gym_removes_gym_slots_and_summaries_only(oc):
    run, gym = both(oc)
    mon = mon_of(oc)
    h = auth(run)
    oc.post("/v1/overlay/habits", json={"edits": [{"op_id": "op-own001", "day": (today_of(oc) - timedelta(days=1)).isoformat(),
                                                   "row": "food", "value": "yes", "edited_at": "2026-11-24T09:00:00+00:00"}]}, headers=h)
    put(oc, run, [slot("a", mon)])
    put(oc, gym, [slot("g", mon, kind="gym")])
    with db.tx(oc.svc.s.db_path) as c:   # S2's table (gym only by construction) may not exist yet: stand it in
        c.execute("CREATE TABLE workout_summaries (user_id TEXT NOT NULL, id TEXT NOT NULL, body TEXT)")
        c.execute("INSERT INTO workout_summaries VALUES (?, 'w1', '{}')", (oc.uid,))
        c.execute("INSERT INTO workout_summaries VALUES ('someone_else', 'w2', '{}')")
    r = oc.delete("/v1/overlay/app", headers=auth(gym))
    assert r.status_code == 200 and r.json() == {"status": "ok", "app": "gym", "slots": 1, "workout_summaries": 1}
    assert [x["slot_id"] for x in q(oc, "SELECT slot_id FROM week_slots")] == ["run:a"]
    assert q(oc, "SELECT user_id FROM workout_summaries") == [{"user_id": "someone_else"}]
    assert q(oc, "SELECT COUNT(*) n FROM daily_habits")[0]["n"] == 1
    assert q(oc, "SELECT overlay_optin FROM users")[0]["overlay_optin"] == 1
    assert get(oc, run)["habits"]


def test_delete_app_without_a_summaries_table_still_works(oc):
    run, gym = both(oc)
    put(oc, gym, [slot("g", mon_of(oc), kind="gym")])
    assert oc.delete("/v1/overlay/app", headers=auth(gym)).json()["slots"] == 1


def test_delete_app_from_run_never_touches_gym_and_never_summaries(oc):
    run, gym = both(oc)
    mon = mon_of(oc)
    put(oc, run, [slot("a", mon)])
    put(oc, gym, [slot("g", mon, kind="gym")])
    assert oc.delete("/v1/overlay/app", headers=auth(run)).json()["slots"] == 1
    assert [x["slot_id"] for x in q(oc, "SELECT slot_id FROM week_slots")] == ["gym:g"]


def test_delete_app_needs_a_token_and_is_never_rate_limited_or_gated(oc):
    run, gym = both(oc)
    assert oc.delete("/v1/overlay/app").status_code == 401
    assert oc.delete("/v1/overlay/app", headers=auth("nope")).status_code == 401
    for _ in range(130):
        assert oc.delete("/v1/overlay/app", headers=auth(gym)).status_code == 200


def test_the_whole_overlay_delete_still_wipes_every_apps_rows(oc):
    run, gym = both(oc)
    mon = mon_of(oc)
    put(oc, run, [slot("a", mon)])
    put(oc, gym, [slot("g", mon, kind="gym")])
    assert oc.delete("/v1/overlay", headers=auth(run)).status_code == 200
    assert q(oc, "SELECT COUNT(*) n FROM week_slots")[0]["n"] == 2   # switched off: kept
    assert oc.delete("/v1/overlay/data", headers=auth(run)).status_code == 200
    assert q(oc, "SELECT COUNT(*) n FROM week_slots")[0]["n"] == 0


# ---------------------------------------------------------------- export
def test_export_lists_owner_app_and_the_stored_ids(oc):
    run, gym = both(oc)
    mon = mon_of(oc)
    put(oc, run, [slot("a", mon, effort="easy")])
    put(oc, gym, [slot("g", mon, kind="gym")])
    ws = oc.get("/v1/me", headers=auth(run)).json()["week_slots"]
    assert {(w["slot_id"], w["owner_app"], w["effort"]) for w in ws} == {("run:a", "run", "easy"), ("gym:g", "gym", None)}
