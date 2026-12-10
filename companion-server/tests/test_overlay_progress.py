"""Health Supreme's daily Progress score on the server (fitness-score-link plan, phase 1). Synthetic values only.

Part 1, the rollback prep: the overlay_progress table goes with every delete (the whole overlay switch-off, the hub's app
delete, DELETE /v1/me, the idle purge, the user row's cascade), is exported and is in the nightly backup, before any route
writes it. So a later rollback to this release never leaves score rows behind."""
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
def test_the_whole_overlay_switch_off_removes_it(hub):
    insert(hub, today_of(hub))
    assert hub.delete("/v1/overlay", headers=auth(hub.token)).status_code == 200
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
