"""Deck fitness (contract v1, sections 1 to 4): vitals/bests writes, pure metric math, internal read and talk-to-coach.

All values are synthetic.
"""
from __future__ import annotations

import json
import logging
import os
import re
import sqlite3
from datetime import date, datetime, timedelta, timezone

import httpx
import pytest
from fastapi.testclient import TestClient

from companion import backup, db, deck_fitness as df
from companion.app import create_app
from companion.channels import TelegramChannel
from companion.config import Settings
from companion.overlay import UserLimiter
from companion.timeutil import iso
from companion.timeutil import now_utc as real_now
from conftest import OWNER, auth, coach_text, enrol, make_settings, run_payload, shape_payload
from test_overlay import FROZEN, enrol_app, frozen_clock, now_utc, oc, on, q, today_of  # noqa: F401  (fixtures)

DECK_TOKEN = "deck-secret-token-for-tests-only"
OTHER = "444555666"


def deck_auth(token: str = DECK_TOKEN) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def vital_item(day: date, metric: str, value, *, low=None, high=None, at: datetime | None = None, **extra) -> dict:
    d = {
        "day": day.isoformat(),
        "metric": metric,
        "value": value,
        "computed_at": iso(at or (now_utc() - timedelta(minutes=5))),
        **extra,
    }
    if low is not None:
        d["low"] = low
    if high is not None:
        d["high"] = high
    return d


@pytest.fixture
def dc(oc, monkeypatch):
    """Runner with overlay on, health + gym tokens enrolled, deck_fitness enabled and deck_token/deck_user set."""
    monkeypatch.setattr(df, "now_utc", now_utc)
    object.__setattr__(oc.svc.s, "deck_fitness", True)
    object.__setattr__(oc.svc.s, "deck_token", DECK_TOKEN)
    object.__setattr__(oc.svc.s, "deck_user", oc.uid)
    on(oc)
    oc.hub = enrol_app(oc, "health")
    oc.gym = enrol_app(oc, "gym")
    return oc


# ================================================================================================= settings & secrets
def test_settings_defaults_and_env_parsing_and_repr_hides_token():
    base = {"COMPANION_PEPPER": "p" * 20}
    s0 = Settings.from_env(base)
    assert s0.deck_fitness is False
    assert s0.deck_token is None
    assert s0.deck_user is None

    s_empty = Settings.from_env({**base, "COMPANION_DECK_FITNESS": "1", "COMPANION_DECK_TOKEN": "   ", "COMPANION_DECK_USER": ""})
    assert s_empty.deck_fitness is True
    assert s_empty.deck_token is None
    assert s_empty.deck_user is None

    s1 = Settings.from_env({
        **base,
        "COMPANION_DECK_FITNESS": "true",
        "COMPANION_DECK_TOKEN": "top-secret-deck-tok-999",
        "COMPANION_DECK_USER": "u_abcdefghijkl",
    })
    assert s1.deck_fitness is True
    assert s1.deck_token == "top-secret-deck-tok-999"
    assert s1.deck_user == "u_abcdefghijkl"
    assert "top-secret-deck-tok-999" not in repr(s1)


# ================================================================================================= feature switch off
def test_feature_switch_off_returns_404_and_leaves_get_overlay_unchanged(oc):
    on(oc)
    hub = enrol_app(oc, "health")
    gym = enrol_app(oc, "gym")
    object.__setattr__(oc.svc.s, "deck_token", DECK_TOKEN)
    object.__setattr__(oc.svc.s, "deck_user", oc.uid)
    assert oc.svc.s.deck_fitness is False

    before = oc.get("/v1/overlay", headers=auth(oc.token)).content
    t = today_of(oc)

    # New write routes and internal routes all answer 404 when switch is off
    assert oc.post("/v1/overlay/vitals", json={"items": [vital_item(t, "recovery", 65)]}, headers=auth(hub)).status_code == 404
    assert oc.post("/v1/gym/bests", json={"items": [vital_item(t, "chin_ups", 10)]}, headers=auth(gym)).status_code == 404
    assert oc.get("/internal/deck/fitness", headers=deck_auth()).status_code == 404
    assert oc.get("/internal/deck/trend?metric=weight_kg", headers=deck_auth()).status_code == 404
    assert oc.post("/internal/coach/message", json={"msg_id": "deckmsg-0001", "text": "hello"}, headers=deck_auth()).status_code == 404
    assert oc.get("/internal/coach/reply?msg_id=deckmsg-0001", headers=deck_auth()).status_code == 404

    # GET /v1/overlay stays unchanged byte for byte
    assert oc.get("/v1/overlay", headers=auth(oc.token)).content == before

    # PUT /v1/overlay/profile does not write vo2 to overlay_vitals when switch is off
    assert oc.put("/v1/overlay/profile", json={
        "birth_year": 1985, "sex": "m",
        "vo2": {"value": 51.0, "method": "vdot", "as_of": t.isoformat()},
    }, headers=auth(oc.token)).status_code == 200
    assert q(oc, "SELECT * FROM overlay_vitals") == []
    assert df.seed_vo2_once(oc.svc.s.db_path, enabled=False) == 0
    assert q(oc, "SELECT * FROM overlay_vitals") == []

    # DELETE /v1/overlay/vitals and DELETE /v1/gym/bests still work with switch off
    assert oc.delete("/v1/overlay/vitals", headers=auth(hub)).json() == {"status": "ok", "removed": 0}
    assert oc.delete("/v1/gym/bests", headers=auth(gym)).json() == {"status": "ok", "removed": 0}


# ================================================================================================= section 1 & 2: writes
def test_vitals_and_gym_bests_happy_path_and_tombstones(dc):
    t = today_of(dc)
    r = dc.post("/v1/overlay/vitals", json={"items": [
        vital_item(t, "recovery", 72),
        vital_item(t, "strain", 10.4, low=8.0, high=12.0),
        vital_item(t, "weight_kg", 74.5),
        vital_item(t, "body_fat_pct", 14.2),
    ]}, headers=auth(dc.hub))
    assert r.status_code == 200 and r.headers["cache-control"] == "no-store"
    assert r.json() == {"status": "ok", "applied": 4, "stale": 0, "rejected": 0}

    r2 = dc.post("/v1/gym/bests", json={"items": [
        vital_item(t, "bench_1rm_kg", 95.5),
        vital_item(t, "chin_ups", 12),
    ]}, headers=auth(dc.gym))
    assert r2.status_code == 200 and r2.json() == {"status": "ok", "applied": 2, "stale": 0, "rejected": 0}

    # Tombstone removes the day's value and keeps computed_at so an older queued write cannot resurrect it
    t_del = now_utc() - timedelta(minutes=2)
    t_old = now_utc() - timedelta(minutes=10)
    r_del = dc.post("/v1/overlay/vitals", json={"items": [
        vital_item(t, "recovery", None, at=t_del),
    ]}, headers=auth(dc.hub))
    assert r_del.json() == {"status": "ok", "applied": 1, "stale": 0, "rejected": 0}
    assert q(dc, "SELECT value, computed_at FROM overlay_vitals WHERE metric='recovery'") == [
        {"value": None, "computed_at": iso(t_del)}
    ]
    r_old = dc.post("/v1/overlay/vitals", json={"items": [
        vital_item(t, "recovery", 88, at=t_old),
    ]}, headers=auth(dc.hub))
    assert r_old.json() == {"status": "ok", "applied": 0, "stale": 1, "rejected": 0}
    assert q(dc, "SELECT value FROM overlay_vitals WHERE metric='recovery'")[0]["value"] is None

    # Equal computed_at: later arrival wins
    r_eq = dc.post("/v1/overlay/vitals", json={"items": [
        vital_item(t, "recovery", 63, at=t_del),
    ]}, headers=auth(dc.hub))
    assert r_eq.json() == {"status": "ok", "applied": 1, "stale": 0, "rejected": 0}
    assert q(dc, "SELECT value FROM overlay_vitals WHERE metric='recovery'")[0]["value"] == 63.0


def test_vitals_future_computed_at_clamped_to_now_plus_two_minutes(dc):
    t = today_of(dc)
    r = dc.post("/v1/overlay/vitals", json={"items": [
        vital_item(t, "recovery", 70, at=now_utc() + timedelta(days=5)),
    ]}, headers=auth(dc.hub))
    assert r.json() == {"status": "ok", "applied": 1, "stale": 0, "rejected": 0}
    stored = q(dc, "SELECT computed_at FROM overlay_vitals WHERE metric='recovery'")[0]["computed_at"]
    assert stored == iso(now_utc() + timedelta(minutes=2))


def test_vitals_day_window_183_days_in_runners_zone(dc):
    # FROZEN is 2026-11-24 10:00 UTC -> 2026-11-25 in Pacific/Kiritimati (UTC+14)
    assert dc.put("/v1/me/timezone", json={"zone_id": "Pacific/Kiritimati"}, headers=auth(dc.token)).status_code == 200
    t = today_of(dc)
    assert t.isoformat() == "2026-11-25"
    r = dc.post("/v1/overlay/vitals", json={"items": [
        vital_item(t, "recovery", 60),
        vital_item(t - timedelta(days=183), "recovery", 55),
        vital_item(t - timedelta(days=184), "recovery", 50),
        vital_item(t + timedelta(days=1), "recovery", 65),
    ]}, headers=auth(dc.hub))
    assert r.status_code == 200 and r.json() == {"status": "ok", "applied": 2, "stale": 0, "rejected": 2}
    days = [row["day"] for row in q(dc, "SELECT day FROM overlay_vitals ORDER BY day")]
    assert days == [(t - timedelta(days=183)).isoformat(), t.isoformat()]


def test_vitals_validation_ownership_bounds_and_extra_keys(dc):
    t = today_of(dc)
    # 0 items and 201 items -> 422; 200 items -> 200; >64 KB -> 413
    assert dc.post("/v1/overlay/vitals", json={"items": []}, headers=auth(dc.hub)).status_code == 422
    assert dc.post("/v1/overlay/vitals", json={"items": [vital_item(t, "recovery", 50)] * 201}, headers=auth(dc.hub)).status_code == 422
    assert dc.post("/v1/overlay/vitals", content=b"x" * (65 * 1024), headers=auth(dc.hub)).status_code == 413
    r200 = dc.post("/v1/overlay/vitals", json={"items": [
        vital_item(t - timedelta(days=i % 100), "recovery", 50) for i in range(200)
    ]}, headers=auth(dc.hub))
    assert r200.status_code == 200 and r200.json()["applied"] == 200
    assert dc.delete("/v1/overlay/vitals", headers=auth(dc.hub)).status_code == 200
    # Extra top-level key -> 422
    assert dc.post("/v1/overlay/vitals", json={"items": [vital_item(t, "recovery", 50)], "extra": 1}, headers=auth(dc.hub)).status_code == 422

    bad_health = [
        vital_item(t, "bench_1rm_kg", 80),           # gym metric
        vital_item(t, "chin_ups", 10),               # gym metric
        vital_item(t, "vo2", 50),                    # server metric
        vital_item(t, "recovery", -1),
        vital_item(t, "recovery", 101),
        vital_item(t, "recovery", True),
        vital_item(t, "recovery", "60"),
        vital_item(t, "recovery", 60, low=5.0, high=10.0),   # low/high only for strain
        vital_item(t, "strain", -0.1),
        vital_item(t, "strain", 21.1),
        vital_item(t, "strain", 10, low=8.0),                # half target
        vital_item(t, "strain", 10, high=12.0),              # half target
        vital_item(t, "strain", 10, low=12.0, high=8.0),     # low > high
        vital_item(t, "strain", 10, low=-1.0, high=10.0),
        vital_item(t, "strain", 10, low=5.0, high=22.0),
        vital_item(t, "strain", None, low=8.0, high=12.0),   # target on tombstone
        vital_item(t, "weight_kg", 19.9),
        vital_item(t, "weight_kg", 400.1),
        vital_item(t, "body_fat_pct", 1.9),
        vital_item(t, "body_fat_pct", 70.1),
        vital_item(t, "recovery", 60, extra_field=1),        # extra key
        {"day": t.isoformat(), "metric": "recovery", "computed_at": iso(now_utc())},   # value omitted
        {"day": t.isoformat(), "metric": "recovery", "value": 60, "computed_at": "2026-11-24T10:00:00"},   # naive ts
    ]
    for item in bad_health:
        assert dc.post("/v1/overlay/vitals", json={"items": [item]}, headers=auth(dc.hub)).status_code == 422, item

    bad_gym = [
        vital_item(t, "recovery", 60),               # health metric
        vital_item(t, "strain", 10),                 # health metric
        vital_item(t, "vo2", 50),                    # server metric
        vital_item(t, "bench_1rm_kg", 0.5),
        vital_item(t, "bench_1rm_kg", 500.5),
        vital_item(t, "chin_ups", 0),
        vital_item(t, "chin_ups", 101),
        vital_item(t, "chin_ups", 10.5),             # not whole
        vital_item(t, "chin_ups", 10.0),             # float not int
        vital_item(t, "chin_ups", True),
        vital_item(t, "bench_1rm_kg", 80, low=1.0, high=2.0),
    ]
    for item in bad_gym:
        assert dc.post("/v1/gym/bests", json={"items": [item]}, headers=auth(dc.gym)).status_code == 422, item

    assert q(dc, "SELECT COUNT(*) n FROM overlay_vitals")[0]["n"] == 0


def test_db_check_constraints_reject_invalid_vitals_rows(dc):
    bad_rows = [
        ("u", "2026-11-24", "recovery", "gym", 50, None, None, "t"),         # wrong owner_app
        ("u", "2026-11-24", "recovery", "health", 105, None, None, "t"),     # out of bounds
        ("u", "2026-11-24", "chin_ups", "gym", 10.5, None, None, "t"),       # non-whole chin_ups
        ("u", "2026-11-24", "strain", "health", 10, 8.0, None, "t"),         # half target
        ("u", "2026-11-24", "strain", "health", 10, 12.0, 8.0, "t"),         # low > high
        ("u", "2026-11-24", "recovery", "health", 50, 8.0, 12.0, "t"),       # target on recovery
    ]
    for row in bad_rows:
        with pytest.raises(sqlite3.IntegrityError):
            with db.tx(dc.svc.s.db_path) as c:
                c.execute(
                    "INSERT INTO overlay_vitals (user_id, day, metric, owner_app, value, low, high, computed_at) "
                    "VALUES (?,?,?,?,?,?,?,?)",
                    (dc.uid, *row[1:]),
                )


def test_vitals_own_rate_limiter_never_touches_last_overlay_at_and_never_logs_values(dc, caplog, monkeypatch):
    t = today_of(dc)
    with db.tx(dc.svc.s.db_path) as c:
        c.execute("UPDATE users SET last_overlay_at='2026-01-01T00:00:00Z'")

    caplog.set_level(logging.DEBUG, logger="companion")
    r = dc.post("/v1/overlay/vitals", json={"items": [
        vital_item(t, "weight_kg", 83.75),
        vital_item(t, "strain", 14.25, low=11.5, high=16.5),
    ]}, headers=auth(dc.hub))
    assert r.status_code == 200
    assert q(dc, "SELECT last_overlay_at FROM users")[0]["last_overlay_at"] == "2026-01-01T00:00:00Z"

    logs_text = " ".join(rec.getMessage() for rec in caplog.records)
    assert "overlay vitals" in logs_text
    for secret in ("83.75", "14.25", "11.5", "16.5", DECK_TOKEN):
        assert secret not in logs_text

    # Own rate limiter: exhausting vitals does not block GET /v1/overlay or gym/bests
    calls = {"n": 0}
    orig_allow = UserLimiter.allow

    def tight(self, key):
        calls["n"] += 1
        return orig_allow(self, key)

    monkeypatch.setattr(UserLimiter, "allow", tight)
    # Force vitals limiter over limit by lowering its cap through fresh app? Use monkeypatch on UserLimiter directly:
    hit_limit = {"limit": 1}
    seen_limiters: dict[int, int] = {}

    def per_instance_limit(self, key):
        seen_limiters[id(self)] = seen_limiters.get(id(self), 0) + 1
        return seen_limiters[id(self)] <= hit_limit["limit"]

    monkeypatch.setattr(UserLimiter, "allow", per_instance_limit)
    assert dc.post("/v1/overlay/vitals", json={"items": [vital_item(t, "recovery", 60)]}, headers=auth(dc.hub)).status_code == 200
    assert dc.post("/v1/overlay/vitals", json={"items": [vital_item(t, "recovery", 61)]}, headers=auth(dc.hub)).status_code == 429
    # Separate limiters for GET /v1/overlay and POST /v1/gym/bests still allow their call
    assert dc.get("/v1/overlay", headers=auth(dc.token)).status_code == 200
    assert dc.post("/v1/gym/bests", json={"items": [vital_item(t, "chin_ups", 11)]}, headers=auth(dc.gym)).status_code == 200
    assert dc.post("/v1/gym/bests", json={"items": [vital_item(t, "chin_ups", 12)]}, headers=auth(dc.gym)).status_code == 429


def test_vitals_gate_miss_is_404_and_bad_token_is_401(oc):
    object.__setattr__(oc.svc.s, "deck_fitness", True)
    hub = enrol_app(oc, "health")   # overlay_optin is still 0
    gym = enrol_app(oc, "gym")
    t = today_of(oc)
    assert oc.post("/v1/overlay/vitals", json={"items": [vital_item(t, "recovery", 50)]}, headers=auth(hub)).status_code == 404
    assert oc.post("/v1/gym/bests", json={"items": [vital_item(t, "chin_ups", 10)]}, headers=auth(gym)).status_code == 404
    assert oc.post("/v1/overlay/vitals", json={"items": [vital_item(t, "recovery", 50)]}, headers=auth("bad-token")).status_code == 401
    assert oc.post("/v1/gym/bests", json={"items": [vital_item(t, "chin_ups", 10)]}, headers=auth("bad-token")).status_code == 401


# ================================================================================================= deletes, export, vo2
def test_deletes_export_backup_and_app_delete_vitals_key(dc):
    t = today_of(dc)
    assert dc.post("/v1/overlay/vitals", json={"items": [vital_item(t, "recovery", 66)]}, headers=auth(dc.hub)).status_code == 200
    assert dc.post("/v1/gym/bests", json={"items": [vital_item(t, "chin_ups", 14)]}, headers=auth(dc.gym)).status_code == 200
    assert dc.put("/v1/overlay/profile", json={
        "birth_year": 1984, "sex": "m", "vo2": {"value": 52.0, "method": "vdot", "as_of": t.isoformat()},
    }, headers=auth(dc.token)).status_code == 200

    # Export and backup include overlay_vitals
    me = dc.get("/v1/me", headers=auth(dc.token)).json()
    assert {v["metric"] for v in me["vitals"]} == {"recovery", "chin_ups", "vo2"}
    snap = sqlite3.connect(":memory:")
    snap.deserialize(backup._snapshot(dc.svc.s.db_path))
    assert snap.execute("SELECT COUNT(*) FROM overlay_vitals").fetchone()[0] == 3

    # DELETE /v1/gym/bests deletes ONLY gym rows (even with switch off)
    object.__setattr__(dc.svc.s, "deck_fitness", False)
    r_gym = dc.delete("/v1/gym/bests", headers=auth(dc.gym))
    assert r_gym.status_code == 200 and r_gym.json() == {"status": "ok", "removed": 1}
    assert {r["metric"] for r in q(dc, "SELECT metric FROM overlay_vitals")} == {"recovery", "vo2"}
    # Re-add gym best with switch back on
    object.__setattr__(dc.svc.s, "deck_fitness", True)
    assert dc.post("/v1/gym/bests", json={"items": [vital_item(t, "bench_1rm_kg", 90)]}, headers=auth(dc.gym)).status_code == 200

    # DELETE /v1/overlay/app: Run's does not touch vitals and omits 'vitals' key
    r_run_app = dc.delete("/v1/overlay/app", headers=auth(dc.token)).json()
    assert "vitals" not in r_run_app
    # Gym's /app removes only gym vitals and includes 'vitals': 1; second call omits 'vitals'
    r_gym_app = dc.delete("/v1/overlay/app", headers=auth(dc.gym)).json()
    assert r_gym_app["vitals"] == 1
    assert "vitals" not in dc.delete("/v1/overlay/app", headers=auth(dc.gym)).json()
    assert {r["metric"] for r in q(dc, "SELECT metric FROM overlay_vitals")} == {"recovery", "vo2"}

    # Health's /app removes only health vitals, includes 'vitals': 1, leaves vo2; repeat omits 'vitals'
    r_hub_app = dc.delete("/v1/overlay/app", headers=auth(dc.hub)).json()
    assert r_hub_app["vitals"] == 1
    assert {r["metric"] for r in q(dc, "SELECT metric FROM overlay_vitals")} == {"vo2"}
    assert "vitals" not in dc.delete("/v1/overlay/app", headers=auth(dc.hub)).json()

    # DELETE /v1/overlay/data removes vo2 as well, and WAL is truncated on delete
    assert dc.delete("/v1/overlay", headers=auth(dc.token)).status_code == 200
    assert {r["metric"] for r in q(dc, "SELECT metric FROM overlay_vitals")} == {"vo2"}   # switched off: kept
    assert dc.delete("/v1/overlay/data", headers=auth(dc.token)).status_code == 200
    assert q(dc, "SELECT * FROM overlay_vitals") == []
    wal = dc.svc.s.db_path + "-wal"
    assert not os.path.exists(wal) or os.path.getsize(wal) == 0


def test_an_older_run_app_switched_off_and_on_does_not_take_the_vo2_history_with_it(oc):
    """It forgets what it sent when it is switched off, so its first send after is vo2 null, then the value."""
    t, h = today_of(oc), auth(oc.token)
    on(oc)
    object.__setattr__(oc.svc.s, "deck_fitness", True)

    def vo2(value, day):
        return {"vo2": value and {"value": value, "method": "vdot", "as_of": day.isoformat()}}
    oc.put("/v1/overlay/profile", json={"birth_year": 1984, "sex": "m", **vo2(49.0, t - timedelta(days=30))}, headers=h)
    oc.put("/v1/overlay/profile", json=vo2(51.0, t), headers=h)
    before = q(oc, "SELECT day, value FROM overlay_vitals WHERE metric='vo2' ORDER BY day")
    assert len(before) == 2
    oc.delete("/v1/overlay", headers=h)
    on(oc)
    oc.put("/v1/overlay/profile", json={"vo2": None}, headers=h)
    assert q(oc, "SELECT day, value FROM overlay_vitals WHERE metric='vo2'") == before[:1]   # only the reading it clears
    oc.put("/v1/overlay/profile", json=vo2(51.0, t), headers=h)
    assert q(oc, "SELECT day, value FROM overlay_vitals WHERE metric='vo2' ORDER BY day") == before


def test_vo2_mirroring_and_health_age_removal_and_one_time_seed(oc):
    t = today_of(oc)
    on(oc)
    object.__setattr__(oc.svc.s, "deck_fitness", True)
    object.__setattr__(oc.svc.s, "deck_token", DECK_TOKEN)
    object.__setattr__(oc.svc.s, "deck_user", oc.uid)

    # First VO2 on complete profile -> mirrored to overlay_vitals
    assert oc.put("/v1/overlay/profile", json={
        "birth_year": 1984, "sex": "m",
        "vo2": {"value": 49.0, "method": "vdot", "as_of": (t - timedelta(days=30)).isoformat()},
    }, headers=auth(oc.token)).status_code == 200
    # Older vo2 ignored
    assert oc.put("/v1/overlay/profile", json={
        "vo2": {"value": 42.0, "method": "vdot", "as_of": (t - timedelta(days=60)).isoformat()},
    }, headers=auth(oc.token)).status_code == 200
    # Newer vo2 adds a second row
    assert oc.put("/v1/overlay/profile", json={
        "vo2": {"value": 51.0, "method": "vdot", "as_of": t.isoformat()},
    }, headers=auth(oc.token)).status_code == 200
    assert [(r["day"], r["value"]) for r in q(oc, "SELECT day, value FROM overlay_vitals WHERE metric='vo2' ORDER BY day")] == [
        ((t - timedelta(days=30)).isoformat(), 49.0),
        (t.isoformat(), 51.0),
    ]

    # Health Age switch off (birth_year=None, sex=None) removes all vo2 rows and truncates WAL
    assert oc.put("/v1/overlay/profile", json={"birth_year": None, "sex": None}, headers=auth(oc.token)).status_code == 200
    assert q(oc, "SELECT * FROM overlay_vitals WHERE metric='vo2'") == []
    wal = oc.svc.s.db_path + "-wal"
    assert not os.path.exists(wal) or os.path.getsize(wal) == 0

    # Re-enable profile + vo2, then remove vo2 explicitly -> removes vo2 rows
    assert oc.put("/v1/overlay/profile", json={
        "birth_year": 1984, "sex": "m", "vo2": {"value": 52.0, "method": "vdot", "as_of": t.isoformat()},
    }, headers=auth(oc.token)).status_code == 200
    assert len(q(oc, "SELECT * FROM overlay_vitals WHERE metric='vo2'")) == 1
    assert oc.put("/v1/overlay/profile", json={"vo2": None}, headers=auth(oc.token)).status_code == 200
    assert q(oc, "SELECT * FROM overlay_vitals WHERE metric='vo2'") == []


def test_vo2_seed_once_idempotent_complete_only_and_off_guard(tmp_path, fakes):
    s = make_settings(tmp_path, overlay=True, overlay_allowlist=frozenset({f"telegram:{OWNER}"}), deck_fitness=False)
    app = create_app(s, httpx.Client(transport=httpx.MockTransport(fakes.handler)), run_worker=False)
    with TestClient(app) as c:
        enrol(c)
        with db.tx(s.db_path) as con:
            uid = con.execute("SELECT id FROM users").fetchone()["id"]
            # Incomplete profile (missing vo2_as_of) -> must NOT seed
            con.execute(
                "INSERT INTO overlay_profile (user_id, birth_year, sex, vo2, vo2_method, vo2_as_of, updated_at) "
                "VALUES (?, 1984, 'm', 50.0, 'vdot', NULL, '2030-01-01T00:00:00Z')", (uid,),
            )
            # Second user with incomplete profile (Health Age off: birth_year NULL) -> must NOT seed
            con.execute("INSERT INTO users (id, channel, chat_ref, created_at) VALUES ('u_off', 'telegram', '999', 't')")
            con.execute(
                "INSERT INTO overlay_profile (user_id, birth_year, sex, vo2, vo2_method, vo2_as_of, updated_at) "
                "VALUES ('u_off', NULL, NULL, 48.0, 'vdot', '2030-01-01', '2030-01-01T00:00:00Z')"
            )
            # Third user with complete stored value -> SHOULD seed once when enabled
            con.execute("INSERT INTO users (id, channel, chat_ref, created_at) VALUES ('u_ok', 'telegram', '888', 't')")
            con.execute(
                "INSERT INTO overlay_profile (user_id, birth_year, sex, vo2, vo2_method, vo2_as_of, updated_at) "
                "VALUES ('u_ok', 1984, 'f', 47.5, 'cooper', '2030-01-01', '2030-01-01T00:00:00Z')"
            )

        # Switch off: does not seed
        assert df.seed_vo2_once(s.db_path, enabled=False) == 0
        with db.ro(s.db_path) as con:
            assert con.execute("SELECT COUNT(*) FROM overlay_vitals").fetchone()[0] == 0

        # Switch on: seeds only u_ok
        assert df.seed_vo2_once(s.db_path, enabled=True) == 1
        with db.ro(s.db_path) as con:
            rows = [dict(r) for r in con.execute("SELECT user_id, day, metric, owner_app, value FROM overlay_vitals")]
        assert rows == [{"user_id": "u_ok", "day": "2030-01-01", "metric": "vo2", "owner_app": "server", "value": 47.5}]

        # Idempotent: running again does nothing, even if the seeded row is deleted afterwards
        assert df.seed_vo2_once(s.db_path, enabled=True) == 0
        with db.tx(s.db_path) as con:
            con.execute("DELETE FROM overlay_vitals WHERE user_id='u_ok'")
        assert df.seed_vo2_once(s.db_path, enabled=True) == 0
        with db.ro(s.db_path) as con:
            assert con.execute("SELECT COUNT(*) FROM overlay_vitals").fetchone()[0] == 0


# ================================================================================================= section 3: pure math
def test_pure_fastest_5k_from_splits_and_bad_json():
    # 7 km run with a very fast 0.4 km tail that must NOT be treated as a whole km split
    splits = [
        {"km": 1.0, "pace_s": 300.0},
        {"km": 1.0, "pace_s": 260.0},
        {"km": 1.0, "pace_s": 250.0},
        {"km": 1.0, "pace_s": 250.0},
        {"km": 1.0, "pace_s": 255.0},
        {"km": 1.0, "pace_s": 255.0},
        {"km": 0.4, "pace_s": 180.0},
    ]
    assert df.fastest_5k_from_splits(json.dumps(splits)) == 1270.0

    # Only 4 whole km + 0.9 km tail -> None
    short = [{"km": 1.0, "pace_s": 250.0}] * 4 + [{"km": 0.9, "pace_s": 240.0}]
    assert df.fastest_5k_from_splits(json.dumps(short)) is None

    # Bad / weird JSON -> None (never raises)
    for bad in (None, "", "{not json", "null", "[]", "[1,2,3,4,5]", json.dumps([{"km": 1.0}] * 5),
                json.dumps([{"km": True, "pace_s": 250.0}] * 5)):
        assert df.fastest_5k_from_splits(bad) is None


def test_pure_value_base_colour_and_dir_for_all_nine_metrics():
    today = date(2030, 1, 5)
    base_14 = [(today - timedelta(days=k), 50.0) for k in range(1, 15)]
    base_13 = base_14[:13]

    # Contract example date check: 183 days before 2030-01-05 is 2029-07-06
    ex_pts = [(date(2029, 7, 5), 10.0), (date(2029, 7, 6), 55.2), *[(today - timedelta(days=k), 55.2) for k in range(1, 120)], (today, 61.0)]
    rec = df.summarize_metric("recovery", ex_pts, today)
    assert rec["base_from"] == "2029-07-06" and rec["base_n"] == 120 and rec["base"] == 55.2
    assert rec["value"] == 61.0 and rec["state"] == "ok" and rec["colour"] == "green" and rec["dir"] == "up"

    # Recovery: yesterday only = missing; <14 base = building; exact +-5 = amber
    assert df.summarize_metric("recovery", base_14, today)["state"] == "missing"
    assert df.summarize_metric("recovery", [*base_13, (today, 70.0)], today)["state"] == "building"
    assert df.summarize_metric("recovery", [*base_14, (today, 55.0)], today)["colour"] == "amber"
    assert df.summarize_metric("recovery", [*base_14, (today, 45.0)], today)["colour"] == "amber"
    assert df.summarize_metric("recovery", [*base_14, (today, 55.1)], today)["colour"] == "green"
    assert df.summarize_metric("recovery", [*base_14, (today, 44.9)], today)["colour"] == "red"

    # Strain: does not need base for colour; no target = colour none, state ok
    assert df.compute_colour("strain", 10.0, None, 0, low=8.0, high=12.0) == ("ok", "green")
    assert df.compute_colour("strain", 8.0, None, 0, low=8.0, high=12.0) == ("ok", "green")
    assert df.compute_colour("strain", 12.0, None, 0, low=8.0, high=12.0) == ("ok", "green")
    assert df.compute_colour("strain", 7.9, None, 0, low=8.0, high=12.0) == ("ok", "amber")
    assert df.compute_colour("strain", 12.1, None, 0, low=8.0, high=12.0) == ("ok", "green")
    assert df.compute_colour("strain", 10.0, None, 0, low=None, high=None) == ("ok", "none")

    # Fitness age: <= base-0.5 green, >= base+0.5 red, between amber
    assert df.compute_colour("fitness_age", 34.5, 35.0, 14) == ("ok", "green")
    assert df.compute_colour("fitness_age", 34.6, 35.0, 14) == ("ok", "amber")
    assert df.compute_colour("fitness_age", 35.5, 35.0, 14) == ("ok", "red")
    assert df.compute_colour("fitness_age", 34.0, 35.0, 13) == ("building", "none")

    # VO2: latest, older than 183d = missing, base_n < 1 = building
    assert df.summarize_metric("vo2", [(today - timedelta(days=184), 50.0)], today)["state"] == "missing"
    v_183 = df.summarize_metric("vo2", [(today - timedelta(days=183), 50.0)], today)
    assert v_183["state"] == "building" and v_183["value"] == 50.0 and v_183["as_of"] == (today - timedelta(days=183)).isoformat()
    assert df.compute_colour("vo2", 50.6, 50.0, 1) == ("ok", "green")
    assert df.compute_colour("vo2", 50.5, 50.0, 1) == ("ok", "amber")
    assert df.compute_colour("vo2", 49.4, 50.0, 1) == ("ok", "red")

    # Run 5k: best of 30 days; to 22:00 green, to 23:00 amber, else red, on whole seconds; no history needed
    for v, colour in ((1200.0, "green"), (1320.0, "green"), (1320.4, "green"), (1320.5, "amber"), (1380.0, "amber"),
                      (1380.4, "amber"), (1380.5, "red"), (1500.0, "red")):
        assert df.compute_colour("run_5k_s", v, None, 0) == ("ok", colour), v
    assert df.compute_colour("run_5k_s", None, None, 0) == ("missing", "none")

    # Bench 1RM: best of 7d else 28d; > base*1.025 green, < base*0.975 red; base_n < 3 building
    assert df.compute_colour("bench_1rm_kg", 102.6, 100.0, 3) == ("ok", "green")
    assert df.compute_colour("bench_1rm_kg", 102.5, 100.0, 3) == ("ok", "amber")
    assert df.compute_colour("bench_1rm_kg", 97.4, 100.0, 3) == ("ok", "red")
    assert df.compute_colour("bench_1rm_kg", 110.0, 100.0, 2) == ("building", "none")

    # Chin-ups: best of 7d else 28d; >= base+1 green, <= base-1 red; base_n < 3 building
    assert df.compute_colour("chin_ups", 11.0, 10.0, 3) == ("ok", "green")
    assert df.compute_colour("chin_ups", 10.5, 10.0, 3) == ("ok", "amber")
    assert df.compute_colour("chin_ups", 9.0, 10.0, 3) == ("ok", "red")
    assert df.compute_colour("chin_ups", 12.0, 10.0, 2) == ("building", "none")

    # Weight: within 1.0 green, 1.0..2.0 amber, >2.0 red
    assert df.compute_colour("weight_kg", 76.0, 75.0, 14) == ("ok", "green")
    assert df.compute_colour("weight_kg", 76.5, 75.0, 14) == ("ok", "amber")
    assert df.compute_colour("weight_kg", 73.0, 75.0, 14) == ("ok", "amber")
    assert df.compute_colour("weight_kg", 77.1, 75.0, 14) == ("ok", "red")
    assert df.compute_colour("weight_kg", 72.9, 75.0, 14) == ("ok", "red")

    # Body fat: < base-0.5 green, within amber, > base+0.5 red
    assert df.compute_colour("body_fat_pct", 14.4, 15.0, 14) == ("ok", "green")
    assert df.compute_colour("body_fat_pct", 14.5, 15.0, 14) == ("ok", "amber")
    assert df.compute_colour("body_fat_pct", 15.6, 15.0, 14) == ("ok", "red")

    # 7d vs 28d fallback and non-overlapping base
    w_pts = [(today - timedelta(days=30 + k), 80.0) for k in range(14)] + [(today - timedelta(days=15), 78.0)]
    w_res = df.summarize_metric("weight_kg", w_pts, today)
    assert w_res["window"] == "28d" and w_res["value"] == 78.0 and w_res["base"] == 80.0 and w_res["dir"] == "down"

    # 5 km: the best of the last 30 days, never an older or a future one; equal bests take the newest day
    run_pts = [
        (today - timedelta(days=30), 1200.0),
        (today - timedelta(days=29), 1240.0),
        (today - timedelta(days=20), 1240.0),
        (today - timedelta(days=2), 1260.0),
        (today + timedelta(days=1), 1100.0),
    ]
    r_res = df.summarize_metric("run_5k_s", run_pts, today)
    assert r_res == {"value": 1240.0, "base": None, "base_n": 0, "base_from": None, "as_of": (today - timedelta(days=20)).isoformat(),
                     "window": None, "state": "ok", "colour": "green", "dir": None, "low": None, "high": None}
    none = df.summarize_metric("run_5k_s", run_pts[:1], today)
    assert (none["state"], none["value"], none["as_of"], none["colour"]) == ("missing", None, None, "none")

    # Bench 1RM best tie-breaks to the newest day in window, and falls back to 28d
    b_pts = [(today - timedelta(days=40), 90.0), (today - timedelta(days=35), 90.0), (today - timedelta(days=30), 90.0),
             (today - timedelta(days=5), 95.0), (today - timedelta(days=2), 95.0)]
    b_res = df.summarize_metric("bench_1rm_kg", b_pts, today)
    assert b_res["window"] == "7d" and b_res["value"] == 95.0 and b_res["as_of"] == (today - timedelta(days=2)).isoformat()

    # Flat dir
    assert df.compute_dir("recovery", 55.02, 55.0, 14) == "flat"
    assert df.compute_dir("recovery", 60.0, 55.0, 13) is None


# ================================================================================================= section 3: internal read
def test_internal_routes_refusals_forwarded_headers_and_not_in_openapi(dc):
    # Not in OpenAPI paths
    schema = dc.app.openapi()
    for p in ("/internal/deck/fitness", "/internal/deck/trend", "/internal/coach/message", "/internal/coach/reply"):
        assert p not in schema.get("paths", {})

    # Missing / wrong / non-Bearer auth -> 404 (never 401!)
    for hdrs in ({}, {"Authorization": "Basic abc"}, deck_auth("wrong-token")):
        assert dc.get("/internal/deck/fitness", headers=hdrs).status_code == 404
        assert dc.get("/internal/deck/trend?metric=weight_kg", headers=hdrs).status_code == 404
        assert dc.post("/internal/coach/message", json={"msg_id": "deckmsg-0001", "text": "hi"}, headers=hdrs).status_code == 404
        assert dc.get("/internal/coach/reply?msg_id=deckmsg-0001", headers=hdrs).status_code == 404

    # Any forwarded header present (even empty or mixed case) -> 404
    for h in ("cf-connecting-ip", "x-forwarded-for", "forwarded", "x-real-ip", "X-Forwarded-For", "CF-Connecting-IP"):
        for val in ("127.0.0.1", ""):
            hdrs = {**deck_auth(), h: val}
            assert dc.get("/internal/deck/fitness", headers=hdrs).status_code == 404
            assert dc.get("/internal/deck/trend?metric=weight_kg", headers=hdrs).status_code == 404
            assert dc.post("/internal/coach/message", json={"msg_id": "deckmsg-0001", "text": "hi"}, headers=hdrs).status_code == 404
            assert dc.get("/internal/coach/reply?msg_id=deckmsg-0001", headers=hdrs).status_code == 404

    # Empty token or unknown deck_user -> 404
    object.__setattr__(dc.svc.s, "deck_token", "")
    assert dc.get("/internal/deck/fitness", headers=deck_auth("")).status_code == 404
    assert dc.get("/internal/deck/trend?metric=weight_kg", headers=deck_auth("")).status_code == 404
    object.__setattr__(dc.svc.s, "deck_token", DECK_TOKEN)
    object.__setattr__(dc.svc.s, "deck_user", "u_doesnotexist")
    assert dc.get("/internal/deck/fitness", headers=deck_auth()).status_code == 404
    assert dc.get("/internal/deck/trend?metric=weight_kg", headers=deck_auth()).status_code == 404


def test_internal_deck_fitness_full_read_with_runs_health_age_and_bad_splits(dc):
    t = today_of(dc)
    # 15 days of recovery + today, today's strain with target
    items = [vital_item(t - timedelta(days=k), "recovery", 55.0) for k in range(1, 16)]
    items.append(vital_item(t, "recovery", 63.0))
    items.append(vital_item(t, "strain", 10.5, low=9.0, high=12.0))
    assert dc.post("/v1/overlay/vitals", json={"items": items}, headers=auth(dc.hub)).status_code == 200

    # Gym bests: 4 baseline days + 2 days in last 7d
    gym_items = [vital_item(t - timedelta(days=10 + k * 7), "chin_ups", 10) for k in range(4)]
    gym_items.extend([vital_item(t - timedelta(days=4), "chin_ups", 12), vital_item(t - timedelta(days=1), "chin_ups", 11)])
    assert dc.post("/v1/gym/bests", json={"items": gym_items}, headers=auth(dc.gym)).status_code == 200

    # Health age: insert old formula_v=1 and newer formula_v=2; only v2 must be read
    with db.tx(dc.svc.s.db_path) as c:
        c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, factors_json, computed_at) "
                  "VALUES (?,?,1,40,-5.0,35.0,'[]','t')", (dc.uid, t.isoformat()))
        for k in range(1, 15):
            c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, factors_json, computed_at) "
                      "VALUES (?,?,2,40,0.0,40.0,'[]','t')",
                      (dc.uid, (t - timedelta(days=k)).isoformat()))
        c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, factors_json, computed_at) "
                  "VALUES (?,?,2,40,-1.0,39.0,'[]','t')", (dc.uid, t.isoformat()))

        # Runs: 3 baseline tempo/race runs, 1 recent interval run, 1 easy run (ignored), 1 stale run (ignored), 1 bad json run (skipped!)
        def add_run(rid, days_ago, rtype, dist_m, splits_str, stale=0):
            start = iso(now_utc() - timedelta(days=days_ago, hours=1))
            end = iso(now_utc() - timedelta(days=days_ago))
            c.execute(
                "INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, duration_s, distance_m, received_at, stale) "
                "VALUES (?,?,?,?,0,'UTC',?,?,?,'t',?)",
                (dc.uid, rid, start, end, rtype, 1500, dist_m, stale),
            )
            if splits_str is not None:
                c.execute("INSERT INTO run_shape (user_id, run_id, splits_json) VALUES (?,?,?)", (dc.uid, rid, splits_str))

        base_splits = json.dumps([{"km": 1.0, "pace_s": 260.0}] * 5)         # 1300 s
        fast_splits = json.dumps([{"km": 1.0, "pace_s": 250.0}] * 5 + [{"km": 0.4, "pace_s": 150.0}])  # 1250 s (tail ignored)
        for i, d in enumerate((20, 40, 60)):
            add_run(f"base_{i}", d, "tempo", 6000, base_splits)
        add_run("recent_1", 2, "interval", 5400, fast_splits)
        add_run("easy_fast", 1, "easy", 8000, json.dumps([{"km": 1.0, "pace_s": 200.0}] * 5))
        add_run("late_fast", 1, "race", 8000, json.dumps([{"km": 1.0, "pace_s": 200.0}] * 5), stale=1)
        add_run("short_ign", 1, "race", 4900, json.dumps([{"km": 1.0, "pace_s": 200.0}] * 5))
        add_run("bad_json", 1, "tempo", 6000, "{broken-json")

    r = dc.get("/internal/deck/fitness", headers=deck_auth())
    assert r.status_code == 200 and r.headers["cache-control"] == "no-store"
    body = r.json()
    assert body["v"] == 1 and body["day"] == t.isoformat()
    m = body["metrics"]
    assert set(m) == set(df.METRICS)

    assert m["recovery"]["value"] == 63.0 and m["recovery"]["colour"] == "green" and m["recovery"]["base_n"] == 15
    assert m["strain"]["value"] == 10.5 and m["strain"]["colour"] == "green" and m["strain"]["low"] == 9.0 and m["strain"]["high"] == 12.0
    assert m["chin_ups"]["value"] == 12 and isinstance(m["chin_ups"]["value"], int)
    assert m["chin_ups"]["colour"] == "green" and m["chin_ups"]["window"] == "7d" and m["chin_ups"]["as_of"] == (t - timedelta(days=4)).isoformat()
    assert m["fitness_age"]["value"] == 39.0 and m["fitness_age"]["base"] == 40.0 and m["fitness_age"]["colour"] == "green"
    # The best of every run, easy or late too, but only a full 5 km
    assert m["run_5k_s"]["value"] == 1000.0 and m["run_5k_s"]["window"] is None and m["run_5k_s"]["base"] is None
    assert m["run_5k_s"]["colour"] == "green" and m["run_5k_s"]["dir"] is None
    assert m["weight_kg"]["state"] == "missing" and m["weight_kg"]["colour"] == "none"
    assert m["body_fat_pct"]["state"] == "missing"
    assert m["vo2"]["state"] == "missing"


def test_internal_deck_fitness_dst_local_day(tmp_path, fakes):
    # Pacific/Auckland springs forward on 2026-09-27 (NZST +12 -> NZDT +13).
    # At 2026-09-26 12:30 UTC it is already 2026-09-27 00:30 NZST -> local day is 2026-09-27.
    s = make_settings(tmp_path, overlay=True, overlay_allowlist=frozenset({f"telegram:{OWNER}"}),
                      deck_fitness=True, deck_token=DECK_TOKEN)
    app = create_app(s, httpx.Client(transport=httpx.MockTransport(fakes.handler)), run_worker=False)
    with TestClient(app) as c:
        tok = enrol(c)
        c.put("/v1/me/timezone", json={"zone_id": "Pacific/Auckland"}, headers=auth(tok))
        c.put("/v1/overlay", headers=auth(tok))
        uid = sqlite3.connect(s.db_path).execute("SELECT id FROM users").fetchone()[0]
        object.__setattr__(app.state.svc.s, "deck_user", uid)
        with db.tx(s.db_path) as con:
            con.execute(
                "INSERT INTO overlay_vitals (user_id, day, metric, owner_app, value, low, high, computed_at) "
                "VALUES (?, '2026-09-27', 'recovery', 'health', 71, NULL, NULL, '2026-09-26T12:00:00Z')", (uid,),
            )
        dst_now = datetime(2026, 9, 26, 12, 30, tzinfo=timezone.utc)
        out = df.read_fitness(s.db_path, uid, now=dst_now, enabled=True)
        assert out["day"] == "2026-09-27"
        assert out["metrics"]["recovery"]["value"] == 71.0


# ================================================================================================= deck trend (contract v1, section 1)
def test_internal_deck_trend_guard_and_unknown_or_missing_metric(dc):
    # Unknown or missing metric -> 404 (never 422), no-store
    for url in (
        "/internal/deck/trend",
        "/internal/deck/trend?metric=",
        "/internal/deck/trend?metric=weight",
        "/internal/deck/trend?metric=run5k",
        "/internal/deck/trend?metric=fitage",
        "/internal/deck/trend?metric=chinups",
        "/internal/deck/trend?metric=bodyfat",
        "/internal/deck/trend?metric=steps",
        "/internal/deck/trend?metric=RECOVERY",
    ):
        r = dc.get(url, headers=deck_auth())
        assert r.status_code == 404 and r.headers["cache-control"] == "no-store", url

    # Wrong / missing token -> 404, no-store
    for hdrs in ({}, {"Authorization": "Basic abc"}, deck_auth("wrong-token")):
        r = dc.get("/internal/deck/trend?metric=recovery", headers=hdrs)
        assert r.status_code == 404 and r.headers["cache-control"] == "no-store"

    # Forwarded header (came through tunnel) -> 404, no-store
    for h in ("cf-connecting-ip", "x-forwarded-for", "forwarded", "x-real-ip", "X-Forwarded-For", "CF-Connecting-IP"):
        for val in ("127.0.0.1", ""):
            r = dc.get("/internal/deck/trend?metric=recovery", headers={**deck_auth(), h: val})
            assert r.status_code == 404 and r.headers["cache-control"] == "no-store"

    # Feature switch off -> 404, no-store
    object.__setattr__(dc.svc.s, "deck_fitness", False)
    r_off = dc.get("/internal/deck/trend?metric=recovery", headers=deck_auth())
    assert r_off.status_code == 404 and r_off.headers["cache-control"] == "no-store"

    # Pure / direct helpers reject unknown metric
    with pytest.raises(ValueError):
        df.compute_trend("not_a_metric", [], date(2030, 1, 5))
    with pytest.raises(ValueError):
        df.read_trend(dc.svc.s.db_path, dc.uid, "not_a_metric", enabled=True)


def test_internal_deck_trend_all_nine_metrics_rounding_and_no_strain_target(dc):
    t = today_of(dc)
    # Empty state: every metric answers 200 with points=[] and no-store
    for m in df.METRICS:
        r = dc.get(f"/internal/deck/trend?metric={m}", headers=deck_auth())
        assert r.status_code == 200 and r.headers["cache-control"] == "no-store"
        habit = {"live_day": None, "avg_7d": None, "avg_30d": None} if m == "habit_score" else {}
        assert r.json() == {"v": 1, "day": t.isoformat(), "metric": m, "points": [], **habit}

    # Health vitals (gaps left empty; strain has target that must NOT appear in trend)
    assert dc.post("/v1/overlay/vitals", json={"items": [
        vital_item(t - timedelta(days=10), "recovery", 58.334),
        vital_item(t - timedelta(days=2), "recovery", 66.666),
        vital_item(t - timedelta(days=5), "strain", 9.124, low=7.5, high=11.5),
        vital_item(t, "strain", 11.456, low=9.0, high=13.5),
        vital_item(t - timedelta(days=8), "weight_kg", 80.444),
        vital_item(t - timedelta(days=1), "weight_kg", 79.856),
        vital_item(t - timedelta(days=6), "body_fat_pct", 15.678),
        vital_item(t, "body_fat_pct", 15.123),
    ]}, headers=auth(dc.hub)).status_code == 200

    # Gym bests (chin_ups whole int, bench_1rm_kg rounded to 2 dp)
    assert dc.post("/v1/gym/bests", json={"items": [
        vital_item(t - timedelta(days=9), "bench_1rm_kg", 91.234),
        vital_item(t - timedelta(days=1), "bench_1rm_kg", 95.678),
        vital_item(t - timedelta(days=7), "chin_ups", 11),
        vital_item(t, "chin_ups", 13),
    ]}, headers=auth(dc.gym)).status_code == 200

    # VO2 via profile mirroring (oldest first)
    assert dc.put("/v1/overlay/profile", json={
        "birth_year": 1984, "sex": "m",
        "vo2": {"value": 48.234, "method": "vdot", "as_of": (t - timedelta(days=40)).isoformat()},
    }, headers=auth(dc.token)).status_code == 200
    assert dc.put("/v1/overlay/profile", json={
        "vo2": {"value": 50.678, "method": "vdot", "as_of": (t - timedelta(days=3)).isoformat()},
    }, headers=auth(dc.token)).status_code == 200

    # Health age (formula_v=1 ignored; NULL health_age ignored; only max formula_v=2 read)
    with db.tx(dc.svc.s.db_path) as c:
        c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, factors_json, computed_at) "
                  "VALUES (?,?,1,40,-5.0,35.0,'[]','t')", (dc.uid, t.isoformat()))
        c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, factors_json, computed_at) "
                  "VALUES (?,?,2,40,-1.0,39.456,'[]','t')",
                  (dc.uid, (t - timedelta(days=4)).isoformat()))
        c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, factors_json, computed_at) "
                  "VALUES (?,?,2,40,0.0,NULL,'[]','t')",
                  (dc.uid, (t - timedelta(days=2)).isoformat()))
        c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, factors_json, computed_at) "
                  "VALUES (?,?,2,40,-1.5,38.5,'[]','t')", (dc.uid, t.isoformat()))

        # Runs: qualifying tempo + interval; non-qualifying easy, stale, short, bad JSON ignored
        def add_run(rid, days_ago, rtype, dist_m, splits_str, stale=0):
            start = iso(now_utc() - timedelta(days=days_ago, hours=2))
            end = iso(now_utc() - timedelta(days=days_ago, hours=1))
            c.execute(
                "INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, duration_s, distance_m, received_at, stale) "
                "VALUES (?,?,?,?,0,'UTC',?,?,?,'t',?)",
                (dc.uid, rid, start, end, rtype, 1500, dist_m, stale),
            )
            if splits_str is not None:
                c.execute("INSERT INTO run_shape (user_id, run_id, splits_json) VALUES (?,?,?)", (dc.uid, rid, splits_str))

        add_run("t_old", 14, "tempo", 6000, json.dumps([{"km": 1.0, "pace_s": 260.334}] * 5))
        add_run("t_new", 2, "race", 5500, json.dumps([{"km": 1.0, "pace_s": 250.0}] * 5 + [{"km": 0.4, "pace_s": 140.0}]))
        add_run("t_easy", 1, "easy", 8000, json.dumps([{"km": 1.0, "pace_s": 200.0}] * 5))
        add_run("t_stale", 1, "race", 8000, json.dumps([{"km": 1.0, "pace_s": 200.0}] * 5), stale=1)
        add_run("t_short", 1, "race", 4900, json.dumps([{"km": 1.0, "pace_s": 200.0}] * 5))
        add_run("t_bad", 1, "interval", 6000, "{broken")

    expected = {
        "recovery": [[(t - timedelta(days=10)).isoformat(), 58.33], [(t - timedelta(days=2)).isoformat(), 66.67]],
        "strain": [[(t - timedelta(days=5)).isoformat(), 9.12], [t.isoformat(), 11.46]],
        "weight_kg": [[(t - timedelta(days=8)).isoformat(), 80.44], [(t - timedelta(days=1)).isoformat(), 79.86]],
        "body_fat_pct": [[(t - timedelta(days=6)).isoformat(), 15.68], [t.isoformat(), 15.12]],
        "bench_1rm_kg": [[(t - timedelta(days=9)).isoformat(), 91.23], [(t - timedelta(days=1)).isoformat(), 95.68]],
        "chin_ups": [[(t - timedelta(days=7)).isoformat(), 11], [t.isoformat(), 13]],
        "vo2": [[(t - timedelta(days=40)).isoformat(), 48.23], [(t - timedelta(days=3)).isoformat(), 50.68]],
        "fitness_age": [[(t - timedelta(days=4)).isoformat(), 39.46], [t.isoformat(), 38.5]],
        "run_5k_s": [[(t - timedelta(days=14)).isoformat(), 1301.67], [(t - timedelta(days=2)).isoformat(), 1250.0]],
    }
    for m, exp_pts in expected.items():
        r = dc.get(f"/internal/deck/trend?metric={m}", headers=deck_auth())
        assert r.status_code == 200 and r.headers["cache-control"] == "no-store"
        body = r.json()
        assert body == {"v": 1, "day": t.isoformat(), "metric": m, "points": exp_pts}, m
        for pt in body["points"]:
            assert len(pt) == 2
        if m == "chin_ups":
            assert all(isinstance(v, int) and not isinstance(v, bool) for _, v in body["points"])


def test_internal_deck_trend_183_day_edges_future_and_tombstones(dc):
    t = today_of(dc)
    # 184 consecutive days [t-183..t] plus out-of-window t-184 and future t+1, t+5
    with db.tx(dc.svc.s.db_path) as c:
        for offset in range(-184, 2):
            d = t + timedelta(days=offset)
            c.execute(
                "INSERT INTO overlay_vitals (user_id, day, metric, owner_app, value, low, high, computed_at) "
                "VALUES (?, ?, 'weight_kg', 'health', ?, NULL, NULL, '2026-11-24T09:00:00Z')",
                (dc.uid, d.isoformat(), 75.0 + (offset + 184) * 0.01),
            )
        c.execute(
            "INSERT INTO overlay_vitals (user_id, day, metric, owner_app, value, low, high, computed_at) "
            "VALUES (?, ?, 'weight_kg', 'health', 88.0, NULL, NULL, '2026-11-24T09:00:00Z')",
            (dc.uid, (t + timedelta(days=5)).isoformat()),
        )
        # Same edge checks for fitness_age and run_5k_s
        for offset, val in ((-184, 42.0), (-183, 41.0), (0, 39.0), (1, 38.0)):
            c.execute(
                "INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, factors_json, computed_at) "
                "VALUES (?,?,2,40,0.0,?,'[]','t')",
                (dc.uid, (t + timedelta(days=offset)).isoformat(), val),
            )
        for rid, offset, pace in (("r_old", -184, 280.0), ("r_edge", -183, 270.0), ("r_today", 0, 250.0), ("r_fut", 1, 240.0)):
            start = iso(now_utc() + timedelta(days=offset) - timedelta(hours=1))
            end = iso(now_utc() + timedelta(days=offset))
            c.execute(
                "INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, duration_s, distance_m, received_at, stale) "
                "VALUES (?,?,?,?,0,'UTC','tempo',1500,6000,'t',0)",
                (dc.uid, rid, start, end),
            )
            c.execute(
                "INSERT INTO run_shape (user_id, run_id, splits_json) VALUES (?,?,?)",
                (dc.uid, rid, json.dumps([{"km": 1.0, "pace_s": pace}] * 5)),
            )

    w_pts = dc.get("/internal/deck/trend?metric=weight_kg", headers=deck_auth()).json()["points"]
    assert len(w_pts) == 184
    assert w_pts[0][0] == (t - timedelta(days=183)).isoformat()
    assert w_pts[-1][0] == t.isoformat()
    days = [d for d, _ in w_pts]
    assert (t - timedelta(days=184)).isoformat() not in days
    assert (t + timedelta(days=1)).isoformat() not in days
    assert (t + timedelta(days=5)).isoformat() not in days
    assert days == sorted(set(days))

    fa_pts = dc.get("/internal/deck/trend?metric=fitness_age", headers=deck_auth()).json()["points"]
    assert fa_pts == [[(t - timedelta(days=183)).isoformat(), 41.0], [t.isoformat(), 39.0]]

    r5_pts = dc.get("/internal/deck/trend?metric=run_5k_s", headers=deck_auth()).json()["points"]
    assert r5_pts == [[(t - timedelta(days=183)).isoformat(), 1350.0], [t.isoformat(), 1250.0]]

    # Tombstone (value: null) leaves that day out of trend
    t_write = now_utc() - timedelta(minutes=10)
    t_del = now_utc() - timedelta(minutes=2)
    assert dc.post("/v1/overlay/vitals", json={"items": [
        vital_item(t - timedelta(days=2), "recovery", 64, at=t_write),
        vital_item(t, "recovery", 71, at=t_write),
    ]}, headers=auth(dc.hub)).status_code == 200
    assert dc.post("/v1/overlay/vitals", json={"items": [
        vital_item(t - timedelta(days=2), "recovery", None, at=t_del),
    ]}, headers=auth(dc.hub)).status_code == 200
    rec_pts = dc.get("/internal/deck/trend?metric=recovery", headers=deck_auth()).json()["points"]
    assert rec_pts == [[t.isoformat(), 71.0]]


def test_internal_deck_trend_two_runs_same_day_and_same_day_rules(dc):
    t = today_of(dc)
    with db.tx(dc.svc.s.db_path) as c:
        def add_run(rid, days_ago, hours_ago, rtype, pace_s):
            start = iso(now_utc() - timedelta(days=days_ago, hours=hours_ago))
            end = iso(now_utc() - timedelta(days=days_ago, hours=hours_ago) + timedelta(minutes=30))
            c.execute(
                "INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, duration_s, distance_m, received_at, stale) "
                "VALUES (?,?,?,?,0,'UTC',?,1500,6000,'t',0)",
                (dc.uid, rid, start, end, rtype),
            )
            c.execute(
                "INSERT INTO run_shape (user_id, run_id, splits_json) VALUES (?,?,?)",
                (dc.uid, rid, json.dumps([{"km": 1.0, "pace_s": pace_s}] * 5)),
            )

        # Day t-3: slower run inserted first, faster second -> fastest wins
        add_run("d3_slow", 3, 4, "tempo", 264.0)      # 1320.0 s
        add_run("d3_fast", 3, 2, "interval", 249.1)   # 1245.5 s
        # Day t-1: faster run inserted first, slower second, plus faster easy run (ignored) -> fastest qualifying wins
        add_run("d1_fast", 1, 5, "race", 252.0)       # 1260.0 s
        add_run("d1_slow", 1, 2, "tempo", 270.0)      # 1350.0 s
        add_run("d1_easy", 1, 1, "easy", 210.0)       # ignored

    r = dc.get("/internal/deck/trend?metric=run_5k_s", headers=deck_auth())
    assert r.status_code == 200
    assert r.json()["points"] == [
        [(t - timedelta(days=3)).isoformat(), 1245.5],
        [(t - timedelta(days=1)).isoformat(), 1260.0],
    ]

    # Pure helper: same-day tie-breaking matches contract across metric groups
    d = date(2030, 1, 5)
    assert df.compute_trend("run_5k_s", [(d, 1300.0), (d, 1240.0)], d) == [["2030-01-05", 1240.0]]
    assert df.compute_trend("run_5k_s", [(d, 1240.0), (d, 1300.0)], d) == [["2030-01-05", 1240.0]]
    assert df.compute_trend("bench_1rm_kg", [(d, 95.0), (d, 90.0)], d) == [["2030-01-05", 95.0]]
    assert df.compute_trend("chin_ups", [(d, 12.0), (d, 10.0)], d) == [["2030-01-05", 12]]
    assert df.compute_trend("recovery", [(d, 55.0), (d, 68.0)], d) == [["2030-01-05", 68.0]]
    assert df.compute_trend("strain", [(d, 8.0), (d, 11.2)], d) == [["2030-01-05", 11.2]]
    assert df.compute_trend("fitness_age", [(d, 39.0), (d, 38.4)], d) == [["2030-01-05", 38.4]]


def test_read_fitness_unchanged_full_snapshot_after_shared_reader(tmp_path):
    """Compare full read_fitness output against the exact pre-refactor snapshot on fixed synthetic data."""
    db_path = str(tmp_path / "fixed.db")
    db.init(db_path)
    uid = "u_fixed000001"
    now = datetime(2030, 1, 15, 10, 0, tzinfo=timezone.utc)
    today = date(2030, 1, 15)
    with db.tx(db_path) as c:
        c.execute(
            "INSERT INTO users (id, channel, chat_ref, zone_id, created_at, overlay_optin) VALUES (?,?,?,?,?,1)",
            (uid, "telegram", "111222333", "UTC", "2029-01-01T00:00:00Z"),
        )
        for k in range(1, 16):
            c.execute(
                "INSERT INTO overlay_vitals VALUES (?,?,?,?,?,NULL,NULL,'2030-01-15T09:00:00Z')",
                (uid, (today - timedelta(days=k)).isoformat(), "recovery", "health", 56.0),
            )
        c.execute(
            "INSERT INTO overlay_vitals VALUES (?,?,?,?,?,NULL,NULL,'2030-01-15T09:00:00Z')",
            (uid, today.isoformat(), "recovery", "health", 64.25),
        )
        c.execute(
            "INSERT INTO overlay_vitals VALUES (?,?,?,?,NULL,NULL,NULL,'2030-01-15T09:00:00Z')",
            (uid, (today - timedelta(days=20)).isoformat(), "recovery", "health"),
        )
        c.execute(
            "INSERT INTO overlay_vitals VALUES (?,?,?,?,?,?,?,'2030-01-15T09:00:00Z')",
            (uid, today.isoformat(), "strain", "health", 11.456, 9.0, 13.5),
        )
        for k in range(10, 24):
            c.execute(
                "INSERT INTO overlay_vitals VALUES (?,?,?,?,?,NULL,NULL,'2030-01-15T09:00:00Z')",
                (uid, (today - timedelta(days=k)).isoformat(), "weight_kg", "health", 80.0),
            )
        c.execute(
            "INSERT INTO overlay_vitals VALUES (?,?,?,?,?,NULL,NULL,'2030-01-15T09:00:00Z')",
            (uid, (today - timedelta(days=3)).isoformat(), "weight_kg", "health", 79.2),
        )
        c.execute(
            "INSERT INTO overlay_vitals VALUES (?,?,?,?,?,NULL,NULL,'2030-01-15T09:00:00Z')",
            (uid, (today - timedelta(days=1)).isoformat(), "weight_kg", "health", 79.4),
        )
        for k in range(30, 44):
            c.execute(
                "INSERT INTO overlay_vitals VALUES (?,?,?,?,?,NULL,NULL,'2030-01-15T09:00:00Z')",
                (uid, (today - timedelta(days=k)).isoformat(), "body_fat_pct", "health", 16.0),
            )
        c.execute(
            "INSERT INTO overlay_vitals VALUES (?,?,?,?,?,NULL,NULL,'2030-01-15T09:00:00Z')",
            (uid, (today - timedelta(days=12)).isoformat(), "body_fat_pct", "health", 15.2),
        )
        for k in (20, 30, 40):
            c.execute(
                "INSERT INTO overlay_vitals VALUES (?,?,?,?,?,NULL,NULL,'2030-01-15T09:00:00Z')",
                (uid, (today - timedelta(days=k)).isoformat(), "bench_1rm_kg", "gym", 90.0),
            )
        c.execute(
            "INSERT INTO overlay_vitals VALUES (?,?,?,?,?,NULL,NULL,'2030-01-15T09:00:00Z')",
            (uid, (today - timedelta(days=4)).isoformat(), "bench_1rm_kg", "gym", 94.5),
        )
        c.execute(
            "INSERT INTO overlay_vitals VALUES (?,?,?,?,?,NULL,NULL,'2030-01-15T09:00:00Z')",
            (uid, (today - timedelta(days=2)).isoformat(), "bench_1rm_kg", "gym", 92.0),
        )
        for k in (20, 30, 40):
            c.execute(
                "INSERT INTO overlay_vitals VALUES (?,?,?,?,?,NULL,NULL,'2030-01-15T09:00:00Z')",
                (uid, (today - timedelta(days=k)).isoformat(), "chin_ups", "gym", 10),
            )
        c.execute(
            "INSERT INTO overlay_vitals VALUES (?,?,?,?,?,NULL,NULL,'2030-01-15T09:00:00Z')",
            (uid, (today - timedelta(days=3)).isoformat(), "chin_ups", "gym", 12),
        )
        c.execute(
            "INSERT INTO overlay_vitals VALUES (?,?,?,?,?,NULL,NULL,'2030-01-15T09:00:00Z')",
            (uid, (today - timedelta(days=60)).isoformat(), "vo2", "server", 48.0),
        )
        c.execute(
            "INSERT INTO overlay_vitals VALUES (?,?,?,?,?,NULL,NULL,'2030-01-15T09:00:00Z')",
            (uid, (today - timedelta(days=5)).isoformat(), "vo2", "server", 49.5),
        )
        c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, factors_json, computed_at) "
                  "VALUES (?,?,1,38,-4.0,34.0,'[]','t')", (uid, today.isoformat()))
        for k in range(1, 15):
            c.execute(
                "INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, factors_json, computed_at) "
                "VALUES (?,?,2,38,0.0,38.0,'[]','t')",
                (uid, (today - timedelta(days=k)).isoformat()),
            )
        c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, factors_json, computed_at) "
                  "VALUES (?,?,2,38,-0.8,37.2,'[]','t')", (uid, today.isoformat()))

        def add_run(rid, days_ago, rtype, dist_m, splits_str, stale=0):
            start = iso(now - timedelta(days=days_ago, hours=2))
            end = iso(now - timedelta(days=days_ago, hours=1))
            c.execute(
                "INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, duration_s, distance_m, received_at, stale) "
                "VALUES (?,?,?,?,0,'UTC',?,?,?,'t',?)",
                (uid, rid, start, end, rtype, 1500, dist_m, stale),
            )
            if splits_str is not None:
                c.execute("INSERT INTO run_shape (user_id, run_id, splits_json) VALUES (?,?,?)", (uid, rid, splits_str))

        for i, d_ago in enumerate((25, 45, 65)):
            add_run(f"b{i}", d_ago, "tempo", 6000, json.dumps([{"km": 1.0, "pace_s": 264.0}] * 5))
        add_run("r_slow", 2, "interval", 6000, json.dumps([{"km": 1.0, "pace_s": 260.0}] * 5))
        add_run("r_fast", 2, "race", 6000, json.dumps([{"km": 1.0, "pace_s": 248.0}] * 5))
        add_run("r_easy", 1, "easy", 6000, json.dumps([{"km": 1.0, "pace_s": 210.0}] * 5))
        add_run("r_late", 3, "race", 6000, json.dumps([{"km": 1.0, "pace_s": 208.0}] * 5), stale=1)
        add_run("r_bad", 1, "tempo", 6000, "{bad")

    expected_fitness = {
        "v": 1,
        "day": "2030-01-15",
        "metrics": {
            "recovery": {"value": 64.25, "base": 56.0, "base_n": 15, "base_from": "2029-12-31", "as_of": "2030-01-15", "window": "day", "state": "ok", "colour": "green", "dir": "up", "low": None, "high": None},
            "strain": {"value": 11.46, "base": None, "base_n": 0, "base_from": None, "as_of": "2030-01-15", "window": "day", "state": "ok", "colour": "green", "dir": None, "low": 9.0, "high": 13.5},
            "weight_kg": {"value": 79.3, "base": 80.0, "base_n": 14, "base_from": "2029-12-23", "as_of": "2030-01-14", "window": "7d", "state": "ok", "colour": "green", "dir": "down", "low": None, "high": None},
            "body_fat_pct": {"value": 15.2, "base": 16.0, "base_n": 14, "base_from": "2029-12-03", "as_of": "2030-01-03", "window": "28d", "state": "ok", "colour": "green", "dir": "down", "low": None, "high": None},
            "bench_1rm_kg": {"value": 94.5, "base": 90.0, "base_n": 3, "base_from": "2029-12-06", "as_of": "2030-01-11", "window": "7d", "state": "ok", "colour": "green", "dir": "up", "low": None, "high": None},
            "chin_ups": {"value": 12, "base": 10.0, "base_n": 3, "base_from": "2029-12-06", "as_of": "2030-01-12", "window": "7d", "state": "ok", "colour": "green", "dir": "up", "low": None, "high": None},
            "vo2": {"value": 49.5, "base": 48.0, "base_n": 1, "base_from": "2029-11-16", "as_of": "2030-01-10", "window": "latest", "state": "ok", "colour": "green", "dir": "up", "low": None, "high": None},
            "fitness_age": {"value": 37.2, "base": 38.0, "base_n": 14, "base_from": "2030-01-01", "as_of": "2030-01-15", "window": "day", "state": "ok", "colour": "green", "dir": "down", "low": None, "high": None},
            "run_5k_s": {"value": 1040.0, "base": None, "base_n": 0, "base_from": None, "as_of": "2030-01-12", "window": None, "state": "ok", "colour": "green", "dir": None, "low": None, "high": None},
            "run_8k_s": {"value": None, "base": None, "base_n": 0, "base_from": None, "as_of": None, "window": None, "state": "missing", "colour": "none", "dir": None, "low": None, "high": None},
            "x4_pace_s": {"value": None, "base": None, "base_n": 0, "base_from": None, "as_of": None, "window": None, "state": "missing", "colour": "none", "dir": None, "low": None, "high": None},
            "sleep_min": {"value": None, "base": None, "base_n": 0, "base_from": None, "as_of": None, "window": "7d", "state": "missing", "colour": "none", "dir": None, "low": None, "high": None},
        },
    }
    got = df.read_fitness(db_path, uid, now=now, enabled=True)
    habits = got["metrics"].pop("habit_score")   # newer than this snapshot; nothing is logged here
    assert habits["value"] is None
    assert got == expected_fitness
    assert json.dumps(got, sort_keys=True) == json.dumps(expected_fitness, sort_keys=True)
    assert isinstance(got["metrics"]["chin_ups"]["value"], int)

    # Reading trend on the same DB shows hard runs only (the easy best is not in it) and leaves read_fitness unchanged
    r5_trend = df.read_trend(db_path, uid, "run_5k_s", now=now, enabled=True)
    assert r5_trend["points"][-1] == ["2030-01-13", 1240.0]
    again = df.read_fitness(db_path, uid, now=now, enabled=True)
    again["metrics"].pop("habit_score")
    assert again == expected_fitness


def test_internal_deck_trend_never_logs_values_or_token(dc, caplog):
    t = today_of(dc)
    assert dc.post("/v1/overlay/vitals", json={"items": [
        vital_item(t, "recovery", 71.42),
        vital_item(t, "strain", 13.64, low=9.25, high=15.75),
        vital_item(t, "weight_kg", 83.71),
        vital_item(t, "body_fat_pct", 16.83),
    ]}, headers=auth(dc.hub)).status_code == 200
    assert dc.post("/v1/gym/bests", json={"items": [
        vital_item(t, "bench_1rm_kg", 96.25),
        vital_item(t, "chin_ups", 17),
    ]}, headers=auth(dc.gym)).status_code == 200
    assert dc.put("/v1/overlay/profile", json={
        "birth_year": 1984, "sex": "m",
        "vo2": {"value": 53.47, "method": "vdot", "as_of": t.isoformat()},
    }, headers=auth(dc.token)).status_code == 200
    with db.tx(dc.svc.s.db_path) as c:
        c.execute("INSERT INTO health_age_daily (user_id, local_date, formula_v, chrono_age, offset_y, health_age, factors_json, computed_at) "
                  "VALUES (?,?,2,40,-3.15,36.85,'[]','t')", (dc.uid, t.isoformat()))
        c.execute(
            "INSERT INTO runs (user_id, run_id, start_utc, end_utc, utc_offset_min, zone_id, type, duration_s, distance_m, received_at, stale) "
            "VALUES (?,?,?,?,0,'UTC','tempo',1500,6000,'t',0)",
            (dc.uid, "log_run", iso(now_utc() - timedelta(hours=2)), iso(now_utc() - timedelta(hours=1))),
        )
        c.execute(
            "INSERT INTO run_shape (user_id, run_id, splits_json) VALUES (?,?,?)",
            (dc.uid, "log_run", json.dumps([{"km": 1.0, "pace_s": 247.5}] * 5)),
        )

    caplog.clear()
    caplog.set_level(logging.DEBUG)
    for m in df.METRICS:
        assert dc.get(f"/internal/deck/trend?metric={m}", headers=deck_auth()).status_code == 200
    assert dc.get("/internal/deck/trend?metric=unknown", headers=deck_auth()).status_code == 404
    assert dc.get("/internal/deck/trend?metric=weight_kg", headers=deck_auth("wrong-token")).status_code == 404

    logs_text = " ".join(rec.getMessage() for rec in caplog.records)
    for secret in ("71.42", "13.64", "9.25", "15.75", "83.71", "16.83", "96.25", "53.47", "36.85", "1237.5", DECK_TOKEN):
        assert secret not in logs_text


# ================================================================================================= section 4: talk to coach
@pytest.fixture
def coach_deck(tmp_path, fakes):
    s = make_settings(
        tmp_path,
        coach_chat=True,
        coach_allowlist=frozenset({f"telegram:{OWNER}", f"telegram:{OTHER}"}),
        allowed_ids=frozenset({f"telegram:{OWNER}", f"telegram:{OTHER}"}),
        coach_merge_s=0.0,
        deck_fitness=True,
        deck_token=DECK_TOKEN,
    )
    app = create_app(s, httpx.Client(transport=httpx.MockTransport(fakes.handler)), run_worker=False)
    with TestClient(app) as c:
        c.svc = app.state.svc
        c.token = enrol(c)
        c.put("/v1/me/consent", json={"consent_version": 3}, headers=auth(c.token))
        c.put("/v1/me/timezone", json={"zone_id": "Pacific/Auckland"}, headers=auth(c.token))
        c.uid = sqlite3.connect(s.db_path).execute("SELECT id FROM users WHERE chat_ref=?", (OWNER,)).fetchone()[0]
        object.__setattr__(c.svc.s, "deck_user", c.uid)
        yield c


def test_internal_coach_message_validation_and_body_cap(coach_deck):
    # Invalid msg_id, empty/whitespace text, too long text, extra keys -> 422
    for body in (
        {"msg_id": "short", "text": "hello"},
        {"msg_id": "bad space 1234", "text": "hello"},
        {"msg_id": "x" * 81, "text": "hello"},
        {"msg_id": "valid-msg-01", "text": ""},
        {"msg_id": "valid-msg-01", "text": "   \n\t  "},
        {"msg_id": "valid-msg-01", "text": "a" * 2001},
        {"msg_id": "valid-msg-01", "text": "hello", "extra": 1},
    ):
        assert coach_deck.post("/internal/coach/message", json=body, headers=deck_auth()).status_code == 422, body

    # Body size guard (8 KB) still applies on /internal/*
    big = {"msg_id": "valid-msg-02", "text": "a" * 9000}
    assert coach_deck.post("/internal/coach/message", json=big, headers=deck_auth()).status_code == 413


def test_internal_coach_gate_off_returns_409(coach_deck):
    # Lower consent below coach_consent_required -> coach gate says no -> 409 {"status":"off"}
    coach_deck.put("/v1/me/consent", json={"consent_version": 2, "coach_chat": False}, headers=auth(coach_deck.token))
    r = coach_deck.post("/internal/coach/message", json={"msg_id": "gate-off-001", "text": "how are my legs?"}, headers=deck_auth())
    assert r.status_code == 409 and r.json() == {"status": "off"} and r.headers["cache-control"] == "no-store"


def test_internal_coach_round_trip_idempotent_no_unsent_leak_and_no_text_in_logs(coach_deck, fakes, caplog):
    fakes.coach_queue.append(coach_text("Keep tomorrow <b>easy</b> and steady."))
    caplog.set_level(logging.DEBUG, logger="companion")

    secret_q = "unique sentinel question alpha ninety"
    # First post accepted, repeat with same msg_id also accepted but creates only ONE job
    r1 = coach_deck.post("/internal/coach/message", json={"msg_id": "memo:2030-01-05_1", "text": secret_q}, headers=deck_auth())
    r2 = coach_deck.post("/internal/coach/message", json={"msg_id": "memo:2030-01-05_1", "text": secret_q}, headers=deck_auth())
    assert r1.status_code == 200 and r1.json() == {"status": "accepted"}
    assert r2.status_code == 200 and r2.json() == {"status": "accepted"}
    with db.ro(coach_deck.svc.s.db_path) as c:
        jobs = c.execute("SELECT id, state FROM coach_jobs WHERE user_id=?", (coach_deck.uid,)).fetchall()
    assert len(jobs) == 1 and jobs[0]["state"] == "pending"

    # Pending before worker runs, while running, while replied (unsent), and while sending
    assert coach_deck.get("/internal/coach/reply?msg_id=memo:2030-01-05_1", headers=deck_auth()).json() == {"state": "pending"}
    with db.tx(coach_deck.svc.s.db_path) as c:
        c.execute("UPDATE coach_jobs SET state='running' WHERE id=?", (jobs[0]["id"],))
    assert coach_deck.get("/internal/coach/reply?msg_id=memo:2030-01-05_1", headers=deck_auth()).json() == {"state": "pending"}
    with db.tx(coach_deck.svc.s.db_path) as c:
        c.execute("UPDATE coach_jobs SET state='pending' WHERE id=?", (jobs[0]["id"],))

    # Fail Telegram send on first try: job stays in state='replied' (NOT yet sent!), so reply lookup MUST still say pending!
    fakes.fail("sendMessage", status=500, times=1)
    coach_deck.svc.coach.step(real_now() + timedelta(seconds=5))
    with db.ro(coach_deck.svc.s.db_path) as c:
        st = c.execute("SELECT state FROM coach_jobs WHERE id=?", (jobs[0]["id"],)).fetchone()["state"]
    assert st == "replied"
    unsent = coach_deck.get("/internal/coach/reply?msg_id=memo:2030-01-05_1", headers=deck_auth()).json()
    assert unsent == {"state": "pending"}

    # While sending (not yet delivered) -> still pending
    with db.tx(coach_deck.svc.s.db_path) as c:
        c.execute("UPDATE coach_jobs SET state='sending' WHERE id=?", (jobs[0]["id"],))
    assert coach_deck.get("/internal/coach/reply?msg_id=memo:2030-01-05_1", headers=deck_auth()).json() == {"state": "pending"}
    with db.tx(coach_deck.svc.s.db_path) as c:
        c.execute("UPDATE coach_jobs SET state='replied' WHERE id=?", (jobs[0]["id"],))

    # Now let the retry send succeed -> delivered to Telegram AND reply lookup returns plain text
    coach_deck.svc.coach.send_job(jobs[0]["id"])
    assert any("Keep tomorrow" in txt for txt in fakes.tg_texts())
    done = coach_deck.get("/internal/coach/reply?msg_id=memo:2030-01-05_1", headers=deck_auth()).json()
    assert done == {"state": "replied", "text": "Keep tomorrow easy and steady."}

    # Neither the runner text nor the coach reply nor the token was logged
    logs_text = " ".join(rec.getMessage() for rec in caplog.records)
    assert secret_q not in logs_text
    assert "Keep tomorrow" not in logs_text
    assert DECK_TOKEN not in logs_text


def test_internal_coach_red_flag_and_dropped_or_failed_jobs(coach_deck, fakes):
    # 1. Hard red flag goes through CoachChat.accept safety rail -> sent immediately -> replied
    r = coach_deck.post("/internal/coach/message", json={"msg_id": "redflag-0001", "text": "I have chest pain right now"}, headers=deck_auth())
    assert r.status_code == 200 and r.json() == {"status": "accepted"}
    rep = coach_deck.get("/internal/coach/reply?msg_id=redflag-0001", headers=deck_auth()).json()
    assert rep["state"] == "replied" and rep["text"]

    # 2. Dropped/cancelled job (paused before claim) -> state: failed
    assert coach_deck.post("/internal/coach/message", json={"msg_id": "cancelled-01", "text": "what is my next run?"}, headers=deck_auth()).status_code == 200
    with db.tx(coach_deck.svc.s.db_path) as c:
        c.execute("UPDATE users SET paused=1 WHERE id=?", (coach_deck.uid,))
    coach_deck.svc.coach.drain(real_now() + timedelta(seconds=10))
    assert coach_deck.get("/internal/coach/reply?msg_id=cancelled-01", headers=deck_auth()).json() == {"state": "failed"}

    # 3. Failed send (5 Telegram failures -> state='failed') -> state: failed
    with db.tx(coach_deck.svc.s.db_path) as c:
        c.execute("UPDATE users SET paused=0 WHERE id=?", (coach_deck.uid,))
    fakes.coach_queue.append(coach_text("Easy jog tomorrow."))
    assert coach_deck.post("/internal/coach/message", json={"msg_id": "sendfail-001", "text": "plan check"}, headers=deck_auth()).status_code == 200
    fakes.fail("sendMessage", status=500, times=5)
    coach_deck.svc.coach.step(real_now() + timedelta(seconds=10))
    with db.ro(coach_deck.svc.s.db_path) as c:
        jid = c.execute("SELECT id FROM coach_jobs WHERE msg_mac=?", (coach_deck.svc._mac("deck:sendfail-001"),)).fetchone()["id"]
    for _ in range(4):
        coach_deck.svc.coach.send_job(jid)
    assert coach_deck.get("/internal/coach/reply?msg_id=sendfail-001", headers=deck_auth()).json() == {"state": "failed"}


def test_internal_coach_merged_jobs_and_runner_and_source_isolation(coach_deck, fakes):
    # Two deck messages merged into one turn: both msg_ids resolve to the primary job's reply
    object.__setattr__(coach_deck.svc.s, "coach_merge_s", 5.0)
    fakes.coach_queue.append(coach_text("Good call, take an easy day."))
    assert coach_deck.post("/internal/coach/message", json={"msg_id": "merged-00001", "text": "legs feel heavy"}, headers=deck_auth()).status_code == 200
    assert coach_deck.post("/internal/coach/message", json={"msg_id": "merged-00002", "text": "should I rest?"}, headers=deck_auth()).status_code == 200
    coach_deck.svc.coach.drain(real_now() + timedelta(seconds=20))
    for mid in ("merged-00001", "merged-00002"):
        assert coach_deck.get(f"/internal/coach/reply?msg_id={mid}", headers=deck_auth()).json() == {
            "state": "replied", "text": "Good call, take an easy day.",
        }

    # Unknown msg_id -> 404
    assert coach_deck.get("/internal/coach/reply?msg_id=unknown-9999", headers=deck_auth()).status_code == 404

    # A Telegram message cannot be looked up via /internal/coach/reply even if its tg:<id> is passed
    fakes.coach_queue.append(coach_text("Telegram only answer."))
    upd = {"update_id": 777777, "message": {"message_id": 777777, "text": "from telegram",
                                            "chat": {"id": int(OWNER), "type": "private"}, "from": {"id": int(OWNER)}}}
    coach_deck.svc.handle_inbound(TelegramChannel.parse(upd), now=real_now())
    coach_deck.svc.coach.drain(real_now() + timedelta(seconds=30))
    assert coach_deck.get("/internal/coach/reply?msg_id=tg:777777", headers=deck_auth()).status_code == 404

    # Another runner's deck job cannot be looked up by deck_user
    other_tok = enrol(coach_deck, ref=OTHER)
    coach_deck.put("/v1/me/consent", json={"consent_version": 3}, headers=auth(other_tok))
    other_uid = sqlite3.connect(coach_deck.svc.s.db_path).execute("SELECT id FROM users WHERE chat_ref=?", (OTHER,)).fetchone()[0]
    with db.tx(coach_deck.svc.s.db_path) as c:
        c.execute(
            "INSERT INTO coach_jobs (user_id, msg_mac, kind, state, created_at, sent_at) VALUES (?, ?, 'chat', 'sent', 't', 't')",
            (other_uid, coach_deck.svc._mac("deck:other-user-01")),
        )
        jid = c.execute("SELECT last_insert_rowid()").fetchone()[0]
        c.execute("INSERT INTO coach_messages (user_id, job_id, role, text, ts) VALUES (?, ?, 'coach', 'private', 't')", (other_uid, jid))
    assert coach_deck.get("/internal/coach/reply?msg_id=other-user-01", headers=deck_auth()).status_code == 404


# ================================================================================================= privacy page disclosures
def _privacy_html() -> str:
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    with open(os.path.join(root, "docs", "privacy", "index.html"), encoding="utf-8") as f:
        return f.read()


def _plain(fragment: str) -> str:
    return re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", fragment.replace("&amp;", "&"))).strip().lower()


def _section_li(html: str, heading: str) -> str:
    m = re.search(rf"<li><strong>{re.escape(heading)}</strong>(.*?)</li>", html, re.S)
    assert m is not None, f"missing privacy item: {heading}"
    return _plain(m.group(0))


def test_privacy_page_talk_to_coach_and_deepgram_disclosure():
    html = _privacy_html()

    talk = _section_li(html, '"Talk to Coach" from Cockpit.')
    assert "deepgram" in talk
    assert "speech-to-text" in talk
    assert "not to keep" in talk
    assert "fails" in talk and "owner's own server" in talk
    assert "30 days" in talk
    assert "keeps the text" in talk and "deleted there" in talk

    m = re.search(r"<h3>Where it goes</h3>\s*<ul>(.*?)</ul>", html, re.S)
    assert m is not None, "missing 'Where it goes' list"
    items = [_plain(li) for li in re.findall(r"<li>(.*?)</li>", m.group(1), re.S)]
    deepgram_items = [it for it in items if "deepgram" in it]
    assert len(deepgram_items) == 1
    assert "only" in deepgram_items[0] and "talk to coach" in deepgram_items[0] and "cockpit" in deepgram_items[0]


def test_privacy_page_switching_off_resend_and_gym_paragraph_no_repeat():
    html = _privacy_html()

    off = _section_li(html, "Switching off keeps your data.")
    assert "stays there" in off and "comes back when you turn it on again" in off
    assert "stops the apps sending" in off and "stops claude reading" in off

    gone = _section_li(html, "Deleting.")
    assert "delete my health data" in gone and "delete everything" in gone and "whoop history" in gone
    assert "stop and remove" in gone and "send my gym sessions" in gone
    assert "send my bests to my desk deck" in gone and "still on" in gone
    assert "sends those figures again" in gone and "within about a day" in gone
    assert "health supreme" in gone and "sends its figures again" in gone
    assert 'if you tap "delete my health data" in run and turn "daily check-in & health age" on again' in gone
    assert "while a desk deck switch is still on" in gone
    assert "copies in backups are gone within 15 days" in gone

    gym = _section_li(html, "Gym Supreme.")
    assert "choosing delete everything" not in gym
    assert "copies in backups are gone within 15 days" not in gym
    assert "deleting" in gym and "switching off" not in gym   # the section it points to
