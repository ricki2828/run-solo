import '../platform/gateway.dart';
import 'settings.dart';

/// The health store's resting heart rate around one run: the median of its
/// daily medians over the 28 days ending with the run. Always carries the
/// days it came from, so it is never shown without its dates.
class StoreRestingHr {
  const StoreRestingHr(this.bpm, this.days, this.first, this.last);
  final int bpm;
  final int days;
  final DateTime first;
  final DateTime last;

  static const int windowDays = 28;

  /// Fewer days than this is too thin to call a resting heart rate.
  static const int minDays = 5;
  bool get enough => days >= minDays;

  /// Null with no plausible reading in the window.
  static StoreRestingHr? of(
    Iterable<HealthRestingSample> samples,
    DateTime runEnd,
  ) {
    final from = runEnd.subtract(const Duration(days: windowDays));
    final byDay = <DateTime, List<double>>{};
    for (final s in samples) {
      final at = DateTime.fromMillisecondsSinceEpoch(s.epochMs);
      if (at.isBefore(from) || at.isAfter(runEnd)) continue;
      if (!HrZoneRules.validResting(s.bpm)) continue;
      (byDay[DateTime(at.year, at.month, at.day)] ??= []).add(s.bpm.toDouble());
    }
    if (byDay.isEmpty) return null;
    final days = byDay.keys.toList()..sort();
    return StoreRestingHr(
      _median([for (final d in days) _median(byDay[d]!)]).round(),
      days.length,
      days.first,
      days.last,
    );
  }

  static double _median(List<double> v) {
    final s = [...v]..sort();
    final m = s.length ~/ 2;
    return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2;
  }
}
