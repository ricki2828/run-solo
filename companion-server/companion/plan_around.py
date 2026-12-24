"""Placing the week's hard and long run around the runner's other sports (card b_14ebd6f3a6a1, answered 24-Dec-2026).

Pure logic, no I/O, no model. Nothing here runs unless the caller hands `default_week.build_week` other sports.

The rules, rules of thumb and not measured on anyone:
- Hockey, or anything the runner marked hard: no hard run the day before, that day or the day after; no long run the day
  before.
- Gym with legs: no hard or long run the next day. The same day is fine when the run comes first.
- Gym without legs, an easy swim, a walk: nothing changes.
- A blocked session swaps with another run of the same week. A swap never puts the hard and the long run on neighbouring
  days when they were not already. No swap that works: it becomes an easy run. The number of runs never changes.

Two passes, so that a session does not wander as the week goes on:
1. Known ahead (fixed days): the whole week is placed from Monday, so every read of that week gives the same answer.
2. What happened (a session that was not a fixed day): day by day, a blocked session may only move to a LATER run.
A session already run stays where it was run. One the runner put back stays where it was, whatever blocks it.
"""
from __future__ import annotations

from dataclasses import dataclass, replace
from datetime import date
from typing import Collection, Iterable, Sequence

HARD_KINDS = frozenset({"hockey"})
KEY_TYPES = ("quality", "long")


@dataclass(frozen=True)
class Other:
    """One session of another sport on a local day."""
    day: date
    kind: str                 # hockey | gym | swim | ...
    hard: bool = False        # the runner marked it hard (hockey always counts as hard)
    legs: bool = False        # gym only
    planned: bool = False     # a fixed day, known ahead
    done: bool = False        # it has happened

    @property
    def heavy(self) -> bool:
        return self.hard or self.kind in HARD_KINDS


@dataclass(frozen=True)
class Placed:
    type: str                                # easy | long | quality
    source_day: date | None = None           # the day this hard or long run belongs to in the plain week, when it moved
    why: tuple[Other, ...] = ()              # what was in the way on `source_day`
    eased_from: str | None = None            # the type this day had and the week lost: no other day worked
    eased_why: tuple[Other, ...] = ()        # what was in the way of that one, on this day


def blockers(typ: str, day: date, others: Iterable[Other]) -> tuple[Other, ...]:
    """What keeps a run of this type off this day, in day order."""
    out = []
    for o in others:
        gap = (day - o.day).days             # 1: the run is the day after it
        heavy = o.heavy and ((typ == "quality" and abs(gap) <= 1) or (typ == "long" and gap == -1))
        legs = o.legs and ((typ in KEY_TYPES and gap == 1) or (typ == "quality" and gap == 0 and o.done))
        if heavy or legs:
            out.append(o)
    return tuple(sorted(out, key=lambda o: (o.day, o.kind, o.hard, o.legs, o.planned, o.done)))


def _neighbours(a: date | None, b: date | None) -> bool:
    return a is not None and b is not None and abs((a - b).days) == 1


def place(plain: Sequence[tuple[date, str]], others: Collection[Other], *, keep: Collection[date] = (),
          run_done: Collection[tuple[date, str]] = ()) -> dict[date, Placed]:
    """`plain` is one week's runs, (day, type), at most one quality and one long. `keep`: plain days the runner put back.
    `run_done`: (day, type) of the hard and long runs really done. -> every day of `plain`, with what to run on it."""
    days = [d for d, _t in plain]
    home = {t: d for d, t in plain if t in KEY_TYPES}
    close_already = _neighbours(home.get("quality"), home.get("long"))
    planned = [o for o in others if o.planned]
    fixed = {t for t, d in home.items() if d in keep or (d, t) in run_done}

    def fits(at: dict[str, date | None]) -> bool:
        q, lo = at.get("quality"), at.get("long")
        if q is not None and q == lo:
            return False
        return close_already or not _neighbours(q, lo)

    # pass 1: the least change that fits every fixed day; dropping a session (None) costs more than any move
    best: tuple | None = None
    options = {t: [home[t]] if t in fixed else [*days, None] for t in home}
    for q in options.get("quality", [None]):
        for lo in options.get("long", [None]):
            at = {t: v for t, v in (("quality", q), ("long", lo)) if t in home}
            if any(v is not None and t not in fixed and blockers(t, v, planned) for t, v in at.items()):
                continue
            if not fits(at) and not all(t in fixed for t in at):
                continue
            moved = [abs((v - home[t]).days) for t, v in at.items() if v is not None and v != home[t]]
            cost = (sum(v is None for v in at.values()), len(moved), sum(moved),
                    [v.toordinal() if v else 0 for v in at.values()])
            if best is None or cost < best[0]:
                best = (cost, at)
    at = dict(best[1]) if best else dict(home)

    # pass 2: what really happened, day by day; only forwards
    reason = {t: blockers(t, home[t], planned) for t in home}
    for t in sorted((t for t in at if at[t] is not None), key=lambda t: at[t]):
        while at[t] is not None and t not in fixed and (at[t], t) not in run_done:
            # an unplanned session says nothing about the day before it: that day is over
            hit = tuple(o for o in blockers(t, at[t], others) if o.planned or o.day <= at[t])
            if not hit:
                break
            reason[t] = tuple(dict.fromkeys((*reason[t], *hit)))
            here = at[t]
            at[t] = None
            for d in days:
                if d > here and d not in at.values() and not blockers(t, d, planned) and fits({**at, t: d}):
                    at[t] = d
                    break

    out = {d: Placed("easy") for d in days}
    for t, d in at.items():
        if d is not None:
            out[d] = Placed(t, source_day=home[t], why=reason[t]) if d != home[t] else Placed(t)
    for t, d in at.items():
        if d is None:                        # its day may meanwhile hold the other one
            out[home[t]] = replace(out[home[t]], eased_from=t, eased_why=reason[t])
    return out


_WORD = {"hockey": "hockey", "gym": "gym", "swim": "a hard swim", "football": "football"}


def why_text(day: date, why: Sequence[Other]) -> str:
    """"Tuesday is the day after legs and the day before hockey." Names the sport, so it may only go where the runner
    allowed that; never into something a model reads without their consent."""
    parts = []
    for o in why:
        word = "legs" if o.legs and not o.heavy else _WORD.get(o.kind, "a hard session")
        gap = (day - o.day).days
        parts.append({1: f"the day after {word}", -1: f"the day before {word}", 0: f"the same day as {word}"}.get(gap))
    parts = list(dict.fromkeys(p for p in parts if p))
    return f"{day:%A} is {' and '.join(parts)}." if parts else ""
