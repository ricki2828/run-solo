"""Placing the week's hard and long run around the runner's other sports (card b_14ebd6f3a6a1, answered 24-Dec-2026).

Pure logic, no I/O, no model. Nothing here runs unless the caller hands `default_week.build_week` other sports.

The rules, rules of thumb and not measured on anyone:
- Hockey, or anything the runner marked hard: no hard run the day before, that day or the day after; no long run the day
  before.
- Gym with legs: no hard or long run the next day. The same day is fine when the run comes first.
- Gym without legs, an easy swim, a walk: nothing changes.
- A blocked session swaps with another run of the same week. A swap never puts the hard and the long run on neighbouring
  days when they were not already. No swap that works: it becomes an easy run. The number of runs never changes.

Nothing is stored, so the week is REPLAYED: placed whole on the evening before Monday, then day by day up to today, each
time with only what was known then and only towards later days. A session on a day that has passed or already has its run
stays there, run or missed; it is never planned a second time. Once a hard run was done in the week,
on any day, the week's hard run is behind the runner. A session the runner put back is not touched.
"""
from __future__ import annotations

from dataclasses import dataclass, replace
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
    known_from: date | None = None   # the day a fixed day was set up; None: before this week
    done: bool = False               # it has happened

    @property
    def heavy(self) -> bool:
        return self.hard or self.kind in HARD_KINDS

    def on(self, today: date) -> Other | None:
        """This session as the runner's data had it on `today`; None when it was not known yet."""
        done = self.done and self.day <= today
        planned = self.planned and (self.known_from is None or self.known_from <= today)
        return replace(self, done=done, planned=planned) if done or planned else None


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


def place(plain: Sequence[tuple[date, str]], others: Collection[Other], *, today: date,
          keep: Collection[tuple[date, str]] = (), hard_done: Collection[date] = (),
          ran: Collection[date] = (), no_hard: Collection[date] = ()) -> dict[date, Placed]:
    """`plain` is one week's runs, (day, type), at most one quality and one long. `keep`: the (day, type) of plain sessions
    the runner put back. `hard_done`: days with a hard run; `ran`: with any run. `no_hard`: days too close to a hard run
    of the week before, never a target. -> every day of `plain`, with what to run on it."""
    days = [d for d, _t in plain]
    monday = days[0] - timedelta(days=days[0].weekday())
    sunday = monday + timedelta(days=6)
    home = {t: d for d, t in plain if t in KEY_TYPES}
    close_already = _neighbours(home.get("quality"), home.get("long"))
    at: dict[str, date | None] = dict(home)
    note: dict[str, dict] = {t: {} for t in home}
    lost: dict[date, tuple[str, tuple[Other, ...]]] = {}

    def behind(t: str, now: date) -> bool:
        return at[t] is None or at[t] < now or (at[t] == now and now in ran) or (t == "quality" and any(monday <= h <= now for h in hard_done))

    for k in range(-1, (min(today, sunday) - monday).days + 1 if today >= monday else 0):
        now = monday + timedelta(days=k)
        known = [o for o in (x.on(now) for x in others) if o]
        free = [t for t in home if not behind(t, now) and (home[t], t) not in keep]
        hit = {t: blockers(t, at[t], known) for t in free}
        if not any(hit.values()):
            continue
        best = None
        for combo in product(*([*(d for d in days if d > now or d == at[t]), None] for t in free)):
            new = {**at, **dict(zip(free, combo))}
            q, lo = new.get("quality"), new.get("long")
            if q is not None and q == lo or (_neighbours(q, lo) and not close_already and (q, lo) != (at.get("quality"), at.get("long"))):
                continue
            if any(d is not None and (blockers(t, d, known) or (t == "quality" and d != at[t] and d in no_hard))
                   for t, d in zip(free, combo)):
                continue
            gone = [abs((d - at[t]).days) for t, d in zip(free, combo) if d is not None and d != at[t]]
            cost = (sum(d is None for d in combo), len(gone), sum(gone), [d.toordinal() if d else 0 for d in combo])
            if best is None or cost < best[0]:
                best = (cost, new)
        for t in free:                        # best always exists: every session dropped fits
            new_day, here = best[1][t], at[t]
            if new_day is None:
                lost[here] = (t, hit[t])
            elif new_day != here:
                other = next((x for x in home if x != t), None)
                note[t] = {"why_day": here, "why": hit[t], "room_for": None if hit[t] else other}
        at = best[1]

    if any(monday <= h <= today for h in hard_done) and "quality" in at and at["quality"] not in hard_done:
        at["quality"] = None                  # done on another day: this week holds no second one
    out = {d: Placed("easy") for d in days}
    for t, d in at.items():
        if d is not None:
            out[d] = Placed(t, source_day=home[t], **note[t]) if d != home[t] else Placed(t)
    for d, (t, why) in lost.items():          # its day may meanwhile hold the other one
        out[d] = replace(out[d], eased_from=t, eased_why=why)
    return out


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
