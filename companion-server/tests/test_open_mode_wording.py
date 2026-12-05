"""Open mode, PR3a (eng-review 5-Dec B4): which consent WORDING a runner agreed to, stored apart from the consent number.

Old app builds show the Max wording ("the app owner's personal Claude subscription") and re-PUT consent 3 or 4 on every
upload, so the number alone can never mean "agreed to OpenRouter". users.coach_wording records it: "max1" (the Max sheet,
backfilled for everyone already at 3 or more) or "or1" (the OpenRouter sheet, sent only by the new app). A runner routed to
OpenRouter needs "or1" before any model call (gate reason "wording"); a runner on the claude-cli sidecar needs nothing.
/v1/me says what to show in `coach_offer`; the legacy `coach_available` stays false for anyone routed to OpenRouter, so an
old build never offers them the Max sheet.
"""
from __future__ import annotations

import dataclasses
import sqlite3

import httpx
import pytest

from companion import db, llm
from companion.coach import redflag
from companion.config import Settings

from conftest import OWNER, auth, coach_text, make_settings
from test_coach_chat import rows, run_worker, say, uid_of
from test_coach_open import T0, client, start
from test_open_mode_guard import sidecar  # noqa: F401  (fixture)


def routed(tmp_path, fakes, **over):
    base = dict(llm_backend="claude-cli", llm_socket=str(tmp_path / "llm.sock"), llm_others="openrouter",
                openrouter_key="or-test-key", coach_operators=frozenset(), coach_wording_gate=True)
    base.update(over)
    return client(tmp_path, fakes, **base)


def put(c, v, **kw):
    return c.put("/v1/me/consent", json={"consent_version": v, **kw}, headers=auth(c.token))


def wording(c):
    return rows(c, "SELECT coach_wording FROM users")[0]["coach_wording"]


def offer(c):
    return c.get("/v1/me", headers=auth(c.token)).json()["profile"]


def test_from_env_always_turns_the_wording_gate_on(tmp_path):
    for backend in ("claude-cli", "openrouter"):
        s = Settings.from_env({"COMPANION_PEPPER": "x" * 20, "COMPANION_LLM_BACKEND": backend})
        assert s.coach_wording_gate is True, backend
    assert make_settings(tmp_path).coach_wording_gate is False   # directly built Settings (tests) only


def test_a_runner_on_the_old_wording_is_held_until_they_agree_to_the_new_one(tmp_path, fakes, sidecar):
    tc, app = routed(tmp_path, fakes)
    with tc as c:
        start(c, app)
        assert put(c, 3).status_code == 200                      # an old build: no wording field
        uid = uid_of(c)
        assert wording(c) is None and c.svc.coach.gate_for(uid) == "wording"
        say(c, "how do I pace my tempo?", now=T0)
        run_worker(c)
        from companion.service import COACH_REASK
        assert fakes.tg_texts()[-1] == COACH_REASK and "update" in COACH_REASK.lower()
        assert fakes.coach_calls == [] and fakes.screen_calls == [] and sidecar == []
        p = offer(c)
        assert p["coach_available"] is False                     # an old build never shows the Max sheet to this runner
        assert p["coach_offer"] == {"available": True, "wording": "or1", "reask": True}
        assert put(c, 3, coach_wording="or1").json()["status"] == "ok"   # the new app's re-ask sheet, Agree
        assert wording(c) == "or1" and c.svc.coach.gate_for(uid) is None
        assert offer(c)["coach_offer"] == {"available": True, "wording": "or1", "reask": False}
        fakes.coach_queue = [coach_text("Keep it smooth and steady today.")]
        say(c, "and now?", now=T0)
        run_worker(c)
        assert fakes.tg_texts()[-1] == "Keep it smooth and steady today." and sidecar == []


def test_an_omitted_field_never_sets_or_clears_the_wording(tmp_path, fakes):
    tc, app = routed(tmp_path, fakes)
    with tc as c:
        start(c, app)
        put(c, 3, coach_wording="or1")
        for v in (3, 4, 3, 4):                                    # an old build re-stating its number on every upload
            put(c, v)
            assert wording(c) == "or1"


def test_the_wording_is_kept_only_while_consent_is_at_the_coach_version(tmp_path, fakes):
    tc, app = routed(tmp_path, fakes)
    with tc as c:
        start(c, app)
        put(c, 2, coach_wording="or1")                            # check-ins only: no coach wording to record
        assert wording(c) is None
        put(c, 4, coach_wording="or1")                            # a v4 grant from below the coach version is ignored
        assert wording(c) is None
        put(c, 3, coach_wording="or1")
        assert wording(c) == "or1"
        put(c, 3, coach_chat=False)                               # Turn off the coach: the wording goes with it
        assert wording(c) is None
        put(c, 3, coach_wording="or1")
        put(c, 0)                                                 # a real withdrawal
        assert wording(c) is None


def test_a_re_agree_from_a_higher_stored_version_is_recorded_with_its_time(tmp_path, fakes):
    tc, app = routed(tmp_path, fakes)
    with tc as c:
        start(c, app)
        put(c, 3)
        put(c, 4)                                                 # v4 on the old wording
        with db.tx(c.svc.s.db_path) as q:                         # agreed long ago (the PUTs share one wall-clock second)
            q.execute("UPDATE users SET coach_consent_at='2026-10-01T00:00:00Z'")
        before = rows(c, "SELECT coach_consent_at FROM users")[0]["coach_consent_at"]
        r = put(c, 3, coach_wording="or1")                        # the re-ask sheet of an app at 3: number ignored, wording kept
        assert wording(c) == "or1" and rows(c, "SELECT checkin_consent FROM users")[0]["checkin_consent"] == 4
        assert r.json()["status"] == "ok"
        after = rows(c, "SELECT coach_consent_at FROM users")[0]["coach_consent_at"]
        assert after is not None and after != before              # "we record when you agreed" stays true


def test_operator_seeding_from_the_cli_never_grants_the_new_wording(tmp_path, fakes):
    tc, app = routed(tmp_path, fakes)
    with tc as c:
        start(c, app)
        c.svc.set_checkin_consent(uid_of(c), 3, source="cli", coach_wording="or1")
        assert wording(c) is None


def test_an_unknown_wording_is_refused(tmp_path, fakes):
    tc, app = routed(tmp_path, fakes)
    with tc as c:
        start(c, app)
        assert put(c, 3, coach_wording="max2").status_code == 422


# ------------------------------------------------------------------------------------------------- Opus on #492
def test_the_operator_echoing_the_offered_max1_wording_is_taken(tmp_path, fakes):
    """P2-2: the app echoes coach_offer.wording. The operator on the sidecar is offered max1; that PUT must succeed and
    keep the version and toggles, never 422."""
    tc, app = routed(tmp_path, fakes)
    with tc as c:
        start(c, app)
        put(c, 2)
        uid = uid_of(c)
        c.svc.s = dataclasses.replace(c.svc.s, coach_operators=frozenset({uid}))
        c.svc.coach.s = c.svc.s
        assert offer(c)["coach_offer"]["wording"] == "max1"
        r = put(c, 3, coach_wording="max1")
        assert r.status_code == 200 and r.json()["status"] == "ok"
        assert rows(c, "SELECT checkin_consent, coach_wording FROM users")[0] == {"checkin_consent": 3, "coach_wording": "max1"}
        r = put(c, 4, coach_wording="max1", health_notes=True)
        assert r.status_code == 200 and rows(c, "SELECT checkin_consent, memory_health_optin FROM users")[0] == \
            {"checkin_consent": 4, "memory_health_optin": 1}


def test_a_wording_is_stored_only_when_it_is_the_one_offered_for_the_runners_route(tmp_path, fakes):
    """P3-1 + P2-2: the wording counts only when it matches the runner's route (or1 OpenRouter, max1 the sidecar). A
    mismatch is not stored, and the consent number still goes through (a route that changed between GET and PUT must not
    lose the runner's choice)."""
    tc, app = routed(tmp_path, fakes)
    with tc as c:
        start(c, app)
        r = put(c, 3, coach_wording="max1")                       # an OpenRouter-routed runner sending the sidecar wording
        assert r.status_code == 200 and wording(c) is None
        assert rows(c, "SELECT checkin_consent FROM users")[0]["checkin_consent"] == 3
    (tmp_path / "none").mkdir()
    tc, app = routed(tmp_path / "none", fakes, llm_others="none")
    with tc as c:
        start(c, app)
        assert put(c, 3, coach_wording="or1").status_code == 200   # routed to no model: or1 must not carry into a later flip
        assert wording(c) is None
    (tmp_path / "op").mkdir()
    tc, app = routed(tmp_path / "op", fakes)
    with tc as c:
        start(c, app)
        put(c, 2)
        uid = uid_of(c)
        c.svc.s = dataclasses.replace(c.svc.s, coach_operators=frozenset({uid}))
        c.svc.coach.s = c.svc.s
        put(c, 3, coach_wording="or1")                            # the sidecar runner sending or1
        assert wording(c) is None


def test_the_current_wording_per_route_is_one_constant():
    """P3-2: a future or2 is one edit: the gate, the offer and the consent check all read llm.WORDING."""
    assert llm.WORDING == {"openrouter": "or1", "claude-cli": "max1"}


def test_a_red_flag_from_a_runner_held_for_wording_still_gets_the_safety_reply(tmp_path, fakes, sidecar):
    tc, app = routed(tmp_path, fakes)
    with tc as c:
        start(c, app)
        put(c, 3)
        uid = uid_of(c)
        say(c, "I've got chest pain and feel dizzy", now=T0)
        run_worker(c)
        assert fakes.tg_texts()[-1] == redflag.template(redflag.URGENT, "Pacific/Auckland")
        assert rows(c, "SELECT kind FROM health_flags WHERE user_id=?", uid) == [{"kind": redflag.URGENT}]
        assert fakes.coach_calls == [] and fakes.screen_calls == [] and sidecar == []


def test_the_operator_on_the_sidecar_needs_no_new_wording(tmp_path, fakes):
    tc, app = routed(tmp_path, fakes)
    with tc as c:
        start(c, app)
        put(c, 3)
        uid = uid_of(c)
        c.svc.s = dataclasses.replace(c.svc.s, coach_operators=frozenset({uid}))
        c.svc.coach.s = c.svc.s
        assert c.svc.coach.gate_for(uid) is None
        p = offer(c)
        assert p["coach_available"] is True and p["coach_offer"] == {"available": True, "wording": "max1", "reask": False}


def test_a_runner_routed_to_no_model_is_offered_nothing(tmp_path, fakes):
    tc, app = routed(tmp_path, fakes, llm_others="none")
    with tc as c:
        start(c, app)
        put(c, 3)
        assert offer(c)["coach_offer"] == {"available": False, "wording": None, "reask": False}


def test_the_export_carries_the_wording(tmp_path, fakes):
    tc, app = routed(tmp_path, fakes)
    with tc as c:
        start(c, app)
        put(c, 3, coach_wording="or1")
        exp = c.get("/v1/me", headers=auth(c.token)).json()
        assert exp["profile"]["coach_wording"] == "or1"


# ------------------------------------------------------------------------------------------------- migration
def test_the_backfill_marks_existing_coach_consents_max1_once(tmp_path):
    path = str(tmp_path / "old.db")
    db.init(path)
    con = sqlite3.connect(path)
    con.execute("ALTER TABLE users DROP COLUMN coach_wording")     # a database from before PR3a
    con.executescript("""
        INSERT INTO users (id, channel, chat_ref, created_at, checkin_consent) VALUES ('u_a','telegram','1','2026-10-01',3);
        INSERT INTO users (id, channel, chat_ref, created_at, checkin_consent) VALUES ('u_b','telegram','2','2026-10-01',4);
        INSERT INTO users (id, channel, chat_ref, created_at, checkin_consent) VALUES ('u_c','telegram','3','2026-10-01',2);
    """)
    con.commit()
    con.close()
    db.init(path)
    db.init(path)
    con = sqlite3.connect(path)
    got = dict(con.execute("SELECT id, coach_wording FROM users ORDER BY id").fetchall())
    assert got == {"u_a": "max1", "u_b": "max1", "u_c": None}
    con.execute("UPDATE users SET coach_wording='or1' WHERE id='u_a'")
    con.execute("UPDATE users SET checkin_consent=3 WHERE id='u_c'")   # agrees later on an old build: stays NULL, never max1-by-backfill
    con.commit()
    con.close()
    db.init(path)                                                  # the backfill runs only when the column is added
    con = sqlite3.connect(path)
    got = dict(con.execute("SELECT id, coach_wording FROM users ORDER BY id").fetchall())
    assert got == {"u_a": "or1", "u_b": "max1", "u_c": None}
    con.close()
