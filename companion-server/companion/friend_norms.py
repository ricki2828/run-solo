"""FRIEND 2022 treadmill VO2peak norms, a Python port of run_engine's FriendFitnessNorms + PercentileCurve.

Kaminsky et al., Mayo Clin Proc. 2022;97(2):285-293, Table 3 (treadmill, RER >= 1.0). ml/kg/min. Rows: percentiles 10..90;
columns: age decades 20-29 .. 80-89. The shared fixture tests/fixtures/friend_norms_cases.json pins this port to the Dart one
(packages/run_engine/lib/src/engine/friend_fitness_norms.dart, percentile_curve.dart), so the two cannot drift.

Dart rounds half away from zero; Python's round() is banker's rounding, so `_dart_round` is used throughout.
"""
from __future__ import annotations

import math

MEN = (
    (28.6, 24.9, 22.1, 18.6, 15.8, 13.6, 12.9),
    (35.2, 29.8, 26.7, 22.2, 18.5, 15.9, 14.8),
    (40.0, 33.5, 29.7, 24.5, 20.7, 17.3, 16.1),
    (43.6, 37.0, 32.4, 26.9, 22.8, 19.1, 16.6),
    (46.5, 39.7, 35.3, 29.2, 24.6, 20.6, 17.6),
    (49.0, 43.4, 37.9, 31.8, 26.5, 22.2, 18.4),
    (51.9, 46.4, 40.9, 34.3, 28.7, 23.8, 20.0),
    (54.5, 50.0, 45.2, 38.3, 32.0, 25.9, 21.4),
    (58.6, 55.5, 50.8, 43.4, 37.1, 29.4, 22.8),
)
WOMEN = (
    (22.5, 18.6, 17.2, 16.5, 13.4, 12.3, 11.4),
    (27.2, 21.9, 19.7, 18.5, 15.4, 14.0, 12.6),
    (30.8, 24.2, 21.8, 20.1, 17.0, 15.2, 13.7),
    (34.0, 26.4, 23.9, 21.5, 18.3, 16.2, 14.7),
    (36.6, 28.3, 25.7, 22.9, 19.6, 17.2, 15.4),
    (39.0, 31.0, 27.7, 24.6, 20.9, 18.3, 16.0),
    (41.8, 33.6, 30.0, 26.3, 22.4, 19.6, 17.3),
    (44.8, 37.0, 33.0, 28.4, 24.3, 20.8, 18.4),
    (49.0, 42.1, 37.8, 32.4, 27.3, 22.8, 20.8),
)
_Z = (-1.2815515655446004, -0.8416212335729143, -0.5244005101, -0.2533471031, 0.0,
      0.2533471031, 0.5244005101, 0.8416212335729143, 1.2815515655446004)
DECADE_MIDPOINTS = (25, 35, 45, 55, 65, 75, 85)


def _dart_round(x: float) -> int:
    return int(math.floor(x + 0.5)) if x >= 0 else -int(math.floor(-x + 0.5))


def _phi(z: float) -> float:
    """Standard normal CDF (Abramowitz-Stegun 7.1.26 erf), as the Dart port."""
    x = abs(z) / math.sqrt(2)
    t = 1 / (1 + 0.3275911 * x)
    poly = ((((1.061405429 * t - 1.453152027) * t + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t
    erf = 1 - poly * math.exp(-x * x)
    return 0.5 * (1 + erf) if z >= 0 else 0.5 * (1 - erf)


def _slope(y, idx, anchor) -> float:
    num = den = 0.0
    for i in idx:
        dz = _Z[i] - _Z[anchor]
        num += dz * (y[i] - y[anchor])
        den += dz * dz
    s = num / den
    return s if s > 1e-9 else 1e-9


class PercentileCurve:
    def __init__(self, ys):
        assert len(ys) == 9
        self.ys = tuple(ys)
        self.sigma_low = _slope(self.ys, (0, 1, 2), 0)
        self.sigma_high = _slope(self.ys, (6, 7, 8), 8)

    def at(self, y: float) -> tuple[int, bool] | None:
        """(percentile 1..99, extrapolated) or None when y is not finite."""
        if not math.isfinite(y):
            return None
        ys = self.ys
        if y < ys[0]:
            return _tail(_Z[0] + (y - ys[0]) / self.sigma_low), True
        if y > ys[-1]:
            return _tail(_Z[-1] + (y - ys[-1]) / self.sigma_high), True
        for i in range(8):
            lo, hi = ys[i], ys[i + 1]
            if y <= hi:
                frac = 0 if hi == lo else (y - lo) / (hi - lo)
                return _dart_round((10 + i * 10 + frac * 10) / 5) * 5, False
        return 90, False


def _tail(z: float) -> int:
    return min(max(_dart_round(_phi(z) * 100), 1), 99)


_MEN_CURVES = [PercentileCurve([r[c] for r in MEN]) for c in range(7)]
_WOMEN_CURVES = [PercentileCurve([r[c] for r in WOMEN]) for c in range(7)]


def estimate(vdot: float, age: int, *, female: bool) -> tuple[int, bool] | None:
    """FriendFitnessNorms.estimate: (percentile, extrapolated), None outside ages 20-89 or a non-finite value."""
    if not math.isfinite(vdot) or age < 20 or age > 89:
        return None
    return (_WOMEN_CURVES if female else _MEN_CURVES)[(age - 20) // 10].at(vdot)


def p50(age: float, *, female: bool) -> float:
    """The 50th percentile VO2peak for an age, interpolated linearly between decade midpoints (25, 35 ... 85) and held flat
    outside them (Health Age referent, eng-review fitness-overlay-p1)."""
    row = (WOMEN if female else MEN)[4]
    if age <= DECADE_MIDPOINTS[0]:
        return row[0]
    if age >= DECADE_MIDPOINTS[-1]:
        return row[-1]
    i = int((age - 25) // 10)
    lo_age = DECADE_MIDPOINTS[i]
    frac = (age - lo_age) / 10
    return row[i] + (row[i + 1] - row[i]) * frac
