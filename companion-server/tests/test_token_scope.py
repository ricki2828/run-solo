"""Token scoping (fitness-score-link plan, phase 1; review BLOCK a): a device token reaches only its own app's routes.

Before this, every account route (DELETE /v1/me, runs, settings, consent) took any app's token. A token of another app now
gets 404, never 401/403 (B6: the apps wipe their token on those). The expected table below is written out from the plan,
not imported from the app, so a change to SCOPE has to change this file too. Synthetic values only."""
from datetime import timedelta

import pytest

from companion.timeutil import iso
from conftest import auth, run_payload
from test_overlay import edit, enrol_app, frozen_clock, now_utc, oc, on, q, today_of  # noqa: F401  (fixtures)

RUN, HEALTH, GYM = "run", "health", "gym"
APPS = (RUN, HEALTH, GYM)
ACCOUNT = {RUN}
READ = {RUN, HEALTH}   # Gym left it (a leaked Gym token must not read the overlay): it reaches only /v1/gym/edit + self-service
WRITE = {RUN, HEALTH}
HUB = {HEALTH}


def _monday(c):
    t = today_of(c)
    return (t - timedelta(days=t.weekday())).isoformat()


def _measured(c):
    return {"day": (today_of(c) - timedelta(days=1)).isoformat(), "source": "strap",
            "computed_at": iso(now_utc() - timedelta(minutes=5)), "rhr": 55}


def _activity(op):
    start = now_utc() - timedelta(hours=3)
    return {"op_id": op, "start": iso(start), "end": iso(start + timedelta(minutes=40)), "kind": "walk", "source": "manual",
            "estimated": False}


# (method, path, body(c) or None, apps allowed). Non-destructive routes only; the ones that delete or revoke are below.
MATRIX = [
    ("POST", "/v1/runs", lambda c: run_payload("scope-r1"), ACCOUNT),
    ("PATCH", "/v1/runs/scope-r1/feel", lambda c: {"feel": "easy"}, ACCOUNT),
    ("PATCH", "/v1/runs/scope-r1/work-pace", lambda c: {"work_pace_actual_s_per_km": 300.0}, ACCOUNT),
    ("GET", "/v1/me", None, ACCOUNT),
    ("GET", "/v1/me/next-session", None, ACCOUNT),
    ("GET", "/v1/me/briefing", None, ACCOUNT),
    ("PUT", "/v1/me/settings", lambda c: {"weather": False}, ACCOUNT),
    ("PUT", "/v1/me/consent", lambda c: {"consent_version": 2}, ACCOUNT),
    ("PUT", "/v1/me/timezone", lambda c: {"zone_id": "Pacific/Auckland"}, ACCOUNT),
    ("PUT", "/v1/overlay", None, WRITE),
    ("GET", "/v1/overlay", None, READ),
    ("GET", "/v1/overlay?with=others", None, READ),
    ("GET", "/v1/overlay/tiles", None, HUB),
    ("POST", "/v1/overlay/habits",
     lambda c: {"edits": [edit(f"op-scope-{c.n}", today_of(c) - timedelta(days=1), "food", "yes")]}, WRITE),
    ("POST", "/v1/overlay/habits/v2",
     lambda c: {"edits": [{"op_id": f"op-scope-v2-{c.n}", "day": today_of(c).isoformat(), "pillar": "sugar", "value": "none",
                           "edited_at": iso(now_utc())}]}, WRITE),
    ("GET", "/v1/overlay/habits/today", None, READ),
    ("GET", "/v1/overlay/habits/history?days=7", None, READ),
    ("POST", "/v1/overlay/habits/log", lambda c: {"op_id": f"op-scope-log-{c.n}", "day": today_of(c).isoformat(),
                                                  "pillar": "sugar", "value": "none"}, WRITE),
    ("PUT", "/v1/overlay/profile", lambda c: {"birth_year": 1980}, WRITE),
    ("PUT", "/v1/overlay/week-plan", lambda c: {"monday": _monday(c), "slots": []}, {RUN}),
    ("POST", "/v1/overlay/measured", _measured, HUB),
    ("POST", "/v1/overlay/activities", lambda c: _activity(f"act-scope-{c.n}"), HUB),
    ("GET", "/v1/overlay/activities?from=2026-11-23&to=2026-11-29", None, HUB),
    ("DELETE", "/v1/overlay/activities/act-scope-gone", None, HUB),
    ("PUT", "/v1/overlay/fixed-slots", lambda c: {"slots": []}, HUB),
    ("GET", "/v1/overlay/training-week", None, {RUN}),
    ("POST", "/v1/overlay/coach-week/undo", lambda c: {"monday": _monday(c), "type": "quality"}, {RUN}),
    ("PUT", "/v1/overlay/slot-missed", lambda c: {"slot_id": "fx-none-20261129", "missed": True}, HUB),
    ("PUT", "/v1/gym/session/gym-scope-01", lambda c: {k: v for k, v in _activity("x").items() if k in ("start", "end")} | {"legs": True}, {GYM}),
    ("DELETE", "/v1/gym/session/gym-scope-gone", None, {GYM}),
    ("PUT", "/v1/overlay/progress", lambda c: {"day": today_of(c).isoformat(), "score": 70, "parts": 3, "of": 3, "formula_v": 1,
                                               "computed_at": iso(now_utc())}, HUB),
    ("POST", "/v1/overlay/vitals", lambda c: {"items": [{"day": today_of(c).isoformat(), "metric": "recovery", "value": 60,
                                                         "computed_at": iso(now_utc())}]}, HUB),
    ("DELETE", "/v1/overlay/vitals", None, HUB),
    ("POST", "/v1/gym/bests", lambda c: {"items": [{"day": today_of(c).isoformat(), "metric": "chin_ups", "value": 10,
                                                    "computed_at": iso(now_utc())}]}, {GYM}),
    ("DELETE", "/v1/gym/bests", None, {GYM}),
]
# Routes that delete or revoke (each tested on its own below), and the ones with no token at all.
DESTRUCTIVE = [("DELETE", "/v1/me"), ("DELETE", "/v1/overlay"), ("POST", "/v1/overlay/off"),
               ("DELETE", "/v1/overlay/data"), ("DELETE", "/v1/overlay/app"),
               ("POST", "/v1/devices/self/revoke")]
GYM_ONLY = [("POST", "/v1/gym/edit")]   # the Gym token's one route; gate behaviour is tested in test_gym_edit.py
NO_TOKEN = [("POST", "/v1/enrol/start"), ("POST", "/v1/enrol/status"), ("POST", "/v1/enrol/confirm")]


@pytest.fixture
def three(oc):
    """One runner with all three apps enrolled and the overlay on, and the coach's other sports switched on."""
    object.__setattr__(oc.svc.s, "coach_sports", True)
    object.__setattr__(oc.svc.s, "deck_fitness", True)
    on(oc)
    oc.tokens = {RUN: oc.token, HEALTH: enrol_app(oc, HEALTH), GYM: enrol_app(oc, GYM)}
    oc.n = 0
    return oc


def call(c, method, path, token, body=None):
    c.n = getattr(c, "n", 0) + 1
    return c.request(method, path, headers=auth(token), json=body(c) if callable(body) else body)


def refused(r):
    return r.status_code == 404 and r.json() == {"detail": "not found"} and r.headers.get("cache-control") == "no-store"


def test_every_v1_route_is_in_the_scope_table(three):
    """A new /v1 route must be added here (and to SCOPE) before it can ship."""
    covered = {(m, p.split("?")[0]) for m, p, _, _ in MATRIX} | set(DESTRUCTIVE) | set(NO_TOKEN) | set(GYM_ONLY)
    covered = {(m, "/v1/runs/{run_id}/" + p.rsplit("/", 1)[1] if p.startswith("/v1/runs/") and p.endswith(("/feel", "/work-pace")) else
                "/v1/overlay/activities/{op_id}" if p.startswith("/v1/overlay/activities/") else
                "/v1/gym/session/{op_id}" if p.startswith("/v1/gym/session/") else p) for m, p in covered}
    live = {(m, r.path) for r in three.app.routes if getattr(r, "path", "").startswith("/v1/") for m in r.methods}
    assert live == covered


@pytest.mark.parametrize("method,path,body,allowed", MATRIX, ids=[f"{m} {p}" for m, p, _, _ in MATRIX])
def test_each_app_token_reaches_only_its_routes(three, method, path, body, allowed):
    if path.startswith("/v1/runs/"):   # the feel needs a run of the runner's
        assert call(three, "POST", "/v1/runs", three.token, lambda c: run_payload("scope-r1")).status_code == 202
    for app in APPS:
        r = call(three, method, path, three.tokens[app], body)
        if app in allowed:
            assert r.status_code < 400 and r.status_code != 404, (app, r.status_code, r.text)
        else:
            assert refused(r), (app, r.status_code, r.text)


@pytest.mark.parametrize("method,path,body,allowed", MATRIX, ids=[f"{m} {p}" for m, p, _, _ in MATRIX])
def test_a_refused_token_gets_404_even_with_a_bad_body(three, method, path, body, allowed):
    """The scope is checked before the body: a refused app learns nothing from a 422."""
    for app in set(APPS) - allowed:
        r = three.request(method, path, headers=auth(three.tokens[app]), content=b"{not json")
        assert refused(r), (app, r.status_code, r.text)


def test_unknown_and_revoked_tokens_stay_401(three):
    assert three.get("/v1/me", headers=auth("nope-not-a-token")).status_code == 401
    assert three.get("/v1/overlay", headers=auth("nope-not-a-token")).status_code == 401
    assert three.get("/v1/me").status_code == 401
    assert three.post("/v1/devices/self/revoke", headers=auth(three.tokens[GYM])).status_code == 200
    assert three.get("/v1/overlay", headers=auth(three.tokens[GYM])).status_code == 401


def test_a_health_or_gym_token_cannot_delete_the_account(three):
    for app in (HEALTH, GYM):
        assert refused(three.delete("/v1/me", headers=auth(three.tokens[app])))
    assert q(three, "SELECT COUNT(*) n FROM users")[0]["n"] == 1
    assert three.get("/v1/me", headers=auth(three.token)).status_code == 200
    assert three.delete("/v1/me", headers=auth(three.token)).json() == {"status": "deleted"}
    assert q(three, "SELECT COUNT(*) n FROM users")[0]["n"] == 0


def test_a_health_or_gym_token_cannot_post_a_run_or_change_consent(three):
    for app in (HEALTH, GYM):
        assert refused(call(three, "POST", "/v1/runs", three.tokens[app], lambda c: run_payload("sneaky")))
        assert refused(call(three, "PUT", "/v1/me/consent", three.tokens[app], {"consent_version": 0}))
    assert q(three, "SELECT COUNT(*) n FROM runs")[0]["n"] == 0


def test_only_run_can_switch_off_or_wipe_every_apps_overlay_rows(three):
    for app in (HEALTH, GYM):
        for m, p in (("DELETE", "/v1/overlay"), ("POST", "/v1/overlay/off"), ("DELETE", "/v1/overlay/data")):
            assert refused(three.request(m, p, headers=auth(three.tokens[app])))
    assert q(three, "SELECT overlay_optin FROM users")[0]["overlay_optin"] == 1
    assert three.delete("/v1/overlay", headers=auth(three.token)).json() == {"status": "off", "data": "kept"}
    assert q(three, "SELECT overlay_optin FROM users")[0]["overlay_optin"] == 0
    assert three.delete("/v1/overlay/data", headers=auth(three.token)).json() == {"status": "deleted"}


@pytest.mark.parametrize("app", APPS)
def test_every_app_can_switch_itself_off_and_unlink(three, app):
    r = three.delete("/v1/overlay/app", headers=auth(three.tokens[app]))
    assert r.status_code == 200 and r.json()["app"] == app
    r = three.post("/v1/devices/self/revoke", headers=auth(three.tokens[app]))
    assert r.status_code == 200 and r.json() == {"status": "ok", "app": app}


def test_a_refused_call_spends_none_of_the_runners_overlay_calls(three, monkeypatch):
    # Find the limiter the overlay routes share, and give it one call.
    from companion.overlay import UserLimiter
    seen = []
    monkeypatch.setattr(UserLimiter, "allow", lambda self, key: seen.append(key) or True)
    for _ in range(3):
        assert refused(call(three, "POST", "/v1/overlay/measured", three.token, _measured))
    assert seen == []
    assert call(three, "GET", "/v1/overlay", three.token).status_code == 200
    assert seen == [three.uid]


# --- the apps' real calls, replayed with their own token. Every one must still work after the scoping.
# Run (this repo): lib/state/companion.dart:226-464 (enrol, runs, feel, me, next-session, briefing, settings, consent,
# DELETE me) and packages/supreme_overlay/lib/src/api/overlay_client.dart:135-195 (overlay GET/PUT/DELETE, habits,
# week-plan, profile). Run does not call /v1/me/timezone, revoke or /v1/overlay/app today.
RUN_CALLS = [
    ("POST", "/v1/runs", lambda c: run_payload("client-r1")),
    ("PATCH", "/v1/runs/client-r1/feel", lambda c: {"feel": "right"}),
    ("PATCH", "/v1/runs/client-r1/work-pace", lambda c: {"work_pace_actual_s_per_km": 300.0}),
    ("GET", "/v1/me", None),
    ("GET", "/v1/me/next-session", None),
    ("GET", "/v1/me/briefing", None),
    ("PUT", "/v1/me/settings", lambda c: {"weather": True}),
    ("PUT", "/v1/me/settings", lambda c: {"route_shape": True}),
    ("PUT", "/v1/me/settings", lambda c: {"heart_rate": True}),
    ("PUT", "/v1/me/settings", lambda c: {"place_names": True}),
    ("PUT", "/v1/me/consent", lambda c: {"consent_version": 2}),
    ("PUT", "/v1/overlay", None),
    ("GET", "/v1/overlay", None),
    ("POST", "/v1/overlay/habits", lambda c: {"edits": [edit("op-runclient1", today_of(c) - timedelta(days=1), "food", "yes")]}),
    ("PUT", "/v1/overlay/week-plan", lambda c: {"monday": _monday(c), "slots": [
        {"slot_id": "w1", "date": _monday(c), "kind": "run", "title": "Easy run"}]}),
    ("PUT", "/v1/overlay/profile", lambda c: {"birth_year": 1980, "sex": "m"}),
    ("DELETE", "/v1/overlay", None),   # installed apps: switches the overlay off
    ("POST", "/v1/overlay/off", None),   # newer apps: the same
    ("DELETE", "/v1/overlay/data", None),   # last but one
    ("DELETE", "/v1/me", None),        # last: deletes the runner
]
# Health (ricki2828/health-supreme main): lib/hs/overlay_host.dart (its transport rewrites GET /v1/overlay to
# ?with=others and DELETE /v1/overlay to /app, :49-54; enrol :313/:332; activities GET :429, DELETE :452; /app :397),
# lib/hs/upload_queue.dart:125 (measured), :136 (activities POST), and its copy of the shared overlay client
# (overlay GET/PUT, habits, profile). Health does not call week-plan or fixed-slots today.
HEALTH_CALLS = [
    ("PUT", "/v1/overlay", None),
    ("GET", "/v1/overlay?with=others", None),
    ("POST", "/v1/overlay/habits", lambda c: {"edits": [edit("op-hsclient1", today_of(c) - timedelta(days=2), "sleep", "yes")]}),
    ("PUT", "/v1/overlay/profile", lambda c: {"birth_year": 1980}),
    ("POST", "/v1/overlay/measured", _measured),
    ("POST", "/v1/overlay/activities", lambda c: _activity("act-hsclient1")),
    ("GET", "/v1/overlay/activities?from=2026-11-23&to=2026-11-29", None),
    ("DELETE", "/v1/overlay/activities/act-hsclient1", None),
    ("DELETE", "/v1/overlay/app", None),   # last: revokes the hub's token
]


def test_runs_real_calls_all_still_work(three):
    for method, path, body in RUN_CALLS:
        r = call(three, method, path, three.token, body)
        assert r.status_code < 400, (method, path, r.status_code, r.text)


def test_healths_real_calls_all_still_work(three):
    for method, path, body in HEALTH_CALLS:
        r = call(three, method, path, three.tokens[HEALTH], body)
        assert r.status_code < 400, (method, path, r.status_code, r.text)
    assert r.json()["app"] == HEALTH and r.json()["activities"] == 1


def test_gym_route_is_refused_to_run_and_health_tokens_before_the_body(three):
    for app in (RUN, HEALTH):
        for kw in ({"json": {"sentence": "x", "catalog": {"blocks": [], "equipment": [], "gyms": []}}}, {"content": b"{not json"}):
            assert refused(three.request("POST", "/v1/gym/edit", headers=auth(three.tokens[app]), **kw)), app


def test_a_gym_token_reaches_nothing_but_its_route_and_the_self_service_pair(three):
    """Every overlay/account route (read or write) is 404 for it; only gym/edit, gym sessions/bests, DELETE /v1/overlay/app and self-revoke answer."""
    for m, p, body, _ in [m for m in MATRIX if not (m[1].startswith("/v1/gym/session/") or m[1] == "/v1/gym/bests")]:
        assert refused(call(three, m, p, three.tokens[GYM], body)), (m, p)
    for m, p in (("DELETE", "/v1/me"), ("DELETE", "/v1/overlay"), ("POST", "/v1/overlay/off"), ("DELETE", "/v1/overlay/data")):
        assert refused(three.request(m, p, headers=auth(three.tokens[GYM]))), (m, p)
    assert three.delete("/v1/overlay/app", headers=auth(three.tokens[GYM])).status_code == 200
    assert three.post("/v1/devices/self/revoke", headers=auth(three.tokens[GYM])).status_code == 200
