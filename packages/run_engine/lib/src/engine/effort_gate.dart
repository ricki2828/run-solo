/// One VO2 reading offered to [VoEffortGate].
abstract interface class EffortEvidence {
  DateTime get date;

  /// The reading, ml/kg/min (a VDOT for a run, the prime figure for Cooper).
  double get vdotValue;

  /// A Cooper test: always counts.
  bool get cooper;

  /// Mean HR over the counted stretch when the engine kept one (a best-effort
  /// window); null for a whole-run reading, which carries [kmHr].
  double? get avgHr;

  /// Per-km mean HR of the whole run (null = km with no HR); empty when the
  /// run has none.
  List<double?> get kmHr;
}

/// Which runs may set VO2 (26-Nov: "if I'm just doing a pretty cruisey run,
/// don't count that as my new VO2 max").
///
/// Daniels-Gilbert VDOT assumes a race effort, so an easy run reads low and
/// is not evidence of fitness. A Cooper test always counts. Anything else
/// counts only as a hard effort:
///
/// - With HR: the counted stretch's average HR is at least [hardHrFraction]
///   of max HR, or at least [zoneShare] of it sits in zones 4-5 (from
///   [zone4From] of max HR, the zone 4 floor of the default zones).
/// - Without HR: the VDOT is within [vdotSlack] of the best qualifying
///   reading (a Cooper test or a hard-HR run) in the [referenceDays] before
///   it, so it can confirm or raise the figure but never drag it down with
///   an easy jog. With no such reading in that window it does not count.
///
/// Data used: a best-effort window carries its own average HR
/// (`BestEffort.avgHr`), so the window's figure is used. A whole-run (or
/// Trail) reading carries only per-km HR (`LiveFigures.kmHr`): its average
/// is the mean of those and its zone share is the share of kms with a mean
/// HR at or above [zone4From]. Per-window time in zone is not stored, so a
/// best-effort window is judged on average HR alone.
abstract final class VoEffortGate {
  /// VDOT is calibrated on race efforts, roughly 85-88% of max HR for 5K to
  /// half marathon; the low end of that band is the cut-off.
  static const double hardHrFraction = 0.85;

  /// Share of the stretch in zones 4-5 that also makes it hard.
  static const double zoneShare = 0.5;

  /// Lower bound of zone 4 as a fraction of max HR (default zones).
  static const double zone4From = 0.80;

  /// A no-HR run counts when this close (VDOT points) to the best
  /// qualifying reading in the reference window.
  static const double vdotSlack = 3.0;

  /// Trailing days, ending at the run, searched for the best qualifying
  /// reading (the headline window).
  static const int referenceDays = 42;

  /// The stretch's average HR: the window figure, else the mean of per-km
  /// HR; null with no HR.
  static double? avgHrOf(EffortEvidence e) {
    if (e.avgHr != null) return e.avgHr;
    final km = [
      for (final h in e.kmHr)
        if (h != null) h,
    ];
    return km.isEmpty ? null : km.reduce((a, b) => a + b) / km.length;
  }

  /// Hard by HR: true or false when there is HR and a max, null otherwise.
  static bool? hardByHr(EffortEvidence e, double? maxHr) {
    if (maxHr == null || maxHr <= 0) return null;
    final avg = avgHrOf(e);
    if (avg == null) return null;
    if (avg >= hardHrFraction * maxHr) return true;
    if (e.avgHr == null) {
      final km = [
        for (final h in e.kmHr)
          if (h != null) h,
      ];
      if (km.isNotEmpty) {
        final hi = km.where((h) => h >= zone4From * maxHr).length;
        if (hi / km.length >= zoneShare) return true;
      }
    }
    return false;
  }

  /// The readings that count, in their input order. [all] need not be
  /// sorted. A past run is judged on the evidence before it, so adding
  /// later runs never changes it.
  static List<T> filter<T extends EffortEvidence>(List<T> all, double? maxHr) {
    final hard = <T>[
      for (final e in all)
        if (e.cooper || hardByHr(e, maxHr) == true) e,
    ];
    final out = <T>[];
    for (final e in all) {
      if (e.cooper) {
        out.add(e);
        continue;
      }
      final byHr = hardByHr(e, maxHr);
      if (byHr != null) {
        if (byHr) out.add(e);
        continue;
      }
      final from = e.date.subtract(const Duration(days: referenceDays));
      double? best;
      for (final h in hard) {
        if (h.date.isBefore(from) || h.date.isAfter(e.date)) continue;
        if (best == null || h.vdotValue > best) best = h.vdotValue;
      }
      if (best != null && e.vdotValue >= best - vdotSlack) out.add(e);
    }
    return out;
  }
}
