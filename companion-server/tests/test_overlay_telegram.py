"""Fitness overlay: the Telegram `habits` slot (B4). Yesterday's food, sleep and drinks at max(07:30, quiet end), each tap
saved on its own, the third tap collapsing the card and, when today's morning question is wanted, becoming that card."""
from datetime import datetime, timedelta, timezone
from zoneinfo import ZoneInfo

import httpx
import pytest
from fastapi.testclient import TestClient

from companion import checkin_copy as cc
from companion import checkins as ci
from companion import db
from companion.app import create_app
from companion.channels import TelegramChannel, checkin_data
from companion.service import RunIn
from companion.timeutil import iso
from conftest import OWNER, auth, enrol, make_settings, tg_callback

ROME = ZoneInfo("Europe/Rome")
_upd = iter(range(990000, 1090000))


def at(y, mo, d, h=0, mi=0) -> datetime:
    return datetime(y, mo, d, h, mi, tzinfo=ROME).astimezone(timezone.utc)


class Env:
    def __init__(self, c, fakes, token):
        self.c, self.fakes, self.token, self.svc = c, fakes, token, c.app.state.svc
        self.path = self.svc.s.db_path
        with db.ro(self.path) as con:
            self.uid = con.execute("SELECT id FROM users").fetchone()["id"]
        self.base = len(fakes.tg)

    def q(self, sql, *args):
        with db.ro(self.path) as con:
            return [dict(r) for r in con.execute(sql, args)]

    def run(self, run_id, start, plan_next=None):
        off = int(start.astimezone(ROME).utcoffset().total_seconds() // 60)
        p = dict(run_id=run_id, type="easy", start_utc=start, utc_offset_min=off, zone_id="Europe/Rome", duration_s=2400,
                 distance_m=7000, pace_s_per_km=342.0, true_pace_s_per_km=338.0, verdict="holding", zone_min={})
        if plan_next:
            p.update(plan_week=3, plan_weeks=4, plan_next=plan_next)
        return self.svc.ingest_run(self.uid, RunIn(**p), now=start + timedelta(hours=8))

    def seed(self, next_day="2026-10-15"):
        for i, d in enumerate((1, 3, 6, 8, 10)):
            self.run(f"s{i}", at(2026, 10, d, 7, 0))
        self.run("last", at(2026, 10, 13, 7, 0), plan_next={"type": "quality", "day": next_day, "week": 3, "distance_m": 6000})

    def step(self, now):
        n = self.svc.plan_habits(now)
        self.svc.run_outbox(now)
        return n

    def sends(self):
        return [b for m, b in self.fakes.tg[self.base:] if m == "sendMessage"]

    def slot(self, name="habits"):
        return self.q("SELECT * FROM checkin_slots WHERE slot=? ORDER BY claimed_at DESC", name)[0]

    def tap(self, code, now, slot=None, ref=OWNER):
        s = slot or self.slot()
        inb = TelegramChannel.parse(tg_callback(next(_upd), checkin_data(s["card_id"], code), ref=ref, mid=int(s["message_id"])))
        before = len(self.fakes.tg)
        self.svc.handle_inbound(inb, now=now)
        return self.fakes.tg[before:]

    def habits(self):
        return {(r["day"], r["row"]): (r["value"], r["source"]) for r in self.q("SELECT * FROM daily_habits")}


def edited(calls):
    return [b["text"] for m, b in calls if m == "editMessageText"]


@pytest.fixture
def env(tmp_path, fakes):
    s = make_settings(tmp_path, overlay=True, overlay_allowlist=frozenset({"T1"}))
    app = create_app(s, httpx.Client(transport=httpx.MockTransport(fakes.handler)), run_worker=False)
    with TestClient(app) as c:
        t = enrol(c)
        assert c.put("/v1/me/consent", json={"consent_version": 2}, headers=auth(t)).status_code == 200
        e = Env(c, fakes, t)
        e.seed()
        assert c.put("/v1/overlay", headers=auth(t)).status_code == 200
        assert e.q("SELECT zone_id FROM users")[0]["zone_id"] == "Europe/Rome"
        e.base = len(fakes.tg)
        yield e


def test_callback_data_fits_telegram_and_every_code_maps_to_the_habits_slot():
    for code in ("h.fy", "h.fn", "h.sy", "h.sn", "h.a0", "h.a1", "h.a2", "h.ed"):
        assert ci.SLOT_OF_KIND[ci.CODES[code][0]] == "habits"
        assert len(checkin_data("a" * 32, code)) <= 64
    assert len(checkin_data("a" * 32, "h.a2")) == 41   # the review said 42; it is 41, under the 64-byte cap either way


def test_habits_go_at_0730_for_yesterday_once_with_a_neutral_stored_card(env):
    assert env.step(at(2026, 10, 15, 7, 29)) == 0
    assert env.step(at(2026, 10, 15, 7, 30)) == 1
    [msg] = env.sends()
    assert msg["text"].startswith("Yesterday, Wed 14\nAte well: ?\nSlept well: ?\nDrinks: ?")
    codes = [b["callback_data"].rsplit(":", 1)[1] for row in msg["reply_markup"]["inline_keyboard"] for b in row]
    assert codes == ["h.fy", "h.fn", "h.sy", "h.sn", "h.a0", "h.a1", "h.a2"]
    assert env.slot()["local_date"] == "2026-10-14" and env.slot()["state"] == "sent"
    card = env.q("SELECT * FROM cards WHERE kind='ci_habits'")[0]
    assert (card["headline"], card["body"]) == (cc.HABITS_STORED_HEAD, cc.HABITS_STORED_BODY)
    assert env.step(at(2026, 10, 15, 7, 45)) == 0 and len(env.sends()) == 1   # at most once
    assert env.q("SELECT COUNT(*) n FROM question_cap")[0]["n"] == 0          # the habits message claims no question


def test_quiet_hours_move_it_to_quiet_end(env):
    assert env.c.put("/v1/me/settings", json={"quiet_start_min": 22 * 60, "quiet_end_min": 8 * 60},
                     headers=auth(env.token)).status_code == 200
    assert env.step(at(2026, 10, 15, 7, 45)) == 0
    assert env.step(at(2026, 10, 15, 8, 0)) == 1


def test_not_sent_when_the_day_is_already_logged_in_the_app(env):
    with db.tx(env.path) as c:
        for row, v in (("food", "yes"), ("sleep", "no"), ("alcohol", "none")):
            c.execute("INSERT INTO daily_habits VALUES (?,?,?,?,?, 'run', NULL, 1)", (env.uid, "2026-10-14", row, v, iso(at(2026, 10, 15, 7))))
    assert env.step(at(2026, 10, 15, 7, 30)) == 0 and env.sends() == []


def test_not_sent_with_the_overlay_off_or_flag_off(env):
    assert env.c.delete("/v1/overlay", headers=auth(env.token)).status_code == 200
    assert env.step(at(2026, 10, 15, 7, 30)) == 0
    assert env.c.put("/v1/overlay", headers=auth(env.token)).status_code == 200
    object.__setattr__(env.svc.s, "overlay", False)
    assert env.step(at(2026, 10, 15, 7, 31)) == 0 and env.sends() == []


def test_each_tap_saves_its_row_and_the_third_hands_off_to_the_today_card(env):
    env.step(at(2026, 10, 15, 7, 30))
    s = env.slot()
    t1 = at(2026, 10, 15, 7, 31)
    assert edited(env.tap("h.fy", t1))[0].startswith("Yesterday, Wed 14\nAte well: Yes\nSlept well: ?")
    assert env.habits() == {("2026-10-14", "food"): ("yes", "telegram")}
    assert env.q("SELECT edited_at FROM daily_habits")[0]["edited_at"] == iso(t1)   # server time
    env.tap("h.sn", t1)
    assert len(env.habits()) == 2                       # two taps and walking away still saves two
    out = edited(env.tap("h.a1", t1))
    assert out[-1].startswith("Today: Quality session, 6 km")
    today = env.slot("today")
    assert today["message_id"] == s["message_id"] and today["state"] == "sent" and today["card_id"] != s["card_id"]
    assert env.slot("habits")["state"] == "consumed"
    assert [r["slot"] for r in env.q("SELECT slot FROM question_cap")] == ["today"]
    # the today card's own buttons work on the same message, and an old habits button has moved on
    assert edited(env.tap("t.go", t1, slot=today))[0].startswith("Go well")
    stale = env.tap("h.fn", t1, slot=s)
    assert any(m == "answerCallbackQuery" and b.get("text") == "That one has moved on." for m, b in stale)
    # the later morning send skips: the today slot exists
    env.svc.plan_checkins(at(2026, 10, 15, 6, 45) + timedelta(days=0))
    env.svc.run_outbox(at(2026, 10, 15, 7, 32))
    assert len(env.sends()) == 1


def test_without_a_session_today_the_third_tap_collapses_with_edit(tmp_path, fakes):
    s = make_settings(tmp_path, overlay=True, overlay_allowlist=frozenset({"T1"}))
    app = create_app(s, httpx.Client(transport=httpx.MockTransport(fakes.handler)), run_worker=False)
    with TestClient(app) as c:
        t = enrol(c)
        c.put("/v1/me/consent", json={"consent_version": 2}, headers=auth(t))
        e = Env(c, fakes, t)
        e.seed(next_day="2026-10-17")
        c.put("/v1/overlay", headers=auth(t))
        e.base = len(fakes.tg)
        e.step(at(2026, 10, 15, 7, 30))
        now = at(2026, 10, 15, 7, 31)
        e.tap("h.fn", now)
        e.tap("h.sy", now)
        assert edited(e.tap("h.a0", now))[-1] == "Yesterday logged.\nToday: rest."
        assert e.q("SELECT COUNT(*) n FROM checkin_slots WHERE slot='today'")[0]["n"] == 0
        reopened = edited(e.tap("h.ed", now))[-1]
        assert reopened.startswith("Yesterday, Wed 14\nAte well: No\nSlept well: Yes\nDrinks: None")
        assert edited(e.tap("h.a2", now))[-1] == "Yesterday logged.\nToday: rest."
        assert e.habits()[("2026-10-14", "alcohol")] == ("lot", "telegram")


def test_a_tap_with_the_overlay_switched_off_writes_nothing(env):
    env.step(at(2026, 10, 15, 7, 30))
    env.c.delete("/v1/overlay", headers=auth(env.token))
    calls = env.tap("h.fy", at(2026, 10, 15, 7, 31))
    assert any(m == "answerCallbackQuery" and b.get("text") == "That one has moved on." for m, b in calls)
    assert env.habits() == {}


def test_a_tap_from_another_chat_is_refused(env):
    env.step(at(2026, 10, 15, 7, 30))
    calls = env.tap("h.fy", at(2026, 10, 15, 7, 31), ref="999888777")
    assert env.habits() == {} and not edited(calls)


def test_a_tap_two_days_later_still_counts_and_three_is_too_late(env):
    env.step(at(2026, 10, 15, 7, 30))
    env.tap("h.fy", at(2026, 10, 16, 9, 0))
    assert ("2026-10-14", "food") in env.habits()
    env.tap("h.sy", at(2026, 10, 17, 9, 0))      # TAP_DAYS_AFTER=2: the 14th's buttons close after the 16th (the app can still edit M-3)
    assert ("2026-10-14", "sleep") not in env.habits()


def test_a_telegram_tap_loses_to_a_newer_app_edit(env):
    env.step(at(2026, 10, 15, 7, 30))
    with db.tx(env.path) as c:
        c.execute("INSERT INTO daily_habits VALUES (?,?,?,?,?, 'run', 'op-x', 1)", (env.uid, "2026-10-14", "food", "no", iso(at(2026, 10, 15, 7, 40))))
    env.tap("h.fy", at(2026, 10, 15, 7, 35))
    assert env.habits()[("2026-10-14", "food")] == ("no", "run")


def test_the_habits_message_does_not_count_towards_the_day_cap(env):
    env.step(at(2026, 10, 15, 7, 30))
    with db.ro(env.path) as c:
        user = dict(c.execute("SELECT * FROM users").fetchone())
        assert env.svc._nonrun_today(c, user, at(2026, 10, 15, 7, 31)) == 0


def test_habits_need_no_check_in_consent_and_then_never_hand_off(tmp_path, fakes):
    """The habits slot has no check-in gate (B4); without check-in consent the today card is never wanted, so no handoff."""
    s = make_settings(tmp_path, overlay=True, overlay_allowlist=frozenset({"T1"}))
    app = create_app(s, httpx.Client(transport=httpx.MockTransport(fakes.handler)), run_worker=False)
    with TestClient(app) as c:
        t = enrol(c)
        e = Env(c, fakes, t)
        e.seed()
        c.put("/v1/overlay", headers=auth(t))
        e.base = len(fakes.tg)
        assert e.q("SELECT checkin_consent FROM users")[0]["checkin_consent"] is None
        assert e.step(at(2026, 10, 15, 7, 30)) == 1
        now = at(2026, 10, 15, 7, 31)
        for code in ("h.fy", "h.sy", "h.a0"):
            e.tap(code, now)
        assert len(e.habits()) == 3
        assert e.q("SELECT COUNT(*) n FROM checkin_slots WHERE slot='today'")[0]["n"] == 0
        assert e.q("SELECT COUNT(*) n FROM question_cap")[0]["n"] == 0


def test_a_skip_tap_after_the_handoff_is_applied_on_the_new_card(env):
    """Round 2 (1): the handoff makes a new ci_today card; today's slot points at it, so the morning buttons are live."""
    env.step(at(2026, 10, 15, 7, 30))
    now = at(2026, 10, 15, 7, 31)
    for code in ("h.fy", "h.sy", "h.a0"):
        env.tap(code, now)
    today = env.slot("today")
    card = env.q("SELECT kind, run_id FROM cards WHERE card_id=?", today["card_id"])[0]
    assert card == {"kind": "ci_today", "run_id": "ci:today:2026-10-15"} and today["is_photo"] == 0
    assert edited(env.tap("t.skip", now, slot=today))[0].startswith("No problem\nWhat's up?")
    assert env.q("SELECT value FROM checkin_answers WHERE kind='today' AND local_date='2026-10-15'") == [{"value": "skip"}]


def test_a_cleared_row_counts_as_unanswered_for_the_planner_and_the_collapse(env):
    """Round 2 (3): 'cleared' is unanswered."""
    with db.tx(env.path) as c:
        for row, v in (("food", "yes"), ("sleep", "no"), ("alcohol", "cleared")):
            c.execute("INSERT INTO daily_habits VALUES (?,?,?,?,?, 'run', NULL, 1)", (env.uid, "2026-10-14", row, v, iso(at(2026, 10, 15, 7))))
    assert env.step(at(2026, 10, 15, 7, 30)) == 1          # the cleared row is missing, so the message goes
    assert env.sends()[0]["text"].startswith("Yesterday, Wed 14\nAte well: Yes\nSlept well: No\nDrinks: ?")
