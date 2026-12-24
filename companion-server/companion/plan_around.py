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
from typing import Collection, Iterable, Sequence

HARD_KINDS = frozenset({"hockey"})
KEY_TYPES = ("quality", "long")
RUN_WORD = {"quality": "hard", "long": "long"}


@dataclass(frozen=True)
class Other:
    """One session of another sport on a local day."""
    day: date
    kind: str                        # hockey | gym | swim | ...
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
    eased_from: str | None = None       # the hard or long run this day lost: no other day worked
    eased_why: tuple[Other, ...] = ()   # what was in the way of that one, on this day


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
    lost: dict[date, tuple[str, tuple[Other, ...]]] = field(default_factory=dict)
    keep: frozenset[str] = frozenset()                                # the sessions the runner put back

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
        for d, (t, why) in self.lost.items():      # its day may meanwhile hold the other one
            out[d] = replace(out[d], eased_from=t, eased_why=why)
        return out

    def dumps(self) -> str:
        return json.dumps({"plain": self.plain, "at": self.at, "moved": {t: asdict(p) for t, p in self.moved.items()},
                           "lost": [[d, t, [asdict(o) for o in why]] for d, (t, why) in self.lost.items()],
                           "keep": sorted(self.keep)}, default=date.isoformat)


def loads(text: str) -> Week:
    x = json.loads(text)
    day = lambda v: date.fromisoformat(v) if v else None                   # noqa: E731
    sport = lambda v: tuple(Other(**{**o, "day": day(o["day"])}) for o in v)   # noqa: E731
    return Week(plain=tuple((day(d), t) for d, t in x["plain"]), at={t: day(d) for t, d in x["at"].items()},
                moved={t: Placed(**{**p, "source_day": day(p["source_day"]), "why_day": day(p["why_day"]), "why": sport(p["why"]),
                                    "eased_why": sport(p["eased_why"])}) for t, p in x["moved"].items()},
                lost={day(d): (t, sport(why)) for d, t, why in x["lost"]}, keep=frozenset(x["keep"]))


def new_week(plain: Sequence[tuple[date, str]]) -> Week:
    """`plain`: one week's runs, (day, type), at most one quality and one long."""
    return Week(tuple(plain), {t: d for d, t in plain if t in KEY_TYPES})


def step(week: Week, others: Collection[Other], *, today: date, ran: Collection[date] = (), hard_done: Collection[date] = (),
         no_hard: Collection[date] = ()) -> Week:
    """The week, brought up to date. `ran`: days with a run; `hard_done`: days with a hard run that was not the long run;
    `no_hard`: days too close to a hard run already done, never a target. Calling it twice changes nothing."""
    home, monday = week.home, week.monday
    if today < monday:                            # nothing of it has been lived yet
        week = replace(new_week(week.plain), keep=week.keep)
    at = dict(week.at)
    days = [d for d, _t in week.plain]
    free = [t for t in home if t not in week.keep and at[t] is not None and at[t] >= today and at[t] not in ran]
    hit = {t: blockers(t, at[t], others) for t in free}
    if "quality" in free and (hit["quality"] or at["quality"] != home["quality"]) and any(monday <= h <= today for h in hard_done):
        # A hard run on a day of the runner's own choosing: the week needs no second one on a day it would be moved to. A
        # hard run still on its plain day is left alone, as in a week without other sports (the 48 h rule looks after it).
        week = replace(week, at={**at, "quality": None}, moved={t: p for t, p in week.moved.items() if t != "quality"})
        return step(week, others, today=today, ran=ran, hard_done=hard_done, no_hard=no_hard)
    if not any(hit.values()):
        return week
    today_open = today not in ran and not any(o.done and o.day == today for o in others)
    targets = [d for d in days if d > today or (d == today and today_open)]
    close_already = _neighbours(home.get("quality"), home.get("long"))
    best = None
    for combo in product(*([*dict.fromkeys([at[t], *targets]), None] for t in free)):
        new = {**at, **dict(zip(free, combo))}
        q, lo = new.get("quality"), new.get("long")
        if q is not None and q == lo:
            continue
        if _neighbours(q, lo) and not close_already and (q, lo) != (at.get("quality"), at.get("long")):
            continue
        if any(d is not None and (blockers(t, d, others) or (t == "quality" and d != at[t] and d in no_hard))
               for t, d in zip(free, combo)):
            continue
        gone = [abs((d - at[t]).days) for t, d in zip(free, combo) if d is not None and d != at[t]]
        cost = (sum(d is None for d in combo), len(gone), sum(gone), [d.toordinal() if d else 0 for d in combo])
        if best is None or cost < best[0]:
            best = (cost, new)
    new = best[1]                                 # always there: with every session dropped it fits
    moved, lost = dict(week.moved), dict(week.lost)
    for t in free:
        if new[t] == at[t]:
            continue
        moved.pop(t, None)
        if new[t] is None:
            lost[at[t]] = (t, hit[t])
        elif new[t] != home[t]:
            other = next((x for x in home if x != t), None)
            moved[t] = Placed(t, source_day=home[t], why_day=at[t], why=hit[t], room_for=None if hit[t] else other)
    return replace(week, at=new, moved=moved, lost=lost)


def put_back(week: Week, typ: str, *, today: date, ran: Collection[date] = ()) -> Week | None:
    """The undo: this session returns to its plain day and stays there. None when that is no longer possible: its plain day
    is over or already has its run, or the session itself has been run."""
    day, now = week.home.get(typ), week.at.get(typ)
    if day is None or day < today or day in ran or (now is not None and (now < today or now in ran)):
        return None
    at = {**week.at, typ: day}
    moved = {t: p for t, p in week.moved.items() if t != typ}
    lost = {d: v for d, v in week.lost.items() if v[0] != typ}
    for t, d in at.items():                       # the other one was there: it goes home too, or is made easy
        if t != typ and d == day:
            at[t] = week.home[t] if week.home[t] >= today and week.home[t] not in ran else None
            moved.pop(t, None)
    return replace(week, at=at, moved=moved, lost=lost, keep=week.keep | {typ})


_WORD = {"hockey": "hockey", "gym": "a hard gym session", "swim": "a hard swim", "football": "football"}


def _reason(day: date, why: Sequence[Other]) -> str:
    parts = []
    for o in why:
        word = "legs" if o.legs and not o.heavy else _WORD.get(o.kind, "a hard session")
        gap = (day - o.day).days
        parts.append({1: f"the day after {word}", -1: f"the day before {word}", 0: f"the same day as {word}"}.get(gap))
    parts = list(dict.fromkeys(p for p in parts if p))
    return f"{day:%A} is {' and '.join(parts)}." if parts else ""


def why_text(day: date, p: Placed) -> str:
    """Why this day is not the plain one: "Tuesday is the day after legs and the day before hockey." It names the sport, so
    it may only go where the runner allowed that; never into something a model reads without their consent."""
    out = []
    if p.source_day:
        out.append(_reason(p.why_day, p.why) if p.why else f"It makes room for the {RUN_WORD[p.room_for]} run.")
    if p.eased_from:
        out.append(f"No {RUN_WORD[p.eased_from]} run: {_reason(day, p.eased_why)}")
    return " ".join(out)
