#!/usr/bin/env python3
"""Backfill Health Age v3 rows from stored server data and imported WHOOP history.

    python3 scripts/backfill_health_age.py --db PATH --user ID --from YYYY-MM-DD [--dry-run]

Computes formula_v=3 for each local day from --from through yesterday that does not yet have a v3 row.
- Gates: need_profile, need_vo2 (vo2_as_of <= day) and need_run apply; need_answers does not block backfill
  (missing habit factors stay missing).
- Nights: WHOOP nights (whoop_daily) are used only for days without a band night row (overlay_measured),
  and no window (7 nights, 28 nights, or HRV 7+28) ever mixes sources: use band if it meets the minimum
  by itself, else WHOOP by itself, else missing.
- Runs: whoop_runs enter the 28-day window only when no real server run overlaps them in time.
- Marking: every factor entry in factors_json gets `"backfill": true`. Days whose inputs came fully from
  server data (no whoop_daily, no whoop_runs) and passed all normal gates (including need_answers) get
  estimated=0; all other backfilled days get estimated=1.
- Undo: DELETE FROM health_age_daily WHERE formula_v = 3. v1/v2 rows are never touched.

Prints counts and date ranges only — never any health values.
"""
from __future__ import annotations

import argparse
import json
import os
import sys
from datetime import date, datetime, timedelta
from statistics import median
from typing import Any, Mapping, Sequence

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))

from companion import db  # noqa: E402
from companion import health_age as ha  # noqa: E402
from companion.timeutil import UTC, iso, now_utc, parse_iso, to_local, zone  # noqa: E402


def _backfill_measured_factors(
    band_rows: Sequence[Mapping[str, Any]],
    whoop_rows: Sequence[Mapping[str, Any]],
    day: date,
    strength_per_week: float | None,
) -> tuple[list[dict[str, Any]], bool]:
    """Compute the six measured factors without ever mixing band and WHOOP within a window.

    Returns (factors, used_whoop).
    """
    band_days = ha.merge_nights(band_rows)
    band_night_days = {
        r["day"]
        for r in band_rows
        if any(r[k] is not None for k in ("rhr", "hrv_ms", "sleep_min", "sleep_mid_min"))
    }
    whoop_by_day = {r["day"]: r for r in whoop_rows if r["day"] not in band_night_days}

    def band_win(field: str, first: int, last: int, *, covered: bool = True) -> list[float]:
        out: list[float] = []
        for k in range(first, last + 1):
            d = band_days.get((day - timedelta(days=k)).isoformat(), {})
            if field in d and (not covered or (d.get(f"{field}_cov") or 0) >= ha.MIN_COVERAGE):
                out.append(float(d[field]))
        return out

    def whoop_win(field: str, first: int, last: int, *, positive_sleep: bool = False) -> list[float]:
        out: list[float] = []
        for k in range(first, last + 1):
            w = whoop_by_day.get((day - timedelta(days=k)).isoformat())
            if w is None or w.get(field) is None:
                continue
            if positive_sleep:
                smin = w.get("sleep_min")
                if smin is not None and float(smin) <= 0:
                    continue
                if field == "sleep_min" and float(w[field]) <= 0:
                    continue
            out.append(float(w[field]))
        return out

    used_whoop = False

    # rhr: 4 of 7 nights [0..6]
    b_rhr = band_win("rhr", 0, 6, covered=True)
    if len(b_rhr) >= 4:
        rhr_val: float | None = sum(b_rhr) / len(b_rhr)
    else:
        w_rhr = whoop_win("rhr", 0, 6)
        if len(w_rhr) >= 4:
            rhr_val = sum(w_rhr) / len(w_rhr)
            used_whoop = True
        else:
            rhr_val = None

    # hrv: 4 of 7 nights [0..6] AND 14 of 28 baseline nights [7..34], both from the same source
    b_h7 = band_win("hrv_ms", 0, 6, covered=True)
    b_h28 = band_win("hrv_ms", 7, 34, covered=True)
    if len(b_h7) >= 4 and len(b_h28) >= ha.HRV_BASELINE_MIN:
        med = median(b_h28)
        hrv_ratio: float | None = (sum(b_h7) / len(b_h7)) / med if med > 0 else None
    else:
        w_h7 = whoop_win("hrv_ms", 0, 6)
        w_h28 = whoop_win("hrv_ms", 7, 34)
        if len(w_h7) >= 4 and len(w_h28) >= ha.HRV_BASELINE_MIN:
            med = median(w_h28)
            if med > 0:
                hrv_ratio = (sum(w_h7) / len(w_h7)) / med
                used_whoop = True
            else:
                hrv_ratio = None
        else:
            hrv_ratio = None

    # sleep_dur: 4 of 7 nights [0..6]
    b_sd = band_win("sleep_min", 0, 6, covered=True)
    if len(b_sd) >= 4:
        sdur_val: float | None = sum(b_sd) / len(b_sd)
    else:
        w_sd = whoop_win("sleep_min", 0, 6, positive_sleep=True)
        if len(w_sd) >= 4:
            sdur_val = sum(w_sd) / len(w_sd)
            used_whoop = True
        else:
            sdur_val = None

    # sleep_reg: 14 of 28 nights [0..27]
    b_sr = band_win("sleep_mid_min", 0, 27, covered=True)
    if len(b_sr) >= 14:
        sreg_val: float | None = ha._circular_sd_min(b_sr)
    else:
        w_sr = whoop_win("sleep_mid_min", 0, 27, positive_sleep=True)
        if len(w_sr) >= 14:
            sreg_val = ha._circular_sd_min(w_sr)
            used_whoop = True
        else:
            sreg_val = None

    # steps: 4 of 7 days [1..7], server band/HC only
    b_st = band_win("steps", 1, 7, covered=False)
    steps_val: float | None = sum(b_st) / len(b_st) if len(b_st) >= 4 else None

    factors = [
        ha._measured("rhr", rhr_val),
        ha._measured("hrv", hrv_ratio),
        ha._measured("sleep_dur", sdur_val),
        ha._measured("sleep_reg", sreg_val),
        ha._measured("steps", steps_val),
        ha._measured("strength", strength_per_week),
    ]
    return factors, used_whoop


def _runs_overlap(a_start: datetime, a_end: datetime, b_start: datetime, b_end: datetime) -> bool:
    return a_start <= b_end and b_start <= a_end


def _effective_profile(
    prof: Mapping[str, Any] | None,
    vo2_history: Sequence[tuple[str, float]],
    day_iso: str,
) -> dict[str, Any] | None:
    """Return profile with the latest VO2 whose as_of <= day_iso (or None for vo2 if none exists on/before day)."""
    if prof is None:
        return None
    best_as_of: str | None = None
    best_vo2: float | None = None
    if prof.get("vo2") is not None and prof.get("vo2_as_of") is not None and prof["vo2_as_of"] <= day_iso:
        best_as_of = prof["vo2_as_of"]
        best_vo2 = float(prof["vo2"])
    for v_day, v_val in vo2_history:
        if v_day <= day_iso and (best_as_of is None or v_day > best_as_of):
            best_as_of = v_day
            best_vo2 = v_val
    return {
        "birth_year": prof.get("birth_year"),
        "sex": prof.get("sex"),
        "vo2": best_vo2,
        "vo2_method": prof.get("vo2_method") if best_vo2 is not None else None,
        "vo2_as_of": best_as_of,
    }


def backfill(
    db_path: str,
    user_id: str,
    from_day: date,
    *,
    dry_run: bool = False,
    now: datetime | None = None,
) -> dict[str, Any]:
    """Compute and store v3 rows from `from_day` through yesterday. Returns counts and date ranges only."""
    now = now or now_utc()
    if not dry_run:
        db.init(db_path)

    with db.ro(db_path) as c:
        u = c.execute("SELECT zone_id FROM users WHERE id=?", (user_id,)).fetchone()
        if u is None:
            raise ValueError(f"unknown user_id: {user_id}")
        zone_id = u["zone_id"]
        tz = zone(zone_id)
        today = to_local(now, zone_id).date()
        yesterday = today - timedelta(days=1)

        existing_v3 = {
            r["local_date"]
            for r in c.execute(
                "SELECT local_date FROM health_age_daily WHERE user_id=? AND formula_v=?",
                (user_id, ha.FORMULA_V),
            )
        }
        prof_row = c.execute(
            "SELECT birth_year, sex, vo2, vo2_method, vo2_as_of FROM overlay_profile WHERE user_id=?",
            (user_id,),
        ).fetchone()
        prof = dict(prof_row) if prof_row else None

        vo2_history = [
            (r["day"], float(r["value"]))
            for r in c.execute(
                "SELECT day, value FROM overlay_vitals WHERE user_id=? AND metric='vo2' AND value IS NOT NULL ORDER BY day",
                (user_id,),
            )
        ]

        # Preload habits, server runs, whoop_runs, band nights, whoop nights, gym starts
        all_habits = [
            dict(r)
            for r in c.execute(
                "SELECT day, row, value FROM daily_habits WHERE user_id=? AND value<>'cleared'",
                (user_id,),
            )
        ]
        all_server_runs: list[dict[str, Any]] = []
        for r in c.execute(
            "SELECT type, duration_s, zone_min, start_utc, end_utc, zone_id FROM runs "
            "WHERE user_id=? AND COALESCE(real_upload, 1)=1",
            (user_id,),
        ):
            s_dt = parse_iso(r["start_utc"])
            e_dt = parse_iso(r["end_utc"]) if r["end_utc"] else s_dt + timedelta(seconds=r["duration_s"] or 0)
            all_server_runs.append({**dict(r), "_start": s_dt, "_end": e_dt})

        tables = {r[0] for r in c.execute("SELECT name FROM sqlite_master WHERE type='table'")}

        all_whoop_runs: list[dict[str, Any]] = []
        if "whoop_runs" in tables:
            for r in c.execute(
                "SELECT start_utc, duration_s, z45_min FROM whoop_runs WHERE user_id=?",
                (user_id,),
            ):
                s_dt = parse_iso(r["start_utc"])
                e_dt = s_dt + timedelta(seconds=float(r["duration_s"] or 0))
                all_whoop_runs.append({
                    "duration_s": float(r["duration_s"]),
                    "zone_min": {"z4": float(r["z45_min"])} if r["z45_min"] is not None else None,
                    "_start": s_dt,
                    "_end": e_dt,
                })

        all_band = [
            dict(r)
            for r in c.execute(
                "SELECT day, source, rhr, hrv_ms, sleep_min, sleep_mid_min, steps, coverage_pct FROM overlay_measured "
                "WHERE user_id=?",
                (user_id,),
            )
        ]
        all_whoop_daily = (
            [
                dict(r)
                for r in c.execute(
                    "SELECT day, rhr, hrv_ms, sleep_min, sleep_mid_min FROM whoop_daily WHERE user_id=?",
                    (user_id,),
                )
            ]
            if "whoop_daily" in tables
            else []
        )
        all_gym_starts = [
            parse_iso(r["start_utc"])
            for r in c.execute(
                "SELECT start_utc FROM overlay_activities WHERE user_id=? AND kind='gym' AND deleted_at IS NULL "
                "AND start_utc IS NOT NULL",
                (user_id,),
            )
        ]

    # Pre-filter whoop_runs that overlap any real server run (overlap is time-intrinsic, independent of day)
    clean_whoop_runs = [
        w
        for w in all_whoop_runs
        if not any(_runs_overlap(w["_start"], w["_end"], sr["_start"], sr["_end"]) for sr in all_server_runs)
    ]

    to_insert: list[tuple[Any, ...]] = []
    skipped_existing = 0
    skipped_gates = 0
    exact_count = 0
    estimated_count = 0
    written_days: list[str] = []
    stamp = iso(now)

    d = from_day
    while d <= yesterday:
        day_iso = d.isoformat()
        if day_iso in existing_v3:
            skipped_existing += 1
            d += timedelta(days=1)
            continue

        day_prof = _effective_profile(prof, vo2_history, day_iso)
        ref = ha.chrono_age_and_referent(day_prof, d)
        if ref is None or day_prof is None or day_prof.get("vo2") is None or day_prof.get("vo2_as_of") is None:
            skipped_gates += 1
            d += timedelta(days=1)
            continue
        chrono, referent = ref

        as_of = datetime(d.year, d.month, d.day, 23, 59, 59, tzinfo=tz).astimezone(UTC)
        win_lo = as_of - timedelta(days=ha.WINDOW_DAYS)

        srv_runs = [r for r in all_server_runs if win_lo <= r["_start"] <= as_of]
        w_runs = [r for r in clean_whoop_runs if win_lo <= r["_start"] <= as_of]
        runs = [*srv_runs, *w_runs]
        if not runs:
            skipped_gates += 1
            d += timedelta(days=1)
            continue

        hab_lo = (d - timedelta(days=ha.WINDOW_DAYS)).isoformat()
        hab_hi = (d - timedelta(days=1)).isoformat()
        habits = [r for r in all_habits if hab_lo <= r["day"] <= hab_hi]
        last7 = {(d - timedelta(days=k)).isoformat() for k in range(1, 8)}
        habits_7 = [r for r in habits if r["day"] in last7]

        night_lo = (d - timedelta(days=34)).isoformat()
        band_win_rows = [r for r in all_band if night_lo <= r["day"] <= day_iso]
        whoop_win_rows = [r for r in all_whoop_daily if night_lo <= r["day"] <= day_iso]
        strength = ha.strength_rate(all_gym_starts, as_of)

        z13, z45 = ha.zone_factors(runs)
        factors: list[dict[str, Any]] = [ha.vo2_factor(day_prof, referent, d), z13, z45, *ha.habit_factors(habits)]
        used_whoop_nights = False
        if band_win_rows or whoop_win_rows or strength is not None:
            extra, used_whoop_nights = _backfill_measured_factors(band_win_rows, whoop_win_rows, d, strength)
            if any(f["key"] == "sleep_dur" and f["years"] is not None for f in extra):
                factors = [f for f in factors if f["key"] != "sleep"]
            factors += extra

        offset = ha.combine(factors)
        offset_y = round(offset, 2)
        health_age = round(chrono + offset, 1)
        factors_out = [
            {**ha.with_source({**f, "years": None if f["years"] is None else round(f["years"], 2)}), "backfill": True}
            for f in factors
        ]

        normal_why = ha.gates(day_prof, habits_7, srv_runs, d)
        used_whoop = used_whoop_nights or bool(w_runs)
        is_estimated = 0 if (not normal_why and not used_whoop) else 1
        if is_estimated:
            estimated_count += 1
        else:
            exact_count += 1
        written_days.append(day_iso)
        to_insert.append((
            user_id,
            day_iso,
            ha.FORMULA_V,
            chrono,
            offset_y,
            health_age,
            json.dumps(factors_out, separators=(",", ":")),
            stamp,
            is_estimated,
        ))
        d += timedelta(days=1)

    if not dry_run and to_insert:
        with db.tx(db_path) as c:
            c.executemany(
                "INSERT OR IGNORE INTO health_age_daily "
                "(user_id, local_date, formula_v, chrono_age, offset_y, health_age, factors_json, computed_at, estimated) "
                "VALUES (?,?,?,?,?,?,?,?,?)",
                to_insert,
            )

    return {
        "dry_run": dry_run,
        "written": len(to_insert),
        "exact": exact_count,
        "estimated": estimated_count,
        "skipped_existing": skipped_existing,
        "skipped_gates": skipped_gates,
        "from_day": written_days[0] if written_days else None,
        "to_day": written_days[-1] if written_days else None,
    }


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Backfill Health Age v3 rows")
    ap.add_argument("--db", required=True, help="Path to companion.db")
    ap.add_argument("--user", required=True, help="Target user_id in companion.db")
    ap.add_argument("--from", dest="from_day", required=True, help="First local day to backfill (YYYY-MM-DD)")
    ap.add_argument("--dry-run", action="store_true", help="Compute and report counts without writing")
    args = ap.parse_args(argv)

    summary = backfill(args.db, args.user, date.fromisoformat(args.from_day), dry_run=args.dry_run)
    tag = " (dry-run)" if summary["dry_run"] else ""
    rng = f"{summary['from_day']} .. {summary['to_day']}" if summary["from_day"] else "none"
    print(
        f"health_age v{ha.FORMULA_V}: {summary['written']} rows "
        f"(exact={summary['exact']}, estimated={summary['estimated']}, "
        f"skipped_existing={summary['skipped_existing']}, skipped_gates={summary['skipped_gates']}) "
        f"({rng}){tag}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
