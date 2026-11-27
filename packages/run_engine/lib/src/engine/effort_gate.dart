/// Heart rate over one stretch of a run, [ms] long (a km, or the part of a
/// km that overlaps a best-effort window).
class HrSpan {
  const HrSpan(this.hr, this.ms);
  final double hr;
  final int ms;

  /// The spans of a whole run: one per km that has HR. [kmHr] and
  /// [fromStartSplitsMs] are `LiveFigures.kmHr` and
  /// `RunBestEfforts.fromStartSplitsMs` (same length, km k covers
  /// `[splits[k-1], splits[k])`). With [fromMs] and [toMs] only the part of
  /// each km inside that window of the run's clock is kept, which is how a
  /// best-effort window gets its zone share. Approximate at the edges: the
  /// splits are on the moving clock, a window on the run's clock.
  static List<HrSpan> of(
    List<double?> kmHr,
    List<int> fromStartSplitsMs, {
    int? fromMs,
    int? toMs,
  }) {
    final out = <HrSpan>[];
    final n = kmHr.length < fromStartSplitsMs.length
        ? kmHr.length
        : fromStartSplitsMs.length;
    for (var k = 0; k < n; k++) {
      final hr = kmHr[k];
      if (hr == null) continue;
      final a = k == 0 ? 0 : fromStartSplitsMs[k - 1];
      final b = fromStartSplitsMs[k];
      final lo = fromMs != null && fromMs > a ? fromMs : a;
      final hi = toMs != null && toMs < b ? toMs : b;
      if (hi > lo) out.add(HrSpan(hr, hi - lo));
    }
    return out;
  }
}

/// The runner's heart-rate yardsticks for the effort gate.
class EffortHr {
  /// [maxHr] null (or not positive) = no usable max HR, such as the default
  /// the app falls back to with no typed max and no age: every run is then
  /// judged as a run without HR. [zone4Bpm] is the runner's own zone 4 floor
  /// (`HrZones`), default 80% of max.
  const EffortHr(this.maxHr, {this.zone4Bpm});

  /// No HR judgement.
  static const EffortHr none = EffortHr(null);

  final double? maxHr;
  final double? zone4Bpm;

  bool get usable => maxHr != null && maxHr! > 0;

  double get zone4Floor => zone4Bpm ?? maxHr! * VoEffortGate.zone4From;

  @override
  bool operator ==(Object other) =>
      other is EffortHr && other.maxHr == maxHr && other.zone4Bpm == zone4Bpm;

  @override
  int get hashCode => Object.hash(maxHr, zone4Bpm);
}

/// One VO2 reading offered to [VoEffortGate].
abstract interface class EffortEvidence {
  DateTime get date;

  /// The reading, ml/kg/min (a VDOT for a run, the prime figure for Cooper).
  double get vdotValue;

  /// A Cooper test, or a session the app already scores as hard: always
  /// counts.
  bool get cooper;

  /// Mean HR over the counted stretch when the engine kept one (a
  /// best-effort window); null otherwise.
  double? get avgHr;

  /// HR over the counted stretch by km (see [HrSpan.of]); empty without HR.
  List<HrSpan> get hrSpans;
}

/// Why a reading did not count.
enum EffortVerdict {
  counts,

  /// HR says easy, or no HR and clearly below a recent hard reading.
  easy,

  /// No HR (or no usable max HR) and no hard reading in the prior 42 days to
  /// compare with.
  noReference,
}

/// Which runs may set VO2 (26-Nov: "if I'm just doing a pretty cruisey run,
/// don't count that as my new VO2 max").
///
/// Daniels-Gilbert VDOT assumes a race effort, so an easy run reads low and
/// is not evidence of fitness. A Cooper test always counts. Anything else
/// counts only as a hard effort:
///
/// - With HR: the counted stretch's average HR is at least [hardHrFraction]
///   of max HR, or at least [zoneShare] of its time is in zones 4-5 (at or
///   above the runner's zone 4 floor, [EffortHr.zone4Floor]).
/// - Without HR (or without a usable max HR): the VDOT is within [vdotSlack]
///   of the best qualifying reading (a Cooper test or a hard-HR run) in the
///   [referenceDays] before it, so it can confirm or raise the figure but
///   never drag it down with an easy jog. With no such reading it does not
///   count.
///
/// Data used: a best-effort window carries its own average HR
/// (`BestEffort.avgHr`) and the km HR overlapping it; a whole-run or Trail
/// reading carries every km's HR (`LiveFigures.kmHr`), its average being the
/// time-weighted mean of those.
abstract final class VoEffortGate {
  /// VDOT is calibrated on race efforts, roughly 85-88% of max HR for 5K to
  /// half marathon; the low end of that band is the cut-off.
  static const double hardHrFraction = 0.85;

  /// Share of the stretch in zones 4-5 that also makes it hard.
  static const double zoneShare = 0.5;

  /// Default lower bound of zone 4 as a fraction of max HR (the runner's
  /// own zones replace it through [EffortHr.zone4Bpm]).
  static const double zone4From = 0.80;

  /// A no-HR run counts when this close (VDOT points) to the best
  /// qualifying reading in the reference window.
  static const double vdotSlack = 3.0;

  /// A whole-run reading's HR spans must cover at least this share of the
  /// run's time, or the run is judged as one without HR: the per-km HR is
  /// cut at the first pause or gap, and a prefix would be the warm-up.
  static const double minHrCoverage = 0.8;

  /// [spans] when they cover [minHrCoverage] of [runMs], else none.
  static List<HrSpan> covering(List<HrSpan> spans, int runMs) {
    var ms = 0;
    for (final s in spans) {
      ms += s.ms;
    }
    return runMs > 0 && ms >= minHrCoverage * runMs ? spans : const [];
  }

  /// Trailing days, ending at the run, searched for the best qualifying
  /// reading (the headline window).
  static const int referenceDays = 42;

  /// The stretch's average HR: the window figure, else the time-weighted
  /// mean of its spans; null with no HR.
  static double? avgHrOf(EffortEvidence e) {
    if (e.avgHr != null) return e.avgHr;
    var ms = 0, sum = 0.0;
    for (final s in e.hrSpans) {
      ms += s.ms;
      sum += s.hr * s.ms;
    }
    return ms == 0 ? null : sum / ms;
  }

  /// Hard by HR: true or false when there is HR and a usable max, null
  /// otherwise (judge it as a run without HR).
  static bool? hardByHr(EffortEvidence e, EffortHr hr) {
    if (!hr.usable) return null;
    final avg = avgHrOf(e);
    if (avg == null) return null;
    if (avg >= hardHrFraction * hr.maxHr!) return true;
    var total = 0, hard = 0;
    for (final s in e.hrSpans) {
      total += s.ms;
      if (s.hr >= hr.zone4Floor) hard += s.ms;
    }
    return total > 0 && hard / total >= zoneShare;
  }

  /// Every reading's verdict, in input order. [all] need not be sorted. A
  /// past run is judged on the evidence before it, so adding later runs
  /// never changes it.
  static List<EffortVerdict> judge(List<EffortEvidence> all, EffortHr hr) {
    final hard = <EffortEvidence>[
      for (final e in all)
        if (e.cooper || hardByHr(e, hr) == true) e,
    ];
    return [
      for (final e in all)
        if (e.cooper)
          EffortVerdict.counts
        else if (hardByHr(e, hr) case final byHr?)
          byHr ? EffortVerdict.counts : EffortVerdict.easy
        else
          _byReference(e, hard),
    ];
  }

  static EffortVerdict _byReference(
    EffortEvidence e,
    List<EffortEvidence> hard,
  ) {
    final from = e.date.subtract(const Duration(days: referenceDays));
    double? best;
    for (final h in hard) {
      if (h.date.isBefore(from) || h.date.isAfter(e.date)) continue;
      if (best == null || h.vdotValue > best) best = h.vdotValue;
    }
    if (best == null) return EffortVerdict.noReference;
    return e.vdotValue >= best - vdotSlack
        ? EffortVerdict.counts
        : EffortVerdict.easy;
  }

  /// The readings that count, in their input order.
  static List<T> filter<T extends EffortEvidence>(List<T> all, EffortHr hr) {
    final v = judge(all, hr);
    return [
      for (var i = 0; i < all.length; i++)
        if (v[i] == EffortVerdict.counts) all[i],
    ];
  }
}
