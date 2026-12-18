import '../model/run_file.dart';
import '../run_mode.dart';
import 'effort_gate.dart';
import 'how_hard.dart';
import 'hr_zones.dart';
import 'true_pace.dart';

/// Heart-rate drift and aerobic efficiency (EF) of a steady easy run.
///
/// [HowHard] says nothing about an easy run (it returns null before it
/// measures drift), so this is its own result and never changes what HowHard
/// reports. It applies to a road run (free mode, not on a treadmill) of at
/// least [minRunMs] with heart rate on at least [HowHard.minCoverage] of it,
/// that was not hard ([VoEffortGate]) and stayed steady in zones 1-2: the
/// average HR is in zone 2 or below and no more than [maxZone3Share] of the
/// time was in zone 3 or above. A fallback max HR ([maxKnown] false) means
/// nothing can be called easy, so null.
///
/// - [driftPct]: the same half-split metres-per-beat maths as [HowHard]
///   (settled time after the first [HowHard.driftSkipRunM] metres, needs at
///   least [HowHard.minDriftMs]); how much less distance each beat bought in
///   the second half. Negative when the second half was more efficient.
/// - [ef]: true speed (m/min, hills and heat taken out by [factors]) divided
///   by the average HR over the same settled time. Higher is fitter; only
///   comparable with the runner's own earlier runs.
///
/// Null when any input is missing. Never shared with Health Supreme here.
class EasyRunDrift {
  const EasyRunDrift._({
    required this.driftPct,
    required this.ef,
    required this.avgHr,
    required this.minutes,
  });

  final int driftPct;
  final double ef;

  /// Average HR over the settled time, bpm.
  final int avgHr;

  /// Settled minutes the figures cover.
  final int minutes;

  static const int minRunMs = 20 * 60 * 1000;
  static const double maxZone3Share = 0.25;

  /// A longer gap between samples is not counted as time at either end.
  static const int _maxStepMs = 5000;

  static EasyRunDrift? of(
    RunFile run,
    RunMode mode, {
    required int maxHr,
    required bool maxKnown,
    required HrZones zones,
    TruePaceFactors factors = TruePaceFactors.none,
  }) {
    if (maxHr <= 0 || !maxKnown) return null;
    if (mode != RunMode.free || run.onTreadmill) return null;
    final steps = <({int ms, int hr, double metres, double at})>[];
    final s = run.samples;
    for (var i = 1; i < s.length; i++) {
      final a = s[i - 1], b = s[i];
      final hr = b.hr;
      if (hr == null || a.tMs < 0 || b.tMs > run.elapsedMs) continue;
      final ms = b.tMs - a.tMs;
      if (ms <= 0 || ms > _maxStepMs) continue;
      if (run.pauses.any((p) => b.tMs > p.t0Ms && a.tMs < p.t1Ms)) continue;
      steps.add((ms: ms, hr: hr, metres: b.distM - a.distM, at: b.distM));
    }
    var paused = 0;
    for (final p in run.pauses) {
      final lo = p.t0Ms > 0 ? p.t0Ms : 0;
      final hi = p.t1Ms < run.elapsedMs ? p.t1Ms : run.elapsedMs;
      if (hi > lo) paused += hi - lo;
    }
    var total = 0, beats = 0, z3up = 0, z45 = 0;
    for (final x in steps) {
      total += x.ms;
      beats += x.hr * x.ms;
      final zone = zones.zoneOf(x.hr);
      if (zone >= 3) z3up += x.ms;
      if (zone >= 4) z45 += x.ms;
    }
    final window = run.elapsedMs - paused;
    if (window <= 0 || total < HowHard.minCoverage * window) return null;
    if (total < minRunMs) return null;
    final mean = beats / total;
    final hard =
        mean >= VoEffortGate.hardHrFraction * maxHr ||
        z45 / total >= VoEffortGate.zoneShare;
    if (hard) return null;
    if (zones.zoneOf(mean) > 2 || z3up / total > maxZone3Share) return null;

    final settled = [
      for (final x in steps)
        if (x.at > HowHard.driftSkipRunM) x,
    ];
    final counted = settled.fold(0, (n, x) => n + x.ms);
    if (counted < HowHard.minDriftMs) return null;

    // Metres per beat, each half of the settled time (as HowHard).
    double? half(bool second) {
      var seen = 0, metres = 0.0, b = 0.0;
      for (final x in settled) {
        if ((seen >= counted / 2) == second) {
          metres += x.metres;
          b += x.hr * x.ms / 60000;
        }
        seen += x.ms;
      }
      return b > 0 && metres > 0 ? metres / b : null;
    }

    final first = half(false), second = half(true);
    if (first == null || second == null) return null;
    if (!first.isFinite || !second.isFinite) return null;
    final driftRaw = (first - second) / first * 100;
    if (!driftRaw.isFinite) return null;
    final drift = driftRaw.round();

    var metres = 0.0, hrMs = 0;
    for (final x in settled) {
      metres += x.metres;
      hrMs += x.hr * x.ms;
    }
    final avgHr = hrMs / counted;
    final minutes = counted / 60000;
    final combined = factors.combined;
    if (metres <= 0 || avgHr <= 0) return null;
    if (!combined.isFinite || combined <= 0) return null;
    // True pace = raw pace x combined, so true speed = raw speed / combined.
    final trueSpeed = metres / minutes / combined;
    final ef = trueSpeed / avgHr;
    if (!ef.isFinite) return null;
    return EasyRunDrift._(
      driftPct: drift,
      ef: ef,
      avgHr: avgHr.round(),
      minutes: minutes.round(),
    );
  }
}
