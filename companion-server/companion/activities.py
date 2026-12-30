"""Health Supreme S3: the activity timeline (B5, B6) and the fixed weekly slots (B4). Pure rules plus the SQL they need;
the request models and the gate are in overlay.py. Nothing here logs.

Strain is on Edge's 0-21 scale. The server computes none from heart rate (Edge's scoring is never ported): an entry without
a strain gets duration x its kind's default and is flagged `estimated`. Run sessions carry no 0-21 strain, so they are
estimated the same way.
"""
from __future__ import annotations

from datetime import date, timedelta
from typing import Any, Iterable, Mapping

from .timeutil import iso, parse_iso, to_local

STRAIN_MAX = 21.0
# PROVISIONAL strain per hour, for review. Hockey is anchored on a 90-minute session: a match about 16, practice about 12.
STRAIN_PER_HOUR = {"hockey_match": 16 / 1.5, "hockey": 12 / 1.5, "run": 8.0, "padel": 6.0, "cycle": 6.0, "other": 5.0,
                   "walk": 3.0, "football": 8.0, "swim": 6.0, "gym": 5.0}
# one session per overlapping window: the first of these wins (B5)
PRECEDENCE = {"run": 0, "gym": 0, "slot_confirm": 1, "manual": 2, "strap_auto": 3}


def estimate_strain(kind: str, seconds: float) -> float:
    return round(min(STRAIN_PER_HOUR[kind] * seconds / 3600, STRAIN_MAX), 1)


def dedupe(items: Iterable[Mapping[str, Any]]) -> list[dict]:
    """items carry start, end (ISO UTC, same format) and source. An item overlapping a better one is dropped. A run and a Gym
    session both count: each app names its own, and a run on the treadmill is often inside the gym hour. A fixed day's confirm
    that gives way to the Gym session leaves its ids there (`confirms`), so the hub can still take it back."""
    kept: list[dict] = []
    for x in sorted(items, key=lambda x: (PRECEDENCE[x["source"]], x["start"], x["end"])):
        over = [k for k in kept if x["start"] < k["end"] and k["start"] < x["end"] and {x["source"], k["source"]} != {"run", "gym"}]
        if not over:
            kept.append(dict(x))
        elif x["source"] == "slot_confirm" and (gym := next((k for k in over if k["source"] == "gym"), None)):
            gym.setdefault("confirms", []).append({"op_id": x["op_id"], "slot_id": x["slot_id"]})
    return sorted(kept, key=lambda x: x["start"])


def sessions(c, uid: str, zone_id: str, lo_day: date, hi_day: date) -> list[dict]:
    """The sessions, runs included, that start on a local day in [lo_day, hi_day], one per overlapping window. `day` is a date."""
    lo, hi = f"{lo_day - timedelta(days=2)}T00:00:00Z", f"{hi_day + timedelta(days=3)}T00:00:00Z"   # any zone, any overlap
    items = [{"op_id": r["op_id"] if r["owner_app"] == "health" else None, "run_id": None, "start": r["start_utc"], "end": r["end_utc"], "kind": r["kind"],
              "source": r["source"], "avg_hr": r["avg_hr"], "strain": r["strain"], "estimated": bool(r["estimated"]),
              "slot_id": r["slot_id"], "hard": r["hard"], "legs": r["legs"]}
             for r in c.execute("SELECT * FROM overlay_activities WHERE user_id=? AND deleted_at IS NULL AND start_utc>=? "
                                "AND start_utc<?", (uid, lo, hi))]
    for r in c.execute("SELECT run_id, start_utc, end_utc, duration_s FROM runs WHERE user_id=? AND start_utc>=? AND start_utc<? "
                       "AND COALESCE(real_upload, 1)=1", (uid, lo, hi)):
        items.append({"op_id": None, "run_id": r["run_id"], "start": iso(parse_iso(r["start_utc"])),
                      "end": iso(parse_iso(r["end_utc"])), "kind": "run", "source": "run", "avg_hr": None,
                      "strain": estimate_strain("run", r["duration_s"] or 0), "estimated": True, "slot_id": None,
                      "hard": None, "legs": None})
    out = [{"day": to_local(parse_iso(x["start"]), zone_id).date(), **x} for x in dedupe(items)]
    return [x for x in out if lo_day <= x["day"] <= hi_day]


def timeline(c, uid: str, zone_id: str, first: date, last: date) -> dict:
    """Sessions with a local start day in [first, last], and the load of every whole week that range touches."""
    # A gym row carries no op_id: the hub offers "delete" on every row that has one, and it may delete only its own.
    lo_day = first - timedelta(days=first.weekday())
    hi_day = last + timedelta(days=6 - last.weekday())
    out, weeks = [], {}
    for x in sessions(c, uid, zone_id, lo_day, hi_day):
        day = x.pop("day")
        del x["hard"], x["legs"]
        monday = (day - timedelta(days=day.weekday())).isoformat()
        w = weeks.setdefault(monday, {"monday": monday, "strain": 0.0, "estimated_strain": 0.0, "sessions": 0,
                                      "estimated_sessions": 0})
        w["strain"] = round(w["strain"] + x["strain"], 1)
        w["sessions"] += 1
        if x["estimated"]:
            w["estimated_strain"] = round(w["estimated_strain"] + x["strain"], 1)
            w["estimated_sessions"] += 1
        if first <= day <= last:
            out.append({"day": day.isoformat(), **x})
    return {"sessions": out, "weeks": [weeks[k] for k in sorted(weeks)]}


def fixed_week(c, uid: str, monday: date) -> list[dict]:
    """The fixed slots as slots of that week. Done = a live activity names the slot (B4)."""
    out = []
    for r in c.execute("SELECT slot_id, weekday, time, title FROM overlay_fixed_slots WHERE user_id=? ORDER BY weekday, time, "
                       "slot_id", (uid,)):
        day = monday + timedelta(days=r["weekday"])
        sid = f"{r['slot_id']}-{day:%Y%m%d}"
        done = c.execute("SELECT 1 FROM overlay_activities WHERE user_id=? AND slot_id=? AND deleted_at IS NULL",
                         (uid, sid)).fetchone()
        out.append({"slot_id": sid, "date": day.isoformat(), "kind": "fixed", "title": r["title"], "size": None,
                    "state": "done" if done else "planned", "source": "manual", "time": r["time"]})
    return out
