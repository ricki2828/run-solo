"""Open mode, PR2: per-runner model routing (eng-review 5-Dec B3, W1, W2, W4, W5, W6, W9).

COMPANION_LLM_BACKEND stays the primary backend. On claude-cli, operators use the sidecar (Ricki's Max) and everyone else
follows COMPANION_LLM_OTHERS: "none" (the default: no model at all, exactly PR1) or "openrouter" (zero data retention).
Invariants pinned here:
  1. dark (the default) behaves as PR1 (test_open_mode_guard.py passes unmodified);
  2. with others on OpenRouter, in one process, a tester never reaches the sidecar and an operator never reaches OpenRouter;
  3. no cross-backend fallback: a dead sidecar or an OpenRouter refusal gives that runner the template, never the other one;
  4. the sidecar is used only when the primary backend is claude-cli (replay and the simulator rely on it);
  5. others on OpenRouter with no key fails closed (refused, one alert, no "Bearer None" call), and does not stop start-up;
  6. an unknown COMPANION_LLM_OTHERS value fails loudly.
"""
from __future__ import annotations

import dataclasses
from datetime import timedelta

import httpx
import pytest

from companion import db, llm
from companion.coach import llmhealth
from companion.config import CLI_TIMEOUTS, Settings
from companion.writer import Writer

from conftest import OWNER, auth, coach_text, make_settings
from test_coach_chat import OTHER, rows, run_worker, say, uid_of
from test_coach_open import T0, client, consent, start
from test_open_mode_guard import sidecar  # noqa: F401  (fixture)


def routed(tmp_path, fakes, **over):
    base = dict(llm_backend="claude-cli", llm_socket=str(tmp_path / "llm.sock"), llm_others="openrouter",
                openrouter_key="or-test-key")
    base.update(over)
    return client(tmp_path, fakes, **base)


def make_operator(c, uid):
    c.svc.s = dataclasses.replace(c.svc.s, coach_operators=frozenset({uid}))
    c.svc.coach.s = c.svc.s
    c.svc.writer.s = c.svc.s


def openrouter_requests(fakes) -> int:
    return len(fakes.coach_calls) + len(fakes.screen_calls) + len(fakes.llm)


# ------------------------------------------------------------------------------------------------- the route itself
def s_with(tmp_path, **over) -> Settings:
    return make_settings(tmp_path, **{"llm_backend": "claude-cli", "llm_socket": str(tmp_path / "x.sock"),
                                      "coach_operators": frozenset({"u_ricki"}), **over})


def test_routes(tmp_path):
    dark = s_with(tmp_path)                                   # the default: others get nothing
    assert dark.llm_others == "none"
    assert llm.route(dark, "u_ricki") == "claude-cli" and llm.route(dark, "u_tester") is None and llm.route(dark, None) is None
    on = s_with(tmp_path, llm_others="openrouter", openrouter_key="k")
    assert llm.route(on, "u_ricki") == "claude-cli" and llm.route(on, "u_tester") == "openrouter"
    assert llm.route(on, None) is None                         # no runner: never a model on the claude-cli primary
    nokey = s_with(tmp_path, llm_others="openrouter", openrouter_key=None)
    assert llm.route(nokey, "u_tester") is None                # W5: fail closed, no "Bearer None"
    prim = make_settings(tmp_path, llm_backend="openrouter", coach_operators=frozenset({"u_ricki"}))
    assert llm.route(prim, "u_ricki") == "openrouter" and llm.route(prim, "u_tester") == "openrouter"   # invariant 4
    assert llm.cli_allowed(on, "u_tester") and not llm.cli_allowed(dark, "u_tester")   # PR1's name keeps its meaning


def test_an_unknown_others_value_fails_loudly(monkeypatch):
    env = {"COMPANION_PEPPER": "x" * 20, "COMPANION_LLM_OTHERS": "max"}
    with pytest.raises(RuntimeError, match="COMPANION_LLM_OTHERS"):
        Settings.from_env(env)
    assert Settings.from_env({"COMPANION_PEPPER": "x" * 20}).llm_others == "none"
    assert Settings.from_env({"COMPANION_PEPPER": "x" * 20, "COMPANION_LLM_OTHERS": "openrouter"}).llm_others == "openrouter"


def test_replay_and_sim_settings_never_route_to_the_sidecar(tmp_path):
    # replay.py and convo/sim.py force llm_backend="openrouter" with no key to mean "no model": that must stay true.
    s = make_settings(tmp_path, llm_backend="openrouter", openrouter_key=None, coach_operators=frozenset({"u_ricki"}),
                      llm_others="openrouter")
    assert llm.route(s, "u_ricki") != "claude-cli"
    assert not s.llm_ready


# ------------------------------------------------------------------------------------------------- one process, both backends
def test_tester_goes_to_openrouter_and_operator_to_the_sidecar_in_one_process(tmp_path, fakes, sidecar):
    tc, app = routed(tmp_path, fakes, coach_operators=frozenset())
    with tc as c:
        start(c, app)                                           # the tester
        consent(c, 3)
        fakes.coach_queue = [coach_text("Keep it smooth and steady today.")]
        say(c, "how do I pace my tempo?", now=T0)
        run_worker(c)
        assert sidecar == [], "a tester reached Ricki's Max sidecar"
        assert fakes.coach_calls and fakes.tg_texts()[-1] == "Keep it smooth and steady today."
        assert c.get("/v1/me", headers=auth(c.token)).json()["profile"]["coach_available"] is True
        # the same runner made operator: now the sidecar, and not one more OpenRouter request
        make_operator(c, uid_of(c))
        before = openrouter_requests(fakes)
        say(c, "and my long run?", now=T0 + timedelta(minutes=5))
        run_worker(c, T0 + timedelta(minutes=6))
        assert sidecar, "the operator should have gone to the sidecar"
        assert openrouter_requests(fakes) == before, "an operator's text went to OpenRouter"


def test_no_fallback_to_the_other_backend(tmp_path, fakes, sidecar):
    tc, app = routed(tmp_path, fakes, coach_operators=frozenset())
    with tc as c:
        start(c, app)
        consent(c, 3)
        fakes.coach_queue = [402]                               # OpenRouter out of credit
        say(c, "hi coach", now=T0)
        run_worker(c)
        assert sidecar == []                                    # never retried on Max
        make_operator(c, uid_of(c))
        before = len(fakes.coach_calls)
        say(c, "hello again", now=T0 + timedelta(minutes=5))   # the sidecar spy fails every connect
        run_worker(c, T0 + timedelta(minutes=6))
        assert sidecar and len(fakes.coach_calls) == before     # never retried on OpenRouter


def test_dark_is_pr1(tmp_path, fakes, sidecar):
    tc, app = routed(tmp_path, fakes, llm_others="none", coach_operators=frozenset())
    with tc as c:
        start(c, app)
        consent(c, 3)
        say(c, "hi coach", now=T0)
        run_worker(c)
        assert sidecar == [] and openrouter_requests(fakes) == 0
        assert c.svc.coach.gate_for(uid_of(c)) == llm.BACKEND_SCOPE


def test_cards_follow_the_runner(tmp_path, sidecar):
    s = s_with(tmp_path, llm_others="openrouter", openrouter_key="k")
    db.init(s.db_path)
    w = Writer(s, httpx.Client())
    assert w._blocked("u_tester") is None and w._blocked("u_ricki") is None and w._blocked(None) == llm.BACKEND_SCOPE
    dark = Writer(s_with(tmp_path), httpx.Client())
    assert dark._blocked("u_tester") == llm.BACKEND_SCOPE


# ------------------------------------------------------------------------------------------------- web search (W4)
def test_web_search_is_offered_only_on_openrouter_and_goes_through_the_choke_point(tmp_path, fakes, monkeypatch):
    # COMPANION_COACH_WEB_SEARCH on: this test is about the route (off by default since PR3a2, test_open_mode_pin.py)
    tc, app = routed(tmp_path, fakes, coach_operators=frozenset({"u_ricki"}), coach_web_search=True)
    with tc as c:
        start(c, app)
        coach = c.svc.coach
        names = lambda uid: [t["function"]["name"] for t in coach.request_body([], False, uid)["tools"]]   # noqa: E731
        if any(t["name"] == "web_search" for t in coach.prompt.tools):
            assert "web_search" in names("u_tester") and "web_search" not in names("u_ricki")
    from companion.coach.ext import research
    seen = []
    real = llm.post

    def spy(s, http, body, timeout, title, *, uid):
        seen.append(uid)
        return real(s, http, body, timeout, title, uid=uid)
    monkeypatch.setattr(llm, "post", spy)
    s = s_with(tmp_path, llm_others="openrouter", openrouter_key="k", coach_web_search=True)
    db.init(s.db_path)
    answer = httpx.MockTransport(lambda r: httpx.Response(200, json={"choices": [{"message": {"content": "Shoes."}}]}))
    ctx = type("Ctx", (), dict(settings=s, user_id="u_ricki", job_id=None, now=T0, http=httpx.Client(transport=answer),
                               calls=0, cost_usd=0.0, placeholder=lambda self, *_: None))()
    with pytest.raises(ValueError, match="not available"):
        research.call("web_search", {"query": "best shoes for a marathon"}, ctx)   # the operator is on Max: no search
    assert seen == []
    ctx.user_id = "u_tester"
    try:
        research.call("web_search", {"query": "best shoes for a marathon"}, ctx)
    except ValueError:
        pass   # the fake's reply shape does not matter here; the route does
    assert seen == ["u_tester"], "research must go through llm.post with the runner"


# ------------------------------------------------------------------------------------------------- missing key (W5)
def test_others_on_openrouter_with_no_key_refuses_with_one_alert_and_still_starts(tmp_path, fakes, sidecar):
    tc, app = routed(tmp_path, fakes, openrouter_key=None, coach_operators=frozenset())
    with tc as c:
        start(c, app)
        consent(c, 3)
        say(c, "hi coach", now=T0)
        run_worker(c)
        assert sidecar == [] and openrouter_requests(fakes) == 0
        assert c.svc.coach.gate_for(uid_of(c)) == llm.BACKEND_SCOPE
        assert len(rows(c, "SELECT 1 FROM alerts WHERE key LIKE 'llm-others-nokey%'")) == 1


# ------------------------------------------------------------------------------------------------- export (W9) and healthz
def test_export_names_the_runners_own_route(tmp_path, fakes):
    tc, app = routed(tmp_path, fakes, coach_operators=frozenset({"u_ricki"}))
    with tc as c:
        start(c, app)
        svc = c.svc
        assert all("Anthropic" in g and "OpenRouter" not in g for g in svc._model_recipients(True, uid="u_ricki"))
        assert all("OpenRouter" in g for g in svc._model_recipients(True, uid="u_tester"))
        svc.s = dataclasses.replace(svc.s, llm_others="none")
        assert svc._model_recipients(True, uid="u_tester") == []   # routed to no model: no model named
        h = c.get("/healthz").json()
        assert h["llm_backend"] == "claude-cli" and h["llm_others"] == "none"


# ------------------------------------------------------------------------------------------------- health per route (W2)
def test_a_max_limit_does_not_pause_openrouter_runners_and_vice_versa(tmp_path):
    s = s_with(tmp_path, llm_others="openrouter", openrouter_key="k")
    db.init(s.db_path)
    now = llmhealth.PROCESS_START + timedelta(minutes=1)
    with db.tx(s.db_path) as c:
        c.execute("INSERT INTO users (id, channel, chat_ref, created_at) VALUES ('u_ricki','telegram','1',?), ('u_tester','telegram','2',?)",
                  (now.isoformat(), now.isoformat()))
        c.execute("INSERT INTO coach_jobs (user_id, msg_mac, kind, state, outcome, created_at, replied_at) "
                  "VALUES ('u_ricki','m1','chat','replied','http_402',?,?)", (now.isoformat(), now.isoformat()))
    with db.ro(s.db_path) as c:
        assert llmhealth.background_blocked(c, now, s, "u_ricki")
        assert not llmhealth.background_blocked(c, now, s, "u_tester")
    with db.tx(s.db_path) as c:
        c.execute("INSERT INTO coach_jobs (user_id, msg_mac, kind, state, outcome, created_at, replied_at) "
                  "VALUES ('u_ricki','m2','chat','replied','ok',?,?), ('u_tester','m3','chat','replied','http_402',?,?)",
                  (now.isoformat(),) * 4)
    with db.ro(s.db_path) as c:
        assert not llmhealth.background_blocked(c, now, s, "u_ricki")
        assert llmhealth.background_blocked(c, now, s, "u_tester")
        assert llmhealth.pause_h(s, "claude-cli") == llmhealth.HARD_PAUSE_CLI_H
        assert llmhealth.pause_h(s, "openrouter") == llmhealth.HARD_PAUSE_H


# ------------------------------------------------------------------------------------------------- timeouts (W1)
def test_timeouts_follow_the_runners_route():
    s = Settings.from_env({"COMPANION_PEPPER": "x" * 20, "COMPANION_LLM_OTHERS": "openrouter", "COMPANION_OPENROUTER_KEY": "k",
                           "COMPANION_COACH_OPERATORS": "u_ricki"})
    assert s.llm_backend == "claude-cli"
    for name, slow in CLI_TIMEOUTS.items():
        assert llm.timeout(s, name, "u_ricki") == slow
        assert llm.timeout(s, name, "u_tester") == Settings.__dataclass_fields__[name].default


def test_ops_status_says_where_non_operators_go(tmp_path):
    from companion import ops
    for others in ("none", "openrouter"):
        s = s_with(tmp_path / others, llm_others=others, openrouter_key="k")
        db.init(s.db_path)
        line = next(x for x in ops.status(s) if x.startswith("llm_backend="))
        assert f"llm_others={others}" in line


# ------------------------------------------------------------------------------------------------- Opus P3-2 on #490: card model
def test_cards_on_openrouter_use_the_zdr_checked_haiku_with_no_fallbacks(tmp_path, fakes, sidecar):
    """ZDR was checked (19-Oct) for the 5.5 models only, not COMPANION_MODEL's haiku-4.5 default. A card routed to OpenRouter
    asks for claude-haiku-5.5 and forbids provider fallbacks; the operator's card on the sidecar keeps COMPANION_MODEL."""
    from companion.facts import Fact, FactsResult
    s = s_with(tmp_path, llm_others="openrouter", openrouter_key="k", model="anthropic/claude-haiku-4.5")
    db.init(s.db_path)
    w = Writer(s, httpx.Client(transport=httpx.MockTransport(fakes.handler)))
    facts = FactsResult((Fact("distance", "5.0 km"), Fact("pace", "5:40 /km")), None, "steady", False, "ok")
    w.write(facts, {}, user_id="u_tester")
    [body] = fakes.llm
    assert body["model"] == "anthropic/claude-haiku-5.5"
    assert body["provider"]["zdr"] is True and body["provider"]["data_collection"] == "deny"
    assert body["provider"]["allow_fallbacks"] is False
    assert w.card_model("u_ricki") == "anthropic/claude-haiku-4.5" and w.card_model("u_tester") == "anthropic/claude-haiku-5.5"
