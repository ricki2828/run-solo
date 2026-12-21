"""Device token revocation: the hub's switch-off and unlink. Synthetic values only."""
from datetime import timedelta

from companion import db
from companion.app import STATUS_PER_MIN
from companion.timeutil import parse_iso
from conftest import auth
from test_overlay import enrol_app, frozen_clock, oc, on, q, today_of  # noqa: F401  (fixtures)
from test_overlay_measured import hub, night, post  # noqa: F401  (fixtures)


def users(c):
    return q(c, "SELECT COUNT(*) n FROM users")[0]["n"]


def test_switch_off_revokes_the_hub_token_only(hub):
    assert post(hub, night(today_of(hub)), hub.hub).status_code == 200
    first = hub.delete("/v1/overlay/app", headers=auth(hub.hub))
    assert first.json()["measured"] == 1
    assert post(hub, night(today_of(hub)), hub.hub).status_code == 401
    assert hub.get("/v1/overlay", headers=auth(hub.hub)).status_code == 401
    assert hub.get("/v1/overlay", headers=auth(hub.token)).status_code == 200
    again = hub.delete("/v1/overlay/app", headers=auth(hub.hub))
    assert again.status_code == 200 and again.json() == {"status": "ok", "app": "health", "slots": 0, "workout_summaries": 0}


def test_run_and_gym_keep_their_tokens_after_their_own_switch_off(hub):
    gym = enrol_app(hub, "gym")
    for token in (hub.token, gym):
        assert hub.delete("/v1/overlay/app", headers=auth(token)).status_code == 200
        assert hub.svc.authenticate_device(token) is not None   # still enrolled
        assert hub.get("/v1/overlay", headers=auth(token)).status_code == (200 if token == hub.token else 404)


def test_self_revoke_keeps_data_and_is_repeatable(hub):
    assert post(hub, night(today_of(hub)), hub.hub).status_code == 200
    for _ in range(2):
        r = hub.post("/v1/devices/self/revoke", headers=auth(hub.hub))
        assert r.status_code == 200 and r.json() == {"status": "ok", "app": "health"}
    assert post(hub, night(today_of(hub)), hub.hub).status_code == 401
    assert q(hub, "SELECT COUNT(*) n FROM overlay_measured")[0]["n"] == 1
    # Unlinking removed no rows, so a switch-off with that token must not say it did.
    assert hub.delete("/v1/overlay/app", headers=auth(hub.hub)).status_code == 401
    assert hub.post("/v1/devices/self/revoke", headers=auth("nope")).status_code == 401
    assert hub.post("/v1/devices/self/revoke").status_code == 401


def test_a_runner_whose_only_token_is_revoked_is_not_purged(hub):
    hub.svc.revoke_device(hub.token)      # leaves the hub's as the only one
    hub.delete("/v1/overlay/app", headers=auth(hub.hub))
    made = parse_iso(q(hub, "SELECT created_at FROM users")[0]["created_at"])
    hub.svc.purge(made + timedelta(days=2))
    assert users(hub) == 1


def test_enrolling_again_clears_the_old_marker(hub):
    hub.delete("/v1/overlay/app", headers=auth(hub.hub))
    fresh = enrol_app(hub, "health")
    assert hub.get("/v1/overlay", headers=auth(fresh)).status_code == 200
    assert [r["app"] for r in q(hub, "SELECT app FROM devices WHERE app='health'")] == ["health"]
    assert hub.delete("/v1/overlay/app", headers=auth(hub.hub)).status_code == 401


def test_an_unknown_token_opens_no_write_transaction(hub, monkeypatch):
    def no_write(*_a, **_k):
        raise AssertionError("write transaction")

    monkeypatch.setattr(db, "tx", no_write)
    assert hub.svc.revoke_device("nope-nope-nope") is None


def test_self_revoke_is_limited_per_ip(hub):
    codes = [hub.post("/v1/devices/self/revoke", headers=auth("nope")).status_code for _ in range(STATUS_PER_MIN + 1)]
    assert codes[:-1] == [401] * STATUS_PER_MIN and codes[-1] == 429
