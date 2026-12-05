"""Open mode, PR3a2 (t88 5-Dec, from the copy trace ~/ai/state/run-supreme-ai-coach/open-mode/copy-trace.md):

1. Every OpenRouter call is pinned to the two hosts the consent copy names ("Google Cloud or Amazon Web Services"):
   provider.only = [google-vertex, amazon-bedrock], zdr, data_collection deny, allow_fallbacks false. Set in llm.post, the
   one choke point, so it is true by construction for chat, briefing, screen, memory, research and cards.
2. Web search is OFF for OpenRouter runners until Ricki signs a search sentence: OpenRouter's ZDR does not cover the web
   plugin (https://openrouter.ai/docs/guides/features/zdr). COMPANION_COACH_WEB_SEARCH turns it on (default off).
"""
from __future__ import annotations

import json
import pathlib
from types import SimpleNamespace

import httpx

from companion import llm
from companion.coach import ext
import dataclasses

from companion.config import Settings, default_coach_dir
from companion.writer import Writer

from conftest import coach_text
from test_coach_chat import run_worker, say, uid_of
from test_coach_open import T0, start
from test_open_mode_routing import routed, s_with

PIN = {"only": ["google-vertex", "amazon-bedrock"], "zdr": True, "data_collection": "deny", "allow_fallbacks": False}


def pinned(body: dict) -> bool:
    p = body.get("provider") or {}
    return all(p.get(k) == v for k, v in PIN.items())


def test_llm_post_pins_every_openrouter_body_to_the_named_hosts(tmp_path):
    sent = []
    http = httpx.Client(transport=httpx.MockTransport(lambda r: sent.append(json.loads(r.content)) or httpx.Response(200, json={})))
    s = s_with(tmp_path, llm_others="openrouter", openrouter_key="k")
    for body in ({"model": "m"}, {"model": "m", "provider": {"allow_fallbacks": True, "zdr": False, "only": ["anthropic"]}}):
        llm.post(s, http, body, 5.0, "t", uid="u_tester")
    assert len(sent) == 2 and all(pinned(b) for b in sent), sent
    assert llm.ZDR_HOSTS == ("google-vertex", "amazon-bedrock")


def test_a_testers_chat_and_screen_calls_carry_the_pin(tmp_path, fakes):
    tc, app = routed(tmp_path, fakes)
    with tc as c:
        start(c, app)
        c.put("/v1/me/consent", json={"consent_version": 3}, headers={"Authorization": f"Bearer {c.token}"})
        fakes.coach_queue = [coach_text("Keep it smooth and steady today.")]
        say(c, "how do I pace my tempo?", now=T0)
        run_worker(c)
        bodies = fakes.coach_calls + fakes.screen_calls
        assert bodies and all(pinned(b) for b in bodies), [b.get("provider") for b in bodies]


def test_a_testers_card_carries_the_pin(tmp_path, fakes):
    from companion import db
    from companion.facts import Fact, FactsResult
    s = s_with(tmp_path, llm_others="openrouter", openrouter_key="k")
    db.init(s.db_path)
    w = Writer(s, httpx.Client(transport=httpx.MockTransport(fakes.handler)))
    w.write(FactsResult((Fact("distance", "5.0 km"), Fact("pace", "5:40 /km")), None, "steady", False, "ok"), {}, user_id="u_tester")
    assert fakes.llm and all(pinned(b) for b in fakes.llm)


def test_only_llm_post_talks_to_openrouter():
    """Structural: no other module builds an OpenRouter URL, so nothing can bypass the pin."""
    root = pathlib.Path(llm.__file__).parent
    hits = [str(p.relative_to(root)) for p in root.rglob("*.py")
            if p.name != "llm.py" and "openrouter_url" in p.read_text() and "config.py" not in str(p)]
    assert hits == []


# ------------------------------------------------------------------------------------------------- web search off
def test_from_env_leaves_web_search_off_unless_asked():
    base = {"COMPANION_PEPPER": "x" * 20}
    assert Settings.from_env(base).coach_web_search is False
    assert Settings.from_env({**base, "COMPANION_COACH_WEB_SEARCH": "1"}).coach_web_search is True


def test_an_openrouter_runner_gets_no_web_tool_while_search_is_off(tmp_path, fakes):
    tc, app = routed(tmp_path, fakes)
    with tc as c:
        start(c, app)
        uid = uid_of(c)
        chat = c.svc.coach
        assert chat.prompt is not None
        names = lambda: [t["function"]["name"] for t in chat.request_body([], False, uid)["tools"]]
        assert "web_search" not in names()
        reg = ext.load_registry(default_coach_dir(), frozenset())
        ctx = ext.ToolContext(SimpleNamespace(s=c.svc.s, http=httpx.Client(transport=httpx.MockTransport(fakes.handler))), uid, T0, 7)
        try:
            reg.call("web_search", {"query": "do carbon plate shoes help half marathoners", "topic": "gear"}, ctx)
            raise AssertionError("web_search ran with search off")
        except ValueError as e:
            assert "not available" in str(e)
        chat.s = dataclasses.replace(c.svc.s, coach_web_search=True)
        assert "web_search" in names()
