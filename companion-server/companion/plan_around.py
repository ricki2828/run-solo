"""Placing the week's hard and long run around the runner's other sports (card b_14ebd6f3a6a1, answered 24-Dec-2026).

Pure logic, no I/O, no model. Nothing here runs unless the caller hands `default_week.build_week` other sports.

The rules, rules of thumb and not measured on anyone:
- Hockey, or anything the runner marked hard: no hard run the day before, that day or the day after; no long run the day
  before.
- Gym with legs: no hard or long run the next day. The same day is fine when the run comes first.
- Gym without legs, an easy swim, a walk: nothing changes.
- A blocked session swaps with another run of the same week. A swap never puts the hard and the long run on neighbouring
  days when they were not already. No swap that works: it becomes an easy run. The number of runs never changes.

The week is REMEMBERED (`Week`, stored by the caller): what the runner was shown is the starting point, and `step` changes
it only for something new, only towards today or later. So a session on a day that has passed, or that already had its run,
stays there, run or missed, and is never planned a second time; a record that arrives late cannot rewrite the past. The
plain week is remembered too: it does not change shape under the runner midweek. Before its Monday a week is placed afresh.
"""
from __future__ import annotations

import json
from dataclasses import asdict, dataclass, field, replace
from datetime import date, timedelta
from itertools import product
from typing import Collection, Iterable, Mapping, Sequence

HARD_KINDS = frozenset({"hockey", "football"})
KEY_TYPES = ("quality", "long")
RUN = "run"                              # a hard run the runner did, as the reason for a change
FORMAT = 1                               # of a stored week
RUN_WORD = {"quality": "hard", "long": "long"}


@dataclass(frozen=True)
class Other:
    """One session of another sport on a local day."""
    day: date
    kind: str                        # hockey | gym | swim | ... ; RUN only as a reason, never handed in
    hard: bool = False               # the runner marked it hard (hockey always counts as hard)
    legs: bool = False               # gym only
    planned: bool = False            # a fixed day
    done: bool = False               # it has happened

    @property
    def heavy(self) -> bool:
        return self.hard or self.kind in HARD_KINDS


@dataclass(frozen=True)
class Placed:
    type: str                           # easy | long | quality
    source_day: date | None = None      # the day this hard or long run has in the plain week, when it moved
    why_day: date | None = None         # the day it could not stay on ...
    why: tuple[Other, ...] = ()         # ... and what was in the way there
    room_for: str | None = None         # it moved only to make room for the other one ("quality" | "long")
    # the hard or long run this day lost, when no other day worked, each with what was in its way on this day
    eased: tuple[tuple[str, tuple[Other, ...]], ...] = ()

    @property
    def eased_from(self) -> str | None:
        return self.eased[0][0] if self.eased else None


def blockers(typ: str, day: date, others: Iterable[Other]) -> tuple[Other, ...]:
    """What keeps a run of this type off this day, in day order."""
    out = []
    for o in others:
        gap = (day - o.day).days             # 1: the run is the day after it
        heavy = o.heavy and ((typ == "quality" and abs(gap) <= 1) or (typ == "long" and gap == -1))
        legs = o.legs and ((typ in KEY_TYPES and gap == 1) or (typ in KEY_TYPES and gap == 0 and o.done))
        if heavy or legs:
            out.append(o)
    return tuple(sorted(out, key=lambda o: (o.day, o.kind, o.hard, o.legs, o.planned, o.done)))


def _neighbours(a: date | None, b: date | None) -> bool:
    return a is not None and b is not None and abs((a - b).days) == 1


@dataclass(frozen=True)
class Week:
    """One week as the runner was last shown it. `at`: the day of the hard and of the long run (None: made easy)."""
    plain: tuple[tuple[date, str], ...]
    at: dict[str, date | None]
    moved: dict[str, Placed] = field(default_factory=dict)            # why a session is not on its plain day
    lost: dict[str, tuple[date, tuple[Other, ...]]] = field(default_factory=dict)   # made easy: on which day, and why
    keep: frozenset[str] = frozenset()                                # the sessions the runner put back
    own: bool = False                                                 # the runner changed this week: it no longer follows the habit

    @property
    def monday(self) -> date:
        d = self.plain[0][0]
        return d - timedelta(days=d.weekday())

    @property
    def home(self) -> dict[str, date]:
        return {t: d for d, t in self.plain if t in KEY_TYPES}

    def days(self) -> dict[date, Placed]:
        """Every run day of the week, with what to run on it."""
        out = {d: Placed("easy") for d, _t in self.plain}
        for t, d in self.at.items():
            if d is not None:
                out[d] = self.moved.get(t) or Placed(t)
        for t, (d, why) in self.lost.items():      # its day may meanwhile hold the other one, or have lost both
            out[d] = replace(out[d], eased=(*out[d].eased, (t, why)))
        return out

    def dumps(self) -> str:
        return json.dumps({"v": FORMAT, "plain": self.plain, "at": self.at, "moved": {t: asdict(p) for t, p in self.moved.items()},
                           "lost": {t: [d, [asdict(o) for o in why]] for t, (d, why) in self.lost.items()},
                           "keep": sorted(self.keep), "own": self.own}, default=date.isoformat)


def loads(text: str) -> Week:
    """Raises ValueError, KeyError or TypeError on anything `dumps` of this version did not write."""
    x = json.loads(text)
    if x["v"] != FORMAT:
        raise ValueError("another format")
    day = lambda v: date.fromisoformat(v) if v else None                   # noqa: E731
    sport = lambda v: tuple(Other(**{**o, "day": day(o["day"])}) for o in v)   # noqa: E731
    return Week(plain=tuple((day(d), t) for d, t in x["plain"]), at={t: day(d) for t, d in x["at"].items()},
                moved={t: Placed(**{**p, "source_day": day(p["source_day"]), "why_day": day(p["why_day"]), "why": sport(p["why"]), "eased": ()}) for t, p in x["moved"].items()},
                lost={t: (day(d), sport(why)) for t, (d, why) in x["lost"].items()}, keep=frozenset(x["keep"]), own=x["own"])


def new_week(plain: Sequence[tuple[date, str]]) -> Week:
    """`plain`: one week's runs, (day, type), at most one quality and one long."""
    return Week(tuple(plain), {t: d for d, t in plain if t in KEY_TYPES})


def _spaced(week: Week, at: Mapping[str, date | None]) -> bool:
    """Not both on one day, and not on neighbouring days unless they are so in the plain week."""
    q, lo = at.get("quality"), at.get("long")
    if q is not None and q == lo:
        return False
    return not _neighbours(q, lo) or _neighbours(week.home.get("quality"), week.home.get("long"))


def _step(week: Week, others: Collection[Other], *, today: date, ran: Collection[date] = (), hard_done: Collection[date] = (),
         no_hard: Mapping[date, date] | None = None, late: bool = False) -> Week:
    home, monday, no_hard = week.home, week.monday, no_hard or {}
    at, moved, lost = dict(week.at), dict(week.moved), dict(week.lost)
    own = max((h for h in hard_done if monday <= h <= today), default=None)

    # nothing is in the way any more: back to its own day, if still to come. Both at once first: one alone may land beside the other
    back = [t for t, h in home.items()
            if (at[t] is None and t in lost or t in moved and at[t] is not None and at[t] >= today and at[t] not in ran)
            and (h > today or (h == today and not late)) and h not in ran and not blockers(t, h, others)
            and not (t == "quality" and (own or h in no_hard))]
    for group in ([back] if len(back) == 2 else []) + [[t] for t in back]:
        new = {**at, **{t: home[t] for t in group}}
        if _spaced(week, new):
            at = new
            for t in group:
                moved.pop(t, None)
                lost.pop(t, None)

    free = [t for t in home if t not in week.keep and at[t] is not None and at[t] >= today and at[t] not in ran]
    hit = {t: blockers(t, at[t], others) for t in free}
    if "quality" in free and own and (hit["quality"] or at["quality"] != home["quality"]):
        # A hard run on a day of the runner's own choosing: the week needs no second one on a day it would be moved to. A
        # hard run still on its plain day is left alone, as in a week without other sports (the 48 h rule looks after it).
        lost["quality"] = (at["quality"], (Other(own, RUN, done=True),))
        moved.pop("quality", None)
        at["quality"] = None
        free.remove("quality")
    elif "quality" in free and at["quality"] != home["quality"] and at["quality"] in no_hard:
        hit["quality"] += (Other(no_hard[at["quality"]], RUN, done=True),)
    if not any(hit[t] for t in free):
        return replace(week, at=at, moved=moved, lost=lost)

    today_open = not late and today not in ran and not any(o.done and o.day == today for o in others)
    targets = [d for d, _t in week.plain if d > today or (d == today and today_open)]
    best = None
    for combo in product(*([*dict.fromkeys([at[t], *targets]), None] for t in free)):
        new = {**at, **dict(zip(free, combo))}
        if not _spaced(week, new) and new != at:
            continue
        if any(d is not None and (blockers(t, d, others) or (t == "quality" and d in no_hard and not d == at[t] == home[t]))
               for t, d in zip(free, combo)):
            continue
        gone = [abs((d - at[t]).days) for t, d in zip(free, combo) if d is not None and d != at[t]]
        cost = (sum(d is None for d in combo), len(gone), sum(gone), [d.toordinal() if d else 0 for d in combo])
        if best is None or cost < best[0]:
            best = (cost, new)
    new = best[1]                                 # always there: with every session dropped it fits
    for t in free:
        if new[t] == at[t]:
            continue
        moved.pop(t, None)
        if new[t] is None:
            lost[t] = (at[t], hit[t])
        elif new[t] != home[t]:
            other = next((x for x in home if x != t), None)
            moved[t] = Placed(t, source_day=home[t], why_day=at[t], why=hit[t], room_for=None if hit[t] else other)
    return replace(week, at=new, moved=moved, lost=lost)


def step(week: Week, others: Collection[Other], *, today: date, ran: Collection[date] = (), hard_done: Collection[date] = (),
         no_hard: Mapping[date, date] | None = None, late: bool = False) -> Week:
    """The week, brought up to date. `ran`: days with a run; `hard_done`: days with a hard run that was not the long run;
    `no_hard`: days too close to a hard run already done -> the day of that run; `late`: too late today to move a run to
    today. Calling it twice changes nothing."""
    for _ in range(4):                            # moving one session can free the day of the other
        new = _step(week, others, today=today, ran=ran, hard_done=hard_done, no_hard=no_hard, late=late)
        if new == week:
            break
        week = new
    return week


def put_back(week: Week, typ: str, *, today: date, ran: Collection[date] = ()) -> Week | None:
    """The undo: this session returns to its plain day and stays there. None when that is no longer possible: its plain day
    is over or already has its run, or the session itself has been run."""
    open_ = lambda d: d is not None and d >= today and d not in ran         # noqa: E731
    day, now = week.home.get(typ), week.at.get(typ)
    if not open_(day) or (now is not None and not open_(now)):
        return None
    at = {**week.at, typ: day}
    moved = {t: p for t, p in week.moved.items() if t != typ}
    lost = {t: v for t, v in week.lost.items() if t != typ}
    for t, d in week.at.items():                  # the other one, when it is now too near: home as well, or made easy
        if t != typ and open_(d) and not _spaced(week, at):
            moved.pop(t, None)
            at[t] = week.home[t] if open_(week.home[t]) else None
            if at[t] is None:
                lost[t] = (d, ())
    return replace(week, at=at, moved=moved, lost=lost, keep=week.keep | {typ})


def runner_change(week: Week, frm: date, to: date | None, typ: str) -> Week | None:
    """The runner's own change to the session on `frm`, shown to them as `typ`: to another day, or (`to` None) an easy run. The
    week as shown, with that change, becomes the plain week. None when the week cannot hold it: no session that day, a day
    outside the week, or the day of the other key session."""
    days = {d: p.type for d, p in week.days().items()}
    if frm not in days or (to is not None and (monday_of(to) != week.monday or (to != frm and days.get(to) in KEY_TYPES))):
        return None
    del days[frm]
    days[to or frm] = typ if to is not None else "easy"
    new = new_week(sorted(days.items()))
    keep = (week.keep | {typ}) & set(new.at)
    return replace(new, lost={t: v for t, v in week.lost.items() if v[0] in days and t not in new.at}, keep=keep, own=True)


def without_sports(week: Week) -> Week | None:
    """What is left of a stored week when its sports must be forgotten: the runner's own choices, no reason. None: nothing."""
    return replace(new_week(week.plain), keep=week.keep, own=week.own) if week.own or week.keep else None


def monday_of(d: date) -> date:
    return d - timedelta(days=d.weekday())


_WORD = {"hockey": "hockey", "gym": "a hard gym session", "swim": "a hard swim", "football": "football"}


def _reason(day: date, why: Sequence[Other]) -> str:
    parts = []
    run = next((o.day for o in why if o.kind == RUN), None)
    for o in why:
        if o.kind == RUN:
            continue
        word = "legs" if o.legs and not o.heavy else _WORD.get(o.kind, "a hard session")
        gap = (day - o.day).days
        parts.append({1: f"the day after {word}", -1: f"the day before {word}", 0: f"the same day as {word}"}.get(gap))
    parts = list(dict.fromkeys(p for p in parts if p))
    out = [f"{day:%A} is {' and '.join(parts)}."] if parts else []
    if run:
        out.append(f"You did a hard run on {run:%A}.")
    return " ".join(out)


def why_text(day: date, p: Placed) -> str:
    """Why this day is not the plain one: "Tuesday is the day after legs and the day before hockey." It names the sport, so
    it may only go where the runner allowed that; never into something a model reads without their consent."""
    out = []
    if p.source_day:
        out.append(_reason(p.why_day, p.why) if p.why else f"It makes room for the {RUN_WORD[p.room_for]} run.")
    for typ, why in p.eased:
        out.append(f"No {RUN_WORD[typ]} run. {_reason(day, why) or 'There is no other day for it this week.'}")
    return " ".join(out)
