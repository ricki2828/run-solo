import '../model/run_file.dart';
import '../run_mode.dart';
import 'cooper_projection.dart';
import 'effort_gate.dart';
import 'hr_zones.dart';

/// How hard a test or hard effort really was, from the run's own heart rate.
/// It never changes a VO2 figure, a pace or a race time.
class HowHard {
  const HowHard._({
    required this.isTest,
    required this.percent,
    required this.ofReserve,
    required this.z4Seconds,
    required this.z5Seconds,
    required this.driftPct,
  });

  /// A 12-minute test: the figures cover its 12 minutes only.
  final bool isTest;

  /// Mean HR as a share of heart-rate reserve ([ofReserve]), else of max HR.
  final int percent;
  final bool ofReserve;
  final int z4Seconds;
  final int z5Seconds;

  /// How much less distance each heartbeat bought in the second half, after
  /// the warm-in ([driftSkipTestMs], else [driftSkipRunM]). Road runs only
  /// (free, goal, test); null for belt, trail, rep sessions, short runs.
  final int? driftPct;

  /// HR must cover this share of the window.
  static const double minCoverage = 0.8;
  static const int minDriftMs = 10 * 60 * 1000;

  /// Heart rate is still climbing at the start: not counted as drift.
  static const int driftSkipTestMs = 2 * 60 * 1000;
  static const double driftSkipRunM = 1000;

  /// A longer gap between samples is not counted as time at either end.
  static const int _maxStepMs = 5000;

  /// Null for a run that is neither a test nor hard (an average of
  /// [VoEffortGate.hardHrFraction] of max, or [VoEffortGate.zoneShare] of the
  /// time in zones 4-5), or without enough HR. [mode] is the mode the app
  /// shows the run as. [maxKnown] false (the app's fallback max HR) shows
  /// tests only: nothing else can be called hard against a made-up max.
  static HowHard? of(
    RunFile run,
    RunMode mode, {
    required int maxHr,
    required bool maxKnown,
    required HrZones zones,
    int? restingHr,
  }) {
    if (maxHr <= 0) return null;
    final isTest = mode == RunMode.cooper;
    final from = isTest ? CooperProjection.testStartMs(run) : 0;
    final to = isTest
        ? from + CooperProjection.testSeconds * 1000
        : run.elapsedMs;
    final steps = <({int t, int ms, int hr, double metres, double at})>[];
    final s = run.samples;
    for (var i = 1; i < s.length; i++) {
      final a = s[i - 1], b = s[i];
      final hr = b.hr;
      if (hr == null || a.tMs < from || b.tMs > to) continue;
      final ms = b.tMs - a.tMs;
      if (ms <= 0 || ms > _maxStepMs) continue;
      if (run.pauses.any((p) => b.tMs > p.t0Ms && a.tMs < p.t1Ms)) continue;
      steps.add((
        t: b.tMs,
        ms: ms,
        hr: hr,
        metres: b.distM - a.distM,
        at: b.distM,
      ));
    }
    var paused = 0;
    for (final p in run.pauses) {
      final lo = p.t0Ms > from ? p.t0Ms : from;
      final hi = p.t1Ms < to ? p.t1Ms : to;
      if (hi > lo) paused += hi - lo;
    }
    var total = 0, beats = 0, z4 = 0, z5 = 0;
    for (final x in steps) {
      total += x.ms;
      beats += x.hr * x.ms;
      final zone = zones.zoneOf(x.hr);
      if (zone == 4) z4 += x.ms;
      if (zone == 5) z5 += x.ms;
    }
    final window = to - from - paused;
    if (window <= 0 || total < minCoverage * window) return null;
    final mean = beats / total;
    if (!isTest) {
      final hard =
          maxKnown &&
          (mean >= VoEffortGate.hardHrFraction * maxHr ||
              (z4 + z5) / total >= VoEffortGate.zoneShare);
      if (!hard) return null;
    }
    final reserve = restingHr != null && restingHr > 0 && restingHr < maxHr;
    final share = reserve
        ? (mean - restingHr) / (maxHr - restingHr)
        : mean / maxHr;

    int? drift;
    final road =
        !run.onTreadmill &&
        (mode == RunMode.free ||
            mode == RunMode.cooper ||
            (mode == RunMode.intervals && run.session?.isGoal == true));
    if (road && total >= minDriftMs) {
      final settled = [
        for (final x in steps)
          if (isTest ? x.t > from + driftSkipTestMs : x.at > driftSkipRunM) x,
      ];
      final counted = settled.fold(0, (n, x) => n + x.ms);
      // Metres per beat, each half of the settled time.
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
      if (first != null && second != null) {
        drift = ((first - second) / first * 100).round();
      }
    }
    return HowHard._(
      isTest: isTest,
      percent: (share * 100).round().clamp(0, 100),
      ofReserve: reserve,
      z4Seconds: (z4 / 1000).round(),
      z5Seconds: (z5 / 1000).round(),
      driftPct: drift,
    );
  }
}
