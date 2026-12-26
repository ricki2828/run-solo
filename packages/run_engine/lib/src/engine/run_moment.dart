import 'dart:math' as math;

import 'coach_report.dart';
import 'constants.dart';
import 'easy_run_drift.dart';
import 'elevation.dart';
import 'run_clock.dart';

enum RunMomentKind {
  /// The second half stayed at one pace, not measurably slower than the first.
  held,

  /// Most of a steady easy run was in zones 1 and 2, with little drift.
  easy,

  /// Every split of the second half beat the first half's average.
  faster,
}

/// The one good thing a free run's own numbers prove, or nothing.
///
/// A forced compliment feels false, so every rule here is narrow and [of] is
/// null when a run is short, its GPS was weak, recording stopped, or the
/// pace can be explained by a rest or a downhill. A run without a usable
/// heart rate can still have its pace named: then [avgHr] is null.
class RunMoment {
  const RunMoment._({
    required this.kind,
    required this.from,
    required this.to,
    this.paceSecPerKm,
    this.beforeSecPerKm,
    this.avgHr,
    this.zone,
    this.easySeconds,
    this.driftPct,
  });

  final RunMomentKind kind;

  /// The splits that prove it: indices into the full splits, [to] included.
  final int from;
  final int to;

  /// Average moving pace over them (held, faster).
  final double? paceSecPerKm;

  /// The first half's (faster).
  final double? beforeSecPerKm;

  /// Average over them, when each one has a heart rate.
  final int? avgHr;

  /// The zone all of them were mostly in; null when they differ, or when the
  /// max heart rate is only a default.
  final int? zone;

  /// Time in zones 1 and 2 (easy).
  final int? easySeconds;

  /// [EasyRunDrift.driftPct] (easy).
  final int? driftPct;

  /// Two splits a half: under this a half is one number.
  static const int minSplits = 4;
  static const int minMovingMs = 20 * 60 * 1000;

  /// Paces nearer than this are the same: phone GPS is 5 to 10 s/km off.
  static const double noiseSecPerKm = 10;

  /// More than this over the second half is a rising heart rate.
  static const int maxHrRise = 5;

  /// Standing longer than this share of the second half is a rest.
  static const double maxPausedShare = 0.1;

  /// A second half that drops more than this was helped by the hill.
  static const double maxDropM = 10;

  static const double minEasyShare = 0.8;
  static const int maxDriftPct = 5;

  /// [splits] are [RunClock.splits]; [climbs] the same units' climbs, null
  /// without elevation. [maxKnown] is false while the max heart rate is only
  /// a default, so no zone can be named. [zoneSeconds] are
  /// [RunClock.zoneSeconds]. [halfFade] is [CoachReporter.halfFade]: when the
  /// coach calls the run a fade, its pace is not praised here.
  static RunMoment? of({
    required RunClock clock,
    required List<UnitSplit> splits,
    required double gpsQuality,
    required bool maxKnown,
    required List<int> zoneSeconds,
    List<Climb>? climbs,
    EasyRunDrift? drift,
    double? halfFade,
  }) {
    final full = [
      for (final s in splits)
        if (s.full) s,
    ];
    if (full.length < minSplits || clock.movingMs < minMovingMs) return null;
    if (gpsQuality < const EngineConstants().noisyQualityBelow) return null;
    if (clock.seconds.gap > 0) return null;
    if (full.any((s) => s.movingPaceSecPerKm == null)) return null;

    final half = full.length ~/ 2;
    final first = full.sublist(0, half);
    final from = full.length - half;
    final second = full.sublist(from);
    final before = _pace(first), after = _pace(second);
    final paces = [for (final s in second) s.movingPaceSecPerKm!];
    final spread = paces.reduce(math.max) - paces.reduce(math.min);
    final moving = second.fold(0, (a, s) => a + s.movingMs);
    final paused = second.fold(0, (a, s) => a + s.pausedMs);
    final rested = paused > moving * maxPausedShare;
    final drop = climbs == null || climbs.length < full.length
        ? null
        : climbs
              .sublist(from, full.length)
              .fold(0.0, (a, c) => a + c.descentM - c.ascentM);
    final downhill = drop != null && drop > maxDropM;
    final hr = second.every((s) => s.avgHr != null)
        ? [for (final s in second) s.avgHr!]
        : null;
    final rise = hr == null ? 0 : hr.reduce(math.max) - hr.first;
    int? avgHr() => hr == null
        ? null
        : (second.fold(0.0, (a, s) => a + s.avgHr! * s.movingMs) / moving)
              .round();
    final zones = {for (final s in second) s.zone};
    final zone = maxKnown && zones.length == 1 ? zones.single : null;

    final faded = halfFade != null && halfFade >= CoachReporter.fadeAt;

    if (!rested &&
        !faded &&
        !downhill &&
        spread <= noiseSecPerKm &&
        after <= before + noiseSecPerKm &&
        // Not what the coach would call a fade, on a run too short for its own.
        after < before * (1 + CoachReporter.fadeAt) &&
        rise <= maxHrRise) {
      return RunMoment._(
        kind: RunMomentKind.held,
        from: from,
        to: full.length - 1,
        paceSecPerKm: after,
        avgHr: avgHr(),
        zone: zone,
      );
    }
    final easy = zoneSeconds[1] + zoneSeconds[2];
    if (maxKnown &&
        drift != null &&
        drift.driftPct.abs() <= maxDriftPct &&
        easy >= clock.seconds.moving * minEasyShare) {
      return RunMoment._(
        kind: RunMomentKind.easy,
        from: 0,
        to: full.length - 1,
        easySeconds: easy,
        driftPct: drift.driftPct,
      );
    }
    // Faster needs to know there was no hill in it.
    if (!rested &&
        !faded &&
        drop != null &&
        !downhill &&
        before - after >= noiseSecPerKm &&
        paces.every((p) => p < before)) {
      return RunMoment._(
        kind: RunMomentKind.faster,
        from: from,
        to: full.length - 1,
        paceSecPerKm: after,
        beforeSecPerKm: before,
        avgHr: avgHr(),
        zone: zone,
      );
    }
    return null;
  }

  static double _pace(List<UnitSplit> s) =>
      s.fold(0, (a, x) => a + x.movingMs) /
      s.fold(0.0, (a, x) => a + x.distanceM - x.offM);
}
