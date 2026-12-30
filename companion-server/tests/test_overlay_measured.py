"""Health Supreme S2: the `health` app's enrolment and POST /v1/overlay/measured (B3, B7). Synthetic values only."""
import re
import sqlite3
from datetime import timedelta

import pytest

from companion import backup, db
from companion.timeutil import iso, parse_iso
from conftest import auth
from test_overlay import edit, enrol_app, frozen_clock, now_utc, oc, on, q, today_of  # noqa: F401  (fixtures)


def night(day, **over):
    base = {"day": day.isoformat(), "source": "strap", "computed_at": iso(now_utc() - timedelta(minutes=5)), "rhr": 57,
            "hrv_ms": 44.5, "sleep_min": 431, "sleep_mid_min": 195, "steps": 9123, "coverage_pct": 91.0}
    base.update(over)
    return base


def post(c, body, token):
    return c.post("/v1/overlay/measured", json=body, headers=auth(token))


@pytest.fixture
def hub(oc):
    on(oc)
    oc.hub = enrol_app(oc, "health")
    return oc


def test_health_enrol_is_the_same_runner_and_keeps_runs_token(hub):
    assert q(hub, "SELECT COUNT(*) n FROM users")[0]["n"] == 1
    assert sorted(r["app"] for r in q(hub, "SELECT app FROM devices")) == ["health", "run"]
    assert hub.get("/v1/overlay", headers=auth(hub.token)).status_code == 200
    r = hub.post("/v1/overlay/habits", json={"edits": [edit("op-hlth01", today_of(hub) - timedelta(days=1), "food", "yes")]},
                 headers=auth(hub.hub))
    assert r.json()["habits"][0]["source"] == "health"


def test_a_health_token_cannot_replace_runs_week_plan(hub):
    mon = today_of(hub) - timedelta(days=today_of(hub).weekday())
    slot = {"slot_id": "w1s1", "date": mon.isoformat(), "kind": "run", "title": "Easy run"}
    hub.put("/v1/overlay/week-plan", json={"monday": mon.isoformat(), "slots": [slot]}, headers=auth(hub.token))
    r = hub.put("/v1/overlay/week-plan", json={"monday": mon.isoformat(), "slots": []}, headers=auth(hub.hub))
    assert r.status_code == 404   # token scope (was 422 before it)
    assert q(hub, "SELECT COUNT(*) n FROM week_slots")[0]["n"] == 1
    assert q(hub, "SELECT COUNT(*) n FROM week_slots")[0]["n"] == 1


def test_gate_misses_are_404(oc):
    y = today_of(oc) - timedelta(days=1)
    assert post(oc, night(y), oc.token).status_code == 404   # not switched on
    assert post(oc, night(y), "nope-nope-nope").status_code == 401


def test_retry_rescore_out_of_order_and_two_sources(hub):
    day = today_of(hub)
    t0 = now_utc() - timedelta(hours=2)
    first = night(day, computed_at=iso(t0))
    assert post(hub, first, hub.hub).json() == {"status": "applied"}
    assert post(hub, first, hub.hub).json() == {"status": "applied"}          # retry
    assert post(hub, night(day, rhr=55, hrv_ms=None, computed_at=iso(t0 + timedelta(hours=1))), hub.hub).json()["status"] == "applied"
    assert post(hub, night(day, rhr=70, computed_at=iso(t0)), hub.hub).json() == {"status": "stale"}   # out of order
    assert q(hub, "SELECT rhr, hrv_ms FROM overlay_measured") == [{"rhr": 55, "hrv_ms": None}]
    assert post(hub, night(day, source="health_connect", rhr=60), hub.hub).json()["status"] == "applied"
    assert q(hub, "SELECT COUNT(*) n FROM overlay_measured")[0]["n"] == 2


def test_a_later_steps_upload_keeps_the_night_and_does_not_make_it_stale(hub):
    day = today_of(hub) - timedelta(days=1)
    t0 = now_utc() - timedelta(hours=20)
    only = {"day": day.isoformat(), "source": "strap"}
    assert post(hub, {**only, "computed_at": iso(t0 + timedelta(hours=18)), "steps": 11000}, hub.hub).json()["status"] == "applied"
    # the night was computed earlier and arrives late: still applied
    assert post(hub, {**only, "computed_at": iso(t0), "rhr": 52, "coverage_pct": 90}, hub.hub).json()["status"] == "applied"
    assert post(hub, {**only, "computed_at": iso(t0 + timedelta(hours=19)), "steps": 12000}, hub.hub).json()["status"] == "applied"
    assert q(hub, "SELECT rhr, coverage_pct, steps FROM overlay_measured") == [{"rhr": 52, "coverage_pct": 90.0, "steps": 12000}]
    # an explicit null still clears
    post(hub, {**only, "computed_at": iso(t0 + timedelta(hours=1)), "rhr": None}, hub.hub)
    assert q(hub, "SELECT rhr, steps FROM overlay_measured") == [{"rhr": None, "steps": 12000}]


def test_a_future_computed_at_cannot_lock_a_night(hub):
    day = today_of(hub)
    post(hub, night(day, computed_at="2099-01-01T00:00:00Z"), hub.hub)
    stored = parse_iso(q(hub, "SELECT night_at FROM overlay_measured")[0]["night_at"])
    assert stored == now_utc() + timedelta(minutes=2)


def test_backfill_is_limited_to_35_days(hub):
    today = today_of(hub)
    assert post(hub, night(today - timedelta(days=35)), hub.hub).json() == {"status": "applied"}
    for day in (today - timedelta(days=36), today + timedelta(days=1)):
        assert post(hub, night(day), hub.hub).json() == {"status": "rejected", "reason": "day"}
    assert q(hub, "SELECT COUNT(*) n FROM overlay_measured")[0]["n"] == 1


@pytest.mark.parametrize("over", [{"rhr": 29}, {"rhr": 121}, {"hrv_ms": 4.9}, {"hrv_ms": 251}, {"sleep_min": -1},
                                  {"sleep_min": 961}, {"sleep_mid_min": 1440}, {"steps": -1}, {"coverage_pct": 101},
                                  {"rhr": "57"}, {"source": "watch"}, {"computed_at": "2026-11-24T07:00:00"}, {"weight": 80}])
def test_bounds_and_extra_keys_are_422(hub, over):
    assert post(hub, night(today_of(hub), **over), hub.hub).status_code == 422


def test_every_value_is_nullable(hub):
    body = {"day": today_of(hub).isoformat(), "source": "strap", "computed_at": iso(now_utc())}
    assert post(hub, body, hub.hub).json() == {"status": "applied"}


def test_uploads_do_not_count_as_overlay_use_and_values_are_not_logged(hub, caplog):
    with db.tx(hub.svc.s.db_path) as c:
        c.execute("UPDATE users SET last_overlay_at='2026-01-01T00:00:00Z'")
    caplog.set_level("DEBUG", logger="companion")
    post(hub, night(today_of(hub), rhr=111, steps=98765), hub.hub)
    assert q(hub, "SELECT last_overlay_at FROM users")[0]["last_overlay_at"] == "2026-01-01T00:00:00Z"
    text = " ".join(r.getMessage() for r in caplog.records if r.name.startswith("companion"))
    assert "overlay measured" in text and "98765" not in text and "111" not in text


def test_export_backup_and_switch_off(hub, tmp_path):
    post(hub, night(today_of(hub)), hub.hub)
    assert hub.get("/v1/me", headers=auth(hub.token)).json()["measured"][0]["rhr"] == 57
    snap = sqlite3.connect(":memory:")
    snap.deserialize(backup._snapshot(hub.svc.s.db_path))
    assert snap.execute("SELECT COUNT(*) FROM overlay_measured").fetchone()[0] == 1   # in the backup, like the other overlay tables
    assert hub.delete("/v1/overlay", headers=auth(hub.token)).status_code == 200   # Run's switch-off; the hub's is /app
    assert post(hub, night(today_of(hub)), hub.hub).status_code == 404   # nothing new is taken
    assert q(hub, "SELECT rhr FROM overlay_measured") == [{"rhr": 57}]     # and what was there stays
    assert hub.delete("/v1/overlay/data", headers=auth(hub.token)).status_code == 200
    assert q(hub, "SELECT COUNT(*) n FROM overlay_measured")[0]["n"] == 0


def test_devices_without_the_app_column_are_added_then_widened(tmp_path):
    path = str(tmp_path / "older.db")
    old = db.SCHEMA
    for table in ("devices", "enrolments"):
        a = old.index(f"CREATE TABLE IF NOT EXISTS {table} (")
        b = old.index(");", a)
        block = "\n".join(line for line in old[a:b].split("\n") if not line.strip().startswith("app TEXT"))
        head, _, last = block.rstrip().rpartition("\n")
        code, sep, comment = last.partition("--")
        old = old[:a] + head + "\n" + code.rstrip().rstrip(",") + " " + sep + comment + "\n" + old[b:]
    c = sqlite3.connect(path)
    c.executescript(old)
    assert "app" not in {r[1] for r in c.execute("PRAGMA table_info(devices)")}
    c.close()
    db.init(path)
    c = db.connect(path)
    try:
        for table in ("devices", "enrolments"):
            sql = c.execute("SELECT sql FROM sqlite_master WHERE name=?", (table,)).fetchone()[0]
            assert "('run','gym','health')" in sql, table
    finally:
        c.close()


def test_an_old_database_is_widened_once_and_keeps_its_rows(tmp_path):
    path = str(tmp_path / "old.db")
    old = db.SCHEMA
    for _, narrow, wide in db._WIDEN_CHECKS:
        old = old.replace(wide, narrow)
    old = old.replace("  owner_app TEXT NOT NULL DEFAULT 'health',  -- whose token wrote it: health | gym. An app deletes only its own rows\n", "")
    old = re.sub(r"CREATE INDEX IF NOT EXISTS habit_(entries|score)\w* ON [^;]*;", "", old)
    for table in ("overlay_vitals", "habit_entries", "habit_entries_ops", "habit_score_daily"):   # newer than that database
        a = old.index(f"CREATE TABLE IF NOT EXISTS {table} (")
        old = old[:a] + old[old.index("\n);", a) + 3:]
    assert "'health'" not in old
    c = sqlite3.connect(path)
    c.executescript(old)
    c.execute("INSERT INTO users (id, channel, chat_ref, created_at) VALUES ('u_old','telegram','1','2026-01-01T00:00:00Z')")
    c.execute("INSERT INTO devices (token_hash, user_id, created_at, app) VALUES ('h1','u_old','2026-01-01T00:00:00Z','run')")
    c.execute("INSERT INTO daily_habits (user_id, day, row, value, edited_at, source, seq) VALUES "
              "('u_old','2026-01-01','food','yes','2026-01-01T00:00:00Z','run',1)")
    c.commit()
    c.close()
    db.init(path)
    db.init(path)   # idempotent
    c = db.connect(path)
    try:
        assert [tuple(r) for r in c.execute("SELECT token_hash, app FROM devices")] == [("h1", "run")]
        assert c.execute("SELECT COUNT(*) FROM daily_habits").fetchone()[0] == 1
        c.execute("INSERT INTO devices (token_hash, user_id, created_at, app) VALUES ('h2','u_old','t','health')")
        c.execute("INSERT INTO enrolments (nonce, created_at, expires_at, poll_hash, app) VALUES ('n','t','t','p','health')")
        c.execute("UPDATE daily_habits SET source='health'")
        assert c.execute("SELECT COUNT(*) FROM habit_entries").fetchone()[0] == 0
        assert c.execute("PRAGMA foreign_key_check").fetchall() == []
        assert c.execute("PRAGMA foreign_keys").fetchone()[0] == 1
        assert c.execute("SELECT COUNT(*) FROM sqlite_master WHERE name='daily_habits' AND sql LIKE '%ON DELETE CASCADE%'").fetchone()[0] == 1
    finally:
        c.close()
