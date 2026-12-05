"""Open mode, PR1 (eng-review 5-Dec B1, B2): on the claude-cli backend only operators may ever reach the sidecar.

The sidecar runs `claude -p` on Ricki's own Max plan (personal use only). With COMPANION_COACH_OPEN=1 any consented runner
passes the coach gate, so before this guard a tester's typed text went to Max. Two layers now: the coach gate says
`backend_scope` for a non-operator, and `llm.post` itself refuses (before connecting) any call without an operator uid.
A red flag from a runner the new gate reason refuses still gets the fixed safety reply, the flag and the alert.
"""
from __future__ import annotations

import dataclasses

import httpx
import pytest

from companion import db, llm
from companion.coach import redflag, screen
from companion.writer import Writer

from conftest import OWNER, auth, make_settings
from test_coach_chat import OTHER, rows, run_worker, say, uid_of
from test_coach_open import T0, client, consent, start


@pytest.fixture
def sidecar(monkeypatch):
    """Every attempt to open the sidecar socket is recorded, then fails as a dead socket would."""
    attempts: list[str] = []

    def spy(sock):
        attempts.append(sock)
        raise httpx.ConnectError("spy: no sidecar in tests")
    llm.reset()
    monkeypatch.setattr(llm, "_client", spy)
    yield attempts
    llm.reset()


def cli(tmp_path, fakes, **over):
    return client(tmp_path, fakes, llm_backend="claude-cli", llm_socket=str(tmp_path / "llm.sock"), openrouter_key=None, **over)


def body() -> dict:
    return {"model": "anthropic/claude-haiku-5.5", "messages": [{"role": "user", "content": "hi"}]}


# ------------------------------------------------------------------------------------------------- the end-to-end guarantee
def test_a_testers_text_in_open_mode_never_reaches_the_sidecar(tmp_path, fakes, sidecar):
    tc, app = cli(tmp_path, fakes, coach_operators=frozenset({"u_someone_else"}))
    with tc as c:
        start(c, app)
        consent(c, 3)
        uid = uid_of(c)
        say(c, "how should I pace my tempo run tomorrow?", now=T0)
        run_worker(c)
        assert sidecar == [], "a non-operator's text reached Ricki's Max sidecar"
        assert c.svc.coach.gate_for(uid) == "backend_scope"
        assert rows(c, "SELECT COUNT(*) n FROM coach_jobs")[0]["n"] == 0
        from companion.service import COACH_NOT_OPEN
        assert fakes.tg_texts()[-1] == COACH_NOT_OPEN
        assert c.get("/v1/me", headers=auth(c.token)).json()["profile"]["coach_available"] is False


def test_an_allowlisted_tester_who_is_not_an_operator_is_refused_too(tmp_path, fakes, sidecar):
    tc, app = cli(tmp_path, fakes, coach_open=False, coach_allowlist=frozenset({f"telegram:{OWNER}"}),
                  coach_operators=frozenset())
    with tc as c:
        start(c, app)
        consent(c, 3)
        say(c, "hello coach", now=T0)
        run_worker(c)
        assert sidecar == []
        assert c.svc.coach.gate_for(uid_of(c)) == "backend_scope"


def test_an_operator_still_reaches_the_sidecar(tmp_path, fakes, sidecar):
    tc, app = cli(tmp_path, fakes)
    with tc as c:
        start(c, app)
        consent(c, 3)
        uid = uid_of(c)
        c.svc.s = dataclasses.replace(c.svc.s, coach_operators=frozenset({uid}))
        c.svc.coach.s = c.svc.s
        assert c.svc.coach.gate_for(uid) is None
        say(c, "hello coach", now=T0)
        run_worker(c)
        assert sidecar, "the operator's message should have gone to the sidecar"


# ------------------------------------------------------------------------------------------------- B2: safety still answers
def test_a_red_flag_from_a_refused_runner_still_gets_the_safety_reply_flag_and_alert(tmp_path, fakes, sidecar):
    tc, app = cli(tmp_path, fakes, coach_operators=frozenset())
    with tc as c:
        start(c, app)
        consent(c, 3)
        uid = uid_of(c)
        say(c, "I've got chest pain and feel dizzy", now=T0)
        run_worker(c)
        assert sidecar == []
        assert fakes.tg_texts()[-1] == redflag.template(redflag.URGENT, "Pacific/Auckland")
        assert rows(c, "SELECT kind, state FROM health_flags WHERE user_id=?", uid) == [{"kind": redflag.URGENT, "state": "active"}]
        assert rows(c, "SELECT COUNT(*) n FROM alerts WHERE key LIKE 'coach-flag:%'")[0]["n"] == 1


def test_a_runner_below_coach_consent_keeps_the_ordinary_reply(tmp_path, fakes, sidecar):
    tc, app = cli(tmp_path, fakes, coach_operators=frozenset())
    with tc as c:
        start(c, app)
        consent(c, 2)
        say(c, "how was my run?", now=T0)
        assert c.svc.coach.gate_for(uid_of(c)) == "consent"
        assert fakes.tg_texts()[-1].startswith("I only send run recaps")
        assert sidecar == []


# ------------------------------------------------------------------------------------------------- the choke point
def test_llm_post_refuses_a_non_operator_or_no_uid_before_connecting(tmp_path, sidecar):
    s = make_settings(tmp_path, llm_backend="claude-cli", llm_socket=str(tmp_path / "x.sock"), coach_operators=frozenset({"u_ricki"}))
    for uid in (None, "", "u_tester"):
        with pytest.raises(llm.Refused):
            llm.post(s, httpx.Client(), body(), 5, "t", uid=uid)
    assert sidecar == []
    with pytest.raises(llm.Unavailable):
        llm.post(s, httpx.Client(), body(), 5, "t", uid="u_ricki")   # an operator connects (the spy then fails it)
    assert len(sidecar) == 1


def test_llm_post_needs_the_uid_keyword(tmp_path):
    s = make_settings(tmp_path)
    with pytest.raises(TypeError):
        llm.post(s, httpx.Client(), body(), 5, "t")   # no silent default: every call site must say who it is for


def test_a_refusal_is_its_own_outcome_and_never_counts_as_an_outage(tmp_path, sidecar):
    from companion.coach import llmhealth
    s = make_settings(tmp_path, llm_backend="claude-cli", llm_socket=str(tmp_path / "x.sock"), coach_operators=frozenset())
    assert screen.call(s, httpx.Client(), body(), 5, uid="u_tester") == (None, llm.BACKEND_SCOPE)
    assert llmhealth.classify(llm.BACKEND_SCOPE) is None
    assert sidecar == []


def test_the_card_writer_on_claude_cli_is_operators_only(tmp_path):
    s = make_settings(tmp_path, llm_backend="claude-cli", llm_socket=str(tmp_path / "x.sock"), openrouter_key=None,
                      coach_allowlist=frozenset({"u_tester"}), coach_operators=frozenset({"u_ricki"}))
    db.init(s.db_path)
    w = Writer(s, httpx.Client())
    assert w._blocked("u_tester") == "backend_scope" and w._blocked(None) == "backend_scope"
    assert w._blocked("u_ricki") is None


def test_openrouter_is_unchanged_for_everyone(tmp_path, fakes, sidecar):
    tc, app = client(tmp_path, fakes, coach_operators=frozenset())
    with tc as c:
        start(c, app)
        consent(c, 3)
        assert c.svc.coach.gate_for(uid_of(c)) is None
        assert c.get("/v1/me", headers=auth(c.token)).json()["profile"]["coach_available"] is True
    assert sidecar == []


# ------------------------------------------------------------------------------------------------- Opus gate on #489 (5-Dec)
def test_a_memory_override_tester_with_operators_unset_never_reaches_the_sidecar(tmp_path, sidecar):
    """P1: is_operator falls back to COACH_MEMORY_OVERRIDE when COMPANION_COACH_OPERATORS is unset. That fallback is for cap
    exemptions only; the claude-cli scope reads the explicit operator list and nothing else."""
    s = make_settings(tmp_path, llm_backend="claude-cli", llm_socket=str(tmp_path / "x.sock"),
                      coach_operators=None, coach_memory_override=frozenset({"u_tester"}))
    assert s.is_operator("u_tester")   # the cap exemption keeps its old meaning
    with pytest.raises(llm.Refused):
        llm.post(s, httpx.Client(), body(), 5, "t", uid="u_tester")
    assert sidecar == [], "a memory-override runner reached the sidecar with COMPANION_COACH_OPERATORS unset"
    assert not llm.cli_allowed(s, "u_tester")
    w = Writer(s, httpx.Client())
    db.init(s.db_path)
    assert w._blocked("u_tester") == "backend_scope"


def test_an_ops_paused_non_operator_keeps_ops_paused_and_silent_chip_taps(tmp_path, fakes, sidecar):
    """P3-1: backend_scope sits below ops_paused, so an ops-paused runner keeps the ops-paused behaviour (silent chip taps)."""
    from companion.channels import TelegramChannel, chip_data
    from datetime import timedelta
    tc, app = cli(tmp_path, fakes, coach_operators=frozenset())
    with tc as c:
        start(c, app)
        consent(c, 3)
        uid = uid_of(c)
        with db.tx(c.svc.s.db_path) as con:
            con.execute("UPDATE users SET ops_paused=1")
        assert c.svc.coach.gate_for(uid) == "ops_paused"
        upd = {"update_id": 777019, "callback_query": {"id": "cb19", "from": {"id": int(OWNER)}, "data": chip_data(1, "Hello"),
                                                       "message": {"message_id": 5, "chat": {"id": int(OWNER), "type": "private"}}}}
        c.svc.handle_inbound(TelegramChannel.parse(upd), now=T0 + timedelta(minutes=1))
        toasts = [b.get("text") for m, b in fakes.tg if m == "answerCallbackQuery"]
        assert toasts and all(not t for t in toasts)
        assert sidecar == []
