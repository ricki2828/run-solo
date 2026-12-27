#!/usr/bin/env python3
"""Import WHOOP history from a read-only whoop.db into companion.db (whoop_daily, whoop_runs).

    python3 scripts/import_whoop.py --whoop-db PATH --db PATH --user ID [--dry-run]

Reads cycles, sleeps and workouts from whoop.db read-only across both eras:
- Old era (CSV export): local timestamps without offset plus a timezone column; cycles carry embedded sleep fields.
- API era: ISO-8601 UTC timestamps ending in 'Z' (or an explicit offset) plus timezone text such as 'UTC++08:00' or
  'UTC+08:00'; API cycles carry no sleep fields and are joined to their matching main sleep (is_nap = 0).

Day assignment:
- recovery, rhr, hrv_ms, sleep_min, sleep_mid_min: local calendar day of WAKING UP (sleep_end in local time).
- strain: when a cycle is sleep-first (standard WHOOP physiological cycle: bedtime -> sleep -> wake -> active day -> next
  bedtime, i.e. sleep starts within 6 h of cycle_start), the active day IS the waking day, so strain is placed on the
  waking day; when a cycle is wake-first (cycle starts by waking, active day, then sleep >= 6 h later), strain is placed
  on the local day cycle_start falls on. When a cycle has no matched sleep, strain goes to cycle_start's local day unless
  cycle_start is late evening (>= 20:00) and cycle_end is on the next calendar day (a sleep-first cycle with missing sleep),
  in which case it goes to the next local day.

Deduplicates days and runs present in both eras (API wins on conflict, filling nulls from the other era). Leaves out
the strain of the chronologically last cycle in whoop.db (which may be an unfinished day) while keeping its recovery
and night values. Upserts idempotently and prints counts and date ranges only — never any health values.
"""
from __future__ import annotations

import argparse
import json
import math
import os
import re
import sqlite3
import sys
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Mapping
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))

from companion import db  # noqa: E402
from companion.timeutil import UTC, iso, zone  # noqa: E402

_TZ_OFFSET_RE = re.compile(r"^(?:UTC|GMT)?\s*([+-]+)\s*(\d{1,2})(?::?(\d{2}))?$", re.I)
_ISO_HAS_ZONE_RE = re.compile(r"(?:[Zz]|[+-]\d{2}:?\d{2})$")
_RUN_SPORTS = frozenset({"running", "run", "trail running", "treadmill running"})
DAILY_FIELDS = ("recovery", "strain", "rhr", "hrv_ms", "sleep_min", "sleep_mid_min")


def parse_tz(tz_text: str | None, default_tz: timezone | ZoneInfo = UTC) -> timezone | ZoneInfo:
    """Parse WHOOP timezone strings including 'UTC++08:00', 'UTC+-05:00', 'UTC+08:00', '+08:00', or IANA names."""
    if not tz_text or not isinstance(tz_text, str):
        return default_tz
    s = tz_text.strip()
    if not s:
        return default_tz
    if s.upper() in ("UTC", "GMT", "Z"):
        return UTC
    m = _TZ_OFFSET_RE.match(s)
    if m:
        signs, hh, mm = m.group(1), int(m.group(2)), int(m.group(3) or 0)
        # 'UTC++08:00' or 'UTC+-05:00' comes from prepending 'UTC+' to a signed offset; the last sign is the true sign.
        sign = -1 if signs[-1] == "-" else 1
        if hh <= 14 and mm < 60:
            return timezone(timedelta(minutes=sign * (hh * 60 + mm)))
    try:
        return ZoneInfo(s)
    except (ZoneInfoNotFoundError, ValueError, OSError):
        return default_tz


def parse_ts(
    ts_text: str | None,
    tz_text: str | None,
    default_tz: timezone | ZoneInfo = UTC,
) -> tuple[datetime, datetime, bool] | None:
    """Parse a WHOOP timestamp into (utc_dt, local_dt, is_api).

    API rows carry 'Z' or an explicit offset; old CSV rows are naive local timestamps paired with a timezone column.
    """
    if not ts_text or not isinstance(ts_text, str):
        return None
    s = ts_text.strip()
    if not s:
        return None
    tz = parse_tz(tz_text, default_tz)
    if _ISO_HAS_ZONE_RE.search(s):
        try:
            dt_utc = datetime.fromisoformat(s.replace("Z", "+00:00").replace("z", "+00:00")).astimezone(UTC)
        except ValueError:
            return None
        return dt_utc, dt_utc.astimezone(tz), True
    try:
        dt_naive = datetime.fromisoformat(s)
    except ValueError:
        return None
    if dt_naive.tzinfo is not None:
        dt_utc = dt_naive.astimezone(UTC)
        return dt_utc, dt_utc.astimezone(tz), True
    dt_local = dt_naive.replace(tzinfo=tz)
    return dt_local.astimezone(UTC), dt_local, False


def _num(v: Any) -> float | None:
    if v is None or isinstance(v, bool):
        return None
    try:
        f = float(v)
    except (TypeError, ValueError):
        return None
    return f if math.isfinite(f) else None


def _table_cols(c: sqlite3.Connection, table: str) -> dict[str, str]:
    """lowercase col name -> actual col name, or empty dict if table does not exist."""
    return {r[1].lower(): r[1] for r in c.execute(f"PRAGMA table_info({table})")}


def _pick(cols: Mapping[str, str], *candidates: str) -> str | None:
    for name in candidates:
        if name.lower() in cols:
            return cols[name.lower()]
    return None


def _get(row: sqlite3.Row, col: str | None) -> Any:
    return row[col] if col is not None else None


def _is_nap(val: Any) -> bool:
    if val is None:
        return False
    if isinstance(val, bool):
        return val
    if isinstance(val, (int, float)):
        return val != 0
    return str(val).strip().lower() in ("1", "true", "yes", "t")


def _extract_sleep_min(row: sqlite3.Row, cols: Mapping[str, str], start_utc: datetime | None, end_utc: datetime | None) -> float | None:
    """Extract asleep minutes from a cycle or sleep row."""
    c_min = _pick(cols, "asleep_duration_min", "asleep_min", "sleep_min", "sleep_duration_min", "total_sleep_min", "asleep_duration")
    if c_min and (v := _num(row[c_min])) is not None:
        return v
    c_s = _pick(cols, "asleep_duration_s", "asleep_s", "sleep_s", "sleep_duration_s")
    if c_s and (v := _num(row[c_s])) is not None:
        return v / 60.0
    c_ms = _pick(cols, "asleep_ms", "asleep_milli", "total_sleep_time_milli", "asleep_duration_ms")
    if c_ms and (v := _num(row[c_ms])) is not None:
        return v / 60000.0

    # Sum sleep stage columns (minutes or milliseconds)
    light_m = _pick(cols, "light_sleep_min", "light_min", "light_duration_min")
    deep_m = _pick(cols, "deep_sleep_min", "deep_min", "sws_min", "slow_wave_sleep_min", "sws_duration_min")
    rem_m = _pick(cols, "rem_sleep_min", "rem_min", "rem_duration_min")
    if light_m or deep_m or rem_m:
        vals = [_num(_get(row, col)) for col in (light_m, deep_m, rem_m) if col]
        if any(v is not None for v in vals):
            return sum(v for v in vals if v is not None)

    light_ms = _pick(cols, "total_light_sleep_time_milli", "light_sleep_ms", "light_ms")
    deep_ms = _pick(cols, "total_slow_wave_sleep_time_milli", "deep_sleep_ms", "sws_ms")
    rem_ms = _pick(cols, "total_rem_sleep_time_milli", "rem_sleep_ms", "rem_ms")
    if light_ms or deep_ms or rem_ms:
        vals = [_num(_get(row, col)) for col in (light_ms, deep_ms, rem_ms) if col]
        if any(v is not None for v in vals):
            return sum(v for v in vals if v is not None) / 60000.0

    # in_bed minus awake
    bed_m = _pick(cols, "in_bed_duration_min", "in_bed_min")
    awk_m = _pick(cols, "awake_duration_min", "awake_min")
    if bed_m and (b := _num(row[bed_m])) is not None:
        a = _num(_get(row, awk_m)) or 0.0
        return max(0.0, b - a)

    bed_ms = _pick(cols, "total_in_bed_time_milli", "in_bed_ms")
    awk_ms = _pick(cols, "total_awake_time_milli", "awake_ms")
    if bed_ms and (b := _num(row[bed_ms])) is not None:
        a = _num(_get(row, awk_ms)) or 0.0
        return max(0.0, (b - a) / 60000.0)

    # Fallback: elapsed sleep_end - sleep_start only when no explicit asleep/stage column existed
    if not any((c_min, c_s, c_ms, light_m, deep_m, rem_m, light_ms, deep_ms, rem_ms, bed_m, bed_ms)):
        if start_utc is not None and end_utc is not None and end_utc > start_utc:
            return (end_utc - start_utc).total_seconds() / 60.0
    return None


def _sleep_mid_min(start_utc: datetime, end_utc: datetime, local_tz: timezone | ZoneInfo) -> float | None:
    if end_utc <= start_utc:
        return None
    mid_local = (start_utc + (end_utc - start_utc) / 2).astimezone(local_tz)
    mins = (mid_local.hour * 60 + mid_local.minute + mid_local.second / 60.0) % 1440.0
    r = round(mins, 1)
    return 0.0 if r >= 1440.0 else r


def _is_run_workout(row: sqlite3.Row, sport_col: str | None, sport_id_col: str | None) -> bool:
    if sport_col is not None and row[sport_col] is not None:
        name = str(row[sport_col]).strip().lower()
        if name:
            return name in _RUN_SPORTS
    if sport_id_col is not None and row[sport_id_col] is not None:
        try:
            return int(row[sport_id_col]) == 0
        except (TypeError, ValueError):
            return False
    return False


def _extract_z45_min(row: sqlite3.Row, cols: Mapping[str, str], duration_s: float) -> float | None:
    c_z45 = _pick(cols, "z45_min")
    if c_z45 and (v := _num(row[c_z45])) is not None:
        return round(v, 2)

    z4_m = _pick(cols, "zone_4_min", "hr_zone_4_min", "z4_min")
    z5_m = _pick(cols, "zone_5_min", "hr_zone_5_min", "z5_min")
    if z4_m or z5_m:
        v4, v5 = _num(_get(row, z4_m)), _num(_get(row, z5_m))
        if v4 is not None or v5 is not None:
            return round((v4 or 0.0) + (v5 or 0.0), 2)

    z4_ms = _pick(cols, "zone_four_milli", "zone_4_milli", "zone_4_ms", "z4_ms")
    z5_ms = _pick(cols, "zone_five_milli", "zone_5_milli", "zone_5_ms", "z5_ms")
    if z4_ms or z5_ms:
        v4, v5 = _num(_get(row, z4_ms)), _num(_get(row, z5_ms))
        if v4 is not None or v5 is not None:
            return round(((v4 or 0.0) + (v5 or 0.0)) / 60000.0, 2)

    z4_p = _pick(cols, "hr_zone_4_pct", "zone_4_pct", "z4_pct", "zone_4_percent")
    z5_p = _pick(cols, "hr_zone_5_pct", "zone_5_pct", "z5_pct", "zone_5_percent")
    if z4_p or z5_p:
        v4, v5 = _num(_get(row, z4_p)), _num(_get(row, z5_p))
        if v4 is not None or v5 is not None:
            return round(((v4 or 0.0) + (v5 or 0.0)) / 100.0 * (duration_s / 60.0), 2)

    c_json = _pick(cols, "zone_duration", "zones_json", "zone_min")
    if c_json and row[c_json]:
        try:
            raw = json.loads(row[c_json]) if isinstance(row[c_json], str) else row[c_json]
        except (TypeError, ValueError):
            raw = None
        if isinstance(raw, dict):
            z4 = _num(raw.get("zone_four_milli"))
            z5 = _num(raw.get("zone_five_milli"))
            if z4 is not None or z5 is not None:
                return round(((z4 or 0.0) + (z5 or 0.0)) / 60000.0, 2)
            z4m = _num(raw.get("z4") if "z4" in raw else raw.get("4"))
            z5m = _num(raw.get("z5") if "z5" in raw else raw.get("5"))
            if z4m is not None or z5m is not None:
                return round((z4m or 0.0) + (z5m or 0.0), 2)
    return None


def _strain_day(
    cycle_start_utc: datetime,
    cycle_start_local: datetime,
    cycle_end_local: datetime | None,
    sleep_start_utc: datetime | None,
    sleep_end_local: datetime | None,
) -> date:
    """Decide which local calendar day a cycle's strain belongs to.

    - With a matched main sleep:
      * Sleep-first cycle (sleep starts within 6 hours of cycle_start, standard WHOOP physiological cycle):
        the active day follows waking up -> sleep_end_local.date().
      * Wake-first cycle (sleep starts >= 6 hours after cycle_start):
        the cycle started by waking on cycle_start_local.date() -> cycle_start_local.date().
    - Without a matched main sleep:
      * If cycle_start is late evening (>= 20:00) and cycle_end is on a later local date (a sleep-first cycle whose
        sleep record is missing): (cycle_start_local + 1 day).date().
      * Otherwise: cycle_start_local.date().
    """
    if sleep_start_utc is not None and sleep_end_local is not None:
        gap_h = (sleep_start_utc - cycle_start_utc).total_seconds() / 3600.0
        if gap_h >= 6.0:
            return cycle_start_local.date()
        return sleep_end_local.date()
    if cycle_start_local.hour >= 20 and cycle_end_local is not None and cycle_end_local.date() > cycle_start_local.date():
        return (cycle_start_local + timedelta(days=1)).date()
    return cycle_start_local.date()


def read_whoop(whoop_db: str, default_tz: timezone | ZoneInfo = UTC) -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    """Read whoop.db strictly read-only and return deduplicated (daily_rows, run_rows)."""
    uri = f"{Path(whoop_db).resolve().as_uri()}?mode=ro"
    src = sqlite3.connect(uri, uri=True)
    src.row_factory = sqlite3.Row
    try:
        src.execute("PRAGMA query_only = ON")

        # --- 1. Parse main sleeps (is_nap = 0)
        sleeps_by_cycle: dict[str, list[dict[str, Any]]] = {}
        all_main_sleeps: list[dict[str, Any]] = []
        s_cols = _table_cols(src, "sleeps")
        if s_cols:
            s_start_c = _pick(s_cols, "sleep_start", "sleep_onset", "start", "start_time", "start_utc")
            s_end_c = _pick(s_cols, "sleep_end", "wake_onset", "end", "end_time", "end_utc")
            s_tz_c = _pick(s_cols, "timezone", "timezone_offset", "tz")
            s_cid_c = _pick(s_cols, "cycle_id")
            s_nap_c = _pick(s_cols, "is_nap", "nap")
            for r in src.execute("SELECT * FROM sleeps"):
                if s_nap_c is not None and _is_nap(r[s_nap_c]):
                    continue
                tz_text = _get(r, s_tz_c)
                st = parse_ts(_get(r, s_start_c), tz_text, default_tz)
                en = parse_ts(_get(r, s_end_c), tz_text, default_tz)
                if st is None or en is None:
                    continue
                st_utc, st_loc, is_api = st
                en_utc, en_loc, _ = en
                if en_utc <= st_utc:
                    continue
                s_min = _extract_sleep_min(r, s_cols, st_utc, en_utc)
                tz = parse_tz(tz_text, default_tz)
                mid = _sleep_mid_min(st_utc, en_utc, tz) if (s_min is None or s_min > 0) else None
                item = {
                    "cycle_id": str(r[s_cid_c]) if (s_cid_c and r[s_cid_c] is not None) else None,
                    "start_utc": st_utc,
                    "start_local": st_loc,
                    "end_utc": en_utc,
                    "end_local": en_loc,
                    "sleep_min": round(s_min, 1) if s_min is not None else None,
                    "sleep_mid_min": mid,
                    "is_api": is_api,
                }
                all_main_sleeps.append(item)
                if item["cycle_id"] is not None:
                    sleeps_by_cycle.setdefault(item["cycle_id"], []).append(item)

        # --- 2. Parse cycles, joining API cycles to matching main sleeps
        # daily_store[day_iso][field] = (value, is_api, sort_ts)
        daily_store: dict[str, dict[str, tuple[float, bool, str]]] = {}

        def put_field(day_iso: str, field: str, val: float | None, is_api: bool, sort_ts: str) -> None:
            if val is None:
                return
            slot = daily_store.setdefault(day_iso, {})
            cur = slot.get(field)
            if cur is None:
                slot[field] = (val, is_api, sort_ts)
                return
            _cur_val, cur_api, cur_ts = cur
            if (is_api and not cur_api) or (is_api == cur_api and sort_ts >= cur_ts):
                slot[field] = (val, is_api, sort_ts)

        def match_main_sleep(
            cid: str | None,
            cs_utc: datetime,
            ce_utc: datetime | None,
            prefer_api: bool,
        ) -> dict[str, Any] | None:
            if cid is not None and cid in sleeps_by_cycle:
                cands = sleeps_by_cycle[cid]
                return max(cands, key=lambda x: (x["is_api"] == prefer_api, (x["end_utc"] - x["start_utc"]).total_seconds()))
            lo = cs_utc - timedelta(hours=2)
            cands: list[dict[str, Any]] = []
            for s in all_main_sleeps:
                if s["cycle_id"] is not None and s["cycle_id"] != cid:
                    continue
                if s["start_utc"] < lo:
                    continue
                if ce_utc is not None:
                    if not (s["start_utc"] < ce_utc - timedelta(hours=1) and s["end_utc"] <= ce_utc + timedelta(hours=2)):
                        continue
                elif s["start_utc"] > cs_utc + timedelta(hours=18):
                    continue
                cands.append(s)
            if not cands:
                return None
            return min(
                cands,
                key=lambda x: (
                    0 if x["is_api"] == prefer_api else 1,
                    abs((x["start_utc"] - cs_utc).total_seconds()),
                    -(x["end_utc"] - x["start_utc"]).total_seconds(),
                ),
            )

        matched_sleep_ids: set[int] = set()
        c_cols = _table_cols(src, "cycles")
        if c_cols:
            c_id_c = _pick(c_cols, "id", "cycle_id")
            c_start_c = _pick(c_cols, "cycle_start", "cycle_start_time", "start", "start_time", "start_utc")
            c_end_c = _pick(c_cols, "cycle_end", "cycle_end_time", "end", "end_time", "end_utc")
            c_tz_c = _pick(c_cols, "timezone", "cycle_timezone", "timezone_offset", "tz")
            c_rec_c = _pick(c_cols, "recovery", "recovery_score", "recovery_pct", "recovery_score_pct")
            c_str_c = _pick(c_cols, "strain", "day_strain", "cycle_strain")
            c_rhr_c = _pick(c_cols, "rhr", "resting_heart_rate", "resting_hr", "resting_heart_rate_bpm")
            c_hrv_c = _pick(c_cols, "hrv_ms", "hrv", "hrv_rmssd", "hrv_rmssd_milli", "hrv_rmssd_ms")
            c_ss_c = _pick(c_cols, "sleep_onset", "sleep_start", "sleep_start_time")
            c_se_c = _pick(c_cols, "wake_onset", "sleep_end", "sleep_end_time")

            parsed_cycles: list[tuple[datetime, datetime, datetime | None, datetime | None, bool, sqlite3.Row]] = []
            for r in src.execute("SELECT * FROM cycles"):
                tz_text = _get(r, c_tz_c)
                cs = parse_ts(_get(r, c_start_c), tz_text, default_tz)
                if cs is None:
                    continue
                cs_utc, cs_loc, is_api = cs
                ce = parse_ts(_get(r, c_end_c), tz_text, default_tz)
                ce_utc, ce_loc = (ce[0], ce[1]) if ce is not None else (None, None)
                parsed_cycles.append((cs_utc, cs_loc, ce_utc, ce_loc, is_api, r))

            last_cycle = max(parsed_cycles, key=lambda item: (item[0], item[4]), default=None)
            last_cs_utc = last_cycle[0] if last_cycle is not None else None
            last_is_api = last_cycle[4] if last_cycle is not None else None

            for cs_utc, cs_loc, ce_utc, ce_loc, is_api, r in parsed_cycles:
                tz_text = _get(r, c_tz_c)

                # Embedded sleep fields (old era)
                emb_ss = parse_ts(_get(r, c_ss_c), tz_text, default_tz)
                emb_se = parse_ts(_get(r, c_se_c), tz_text, default_tz)
                sleep_start_utc = emb_ss[0] if emb_ss else None
                sleep_end_utc = emb_se[0] if emb_se else None
                sleep_end_loc = emb_se[1] if emb_se else None
                sleep_min = _extract_sleep_min(r, c_cols, sleep_start_utc, sleep_end_utc)
                sleep_mid = (
                    _sleep_mid_min(sleep_start_utc, sleep_end_utc, parse_tz(tz_text, default_tz))
                    if (sleep_start_utc and sleep_end_utc and (sleep_min is None or sleep_min > 0))
                    else None
                )

                # API cycles (or cycles without embedded sleep fields): pull from matching main sleep
                if sleep_end_loc is None or sleep_min is None:
                    cid = str(r[c_id_c]) if (c_id_c and r[c_id_c] is not None) else None
                    ms = match_main_sleep(cid, cs_utc, ce_utc, prefer_api=is_api)
                    if ms is not None:
                        matched_sleep_ids.add(id(ms))
                        if sleep_start_utc is None:
                            sleep_start_utc = ms["start_utc"]
                        if sleep_end_loc is None:
                            sleep_end_utc = ms["end_utc"]
                            sleep_end_loc = ms["end_local"]
                        if sleep_min is None:
                            sleep_min = ms["sleep_min"]
                        if sleep_mid is None:
                            sleep_mid = ms["sleep_mid_min"]

                sort_ts = iso(cs_utc)
                s_day = _strain_day(cs_utc, cs_loc, ce_loc, sleep_start_utc, sleep_end_loc)
                wake_day = sleep_end_loc.date() if sleep_end_loc is not None else s_day

                is_last = last_cs_utc is not None and (
                    cs_utc == last_cs_utc
                    or (is_api != last_is_api and (last_cs_utc - cs_utc).total_seconds() <= 300)
                )
                if not is_last:
                    put_field(s_day.isoformat(), "strain", _num(_get(r, c_str_c)), is_api, sort_ts)
                for field, val in (
                    ("recovery", _num(_get(r, c_rec_c))),
                    ("rhr", _num(_get(r, c_rhr_c))),
                    ("hrv_ms", _num(_get(r, c_hrv_c))),
                    ("sleep_min", round(sleep_min, 1) if sleep_min is not None else None),
                    ("sleep_mid_min", sleep_mid),
                ):
                    put_field(wake_day.isoformat(), field, val, is_api, sort_ts)

        # Any unmatched main sleep rows still contribute sleep_min / sleep_mid_min on their wake day
        for ms in all_main_sleeps:
            if id(ms) in matched_sleep_ids:
                continue
            wday = ms["end_local"].date().isoformat()
            sort_ts = iso(ms["start_utc"])
            put_field(wday, "sleep_min", ms["sleep_min"], ms["is_api"], sort_ts)
            put_field(wday, "sleep_mid_min", ms["sleep_mid_min"], ms["is_api"], sort_ts)

        daily_rows = [
            {
                "day": day_iso,
                **{k: (vals[k][0] if k in vals else None) for k in DAILY_FIELDS},
            }
            for day_iso, vals in sorted(daily_store.items())
            if vals
        ]

        # --- 3. Parse running workouts -> whoop_runs
        raw_runs: list[dict[str, Any]] = []
        w_cols = _table_cols(src, "workouts")
        if w_cols:
            w_sport_c = _pick(w_cols, "sport", "sport_name", "activity_name", "activity", "type")
            w_sid_c = _pick(w_cols, "sport_id")
            w_start_c = _pick(w_cols, "workout_start", "start", "start_time", "start_utc")
            w_end_c = _pick(w_cols, "workout_end", "end", "end_time", "end_utc")
            w_tz_c = _pick(w_cols, "timezone", "timezone_offset", "tz")
            w_durs_c = _pick(w_cols, "duration_s", "duration_sec", "duration_seconds")
            w_durm_c = _pick(w_cols, "duration_min", "duration_minutes", "duration")
            w_durms_c = _pick(w_cols, "duration_ms", "duration_milli")

            for r in src.execute("SELECT * FROM workouts"):
                if not _is_run_workout(r, w_sport_c, w_sid_c):
                    continue
                tz_text = _get(r, w_tz_c)
                ws = parse_ts(_get(r, w_start_c), tz_text, default_tz)
                if ws is None:
                    continue
                ws_utc, _ws_loc, is_api = ws
                we = parse_ts(_get(r, w_end_c), tz_text, default_tz)
                duration_s: float | None = None
                if we is not None and we[0] > ws_utc:
                    duration_s = (we[0] - ws_utc).total_seconds()
                elif w_durs_c and (v := _num(r[w_durs_c])) is not None:
                    duration_s = v
                elif w_durm_c and (v := _num(r[w_durm_c])) is not None:
                    duration_s = v * 60.0
                elif w_durms_c and (v := _num(r[w_durms_c])) is not None:
                    duration_s = v / 1000.0
                if duration_s is None or duration_s <= 0:
                    continue
                z45 = _extract_z45_min(r, w_cols, duration_s)
                raw_runs.append({
                    "start_dt": ws_utc,
                    "end_dt": ws_utc + timedelta(seconds=duration_s),
                    "start_utc": iso(ws_utc),
                    "duration_s": round(duration_s, 1),
                    "z45_min": z45,
                    "is_api": is_api,
                })

        # Deduplicate overlapping runs across eras (API wins; preserve non-null z45_min if winner lacks it)
        raw_runs.sort(key=lambda x: (x["start_dt"], 0 if x["is_api"] else 1))
        deduped_runs: list[dict[str, Any]] = []
        for cur in raw_runs:
            if deduped_runs:
                prev = deduped_runs[-1]
                overlaps = (
                    (cur["start_dt"] < prev["end_dt"] and prev["start_dt"] < cur["end_dt"])
                    or (
                        cur["is_api"] != prev["is_api"]
                        and abs((cur["start_dt"] - prev["start_dt"]).total_seconds()) <= 300
                    )
                )
                if overlaps:
                    if cur["is_api"] and not prev["is_api"]:
                        if cur["z45_min"] is None and prev["z45_min"] is not None:
                            cur["z45_min"] = prev["z45_min"]
                        deduped_runs[-1] = cur
                    elif prev["z45_min"] is None and cur["z45_min"] is not None:
                        prev["z45_min"] = cur["z45_min"]
                    continue
            deduped_runs.append(cur)

        run_rows = [
            {"start_utc": r["start_utc"], "duration_s": r["duration_s"], "z45_min": r["z45_min"]}
            for r in deduped_runs
        ]
        return daily_rows, run_rows
    finally:
        src.close()


def import_whoop(whoop_db: str, db_path: str, user_id: str, *, dry_run: bool = False) -> dict[str, Any]:
    """Import WHOOP history into companion.db for `user_id`. Returns summary counts and date ranges only."""
    if not dry_run:
        db.init(db_path)
    with db.ro(db_path) as c:
        u = c.execute("SELECT zone_id FROM users WHERE id=?", (user_id,)).fetchone()
        if u is None:
            raise ValueError(f"unknown user_id: {user_id}")
        default_tz = zone(u["zone_id"])

    daily_rows, run_rows = read_whoop(whoop_db, default_tz=default_tz)

    if not dry_run:
        with db.tx(db_path) as c:
            for r in daily_rows:
                c.execute(
                    "INSERT INTO whoop_daily (user_id, day, recovery, strain, rhr, hrv_ms, sleep_min, sleep_mid_min) "
                    "VALUES (?,?,?,?,?,?,?,?) "
                    "ON CONFLICT(user_id, day) DO UPDATE SET "
                    "recovery=excluded.recovery, strain=excluded.strain, rhr=excluded.rhr, "
                    "hrv_ms=excluded.hrv_ms, sleep_min=excluded.sleep_min, sleep_mid_min=excluded.sleep_mid_min",
                    (user_id, r["day"], r["recovery"], r["strain"], r["rhr"], r["hrv_ms"], r["sleep_min"], r["sleep_mid_min"]),
                )
            for r in run_rows:
                c.execute(
                    "INSERT INTO whoop_runs (user_id, start_utc, duration_s, z45_min) VALUES (?,?,?,?) "
                    "ON CONFLICT(user_id, start_utc) DO UPDATE SET "
                    "duration_s=excluded.duration_s, z45_min=excluded.z45_min",
                    (user_id, r["start_utc"], r["duration_s"], r["z45_min"]),
                )

    return {
        "dry_run": dry_run,
        "daily_count": len(daily_rows),
        "daily_from": daily_rows[0]["day"] if daily_rows else None,
        "daily_to": daily_rows[-1]["day"] if daily_rows else None,
        "runs_count": len(run_rows),
        "runs_from": run_rows[0]["start_utc"][:10] if run_rows else None,
        "runs_to": run_rows[-1]["start_utc"][:10] if run_rows else None,
    }


def _fmt_range(lo: str | None, hi: str | None) -> str:
    return f"{lo} .. {hi}" if lo and hi else "none"


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Import WHOOP history into companion.db")
    ap.add_argument("--whoop-db", required=True, help="Path to whoop.db (opened read-only)")
    ap.add_argument("--db", required=True, help="Path to companion.db")
    ap.add_argument("--user", required=True, help="Target user_id in companion.db")
    ap.add_argument("--dry-run", action="store_true", help="Read and count without writing")
    args = ap.parse_args(argv)

    summary = import_whoop(args.whoop_db, args.db, args.user, dry_run=args.dry_run)
    tag = " (dry-run)" if summary["dry_run"] else ""
    print(f"whoop_daily: {summary['daily_count']} rows ({_fmt_range(summary['daily_from'], summary['daily_to'])}){tag}")
    print(f"whoop_runs: {summary['runs_count']} rows ({_fmt_range(summary['runs_from'], summary['runs_to'])}){tag}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
