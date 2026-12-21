/// The figures behind the Home hero's pictures, from what Home already
/// has. Pure, so the arithmetic is tested without a screen.
library;

import 'package:run_engine/run_engine.dart' as engine;

/// How far back the race page's Then is: the VO2 window, so Then is the
/// estimate Home showed one window ago, from the runs there were then.
const Duration raceLookback = Duration(days: engine.FitnessHero.windowDays);

/// "6 WK AGO" for [raceLookback].
final String raceLookbackLabel = '${raceLookback.inDays ~/ 7} WK AGO';

/// "23:03" or "1:02:03" as seconds; null when it is not a clock.
int? clockSeconds(String clock) {
  final parts = clock.trim().split(':');
  if (parts.length < 2 || parts.length > 3) return null;
  var total = 0;
  for (final (i, p) in parts.indexed) {
    final n = int.tryParse(p);
    if (n == null || n < 0 || (i > 0 && n >= 60)) return null;
    total = total * 60 + n;
  }
  return total;
}

/// A gap in seconds as "0:38" or "1:02:03", no sign.
String clockGap(int seconds) {
  final s = seconds.abs();
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, r = s % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(r)}' : '$m:${two(r)}';
}

/// The race page's duel: Home's first estimate now, and the same distance
/// as Home gave it [raceLookback] ago (null then when it gave none, only
/// other distances, or one not [comparableEstimates] with now).
class RaceDuel {
  const RaceDuel({
    required this.label,
    required this.nowText,
    required this.nowSeconds,
    this.thenText,
    this.thenSeconds,
  });

  final String label;
  final String nowText;
  final int nowSeconds;
  final String? thenText;
  final int? thenSeconds;

  /// Now minus Then: negative is faster. Null with no Then.
  int? get changeSeconds =>
      thenSeconds == null ? null : nowSeconds - thenSeconds!;
}

/// Whether a change between two estimates is a change in fitness: both
/// predicted the same way (never a carried reading), each from its own run.
/// Anything else would show a change from no new running (an old reading
/// beside a prediction, or one run judged two ways).
bool comparableEstimates(
  engine.HomeEstimateRow now,
  engine.HomeEstimateRow then,
) =>
    now.basis != null &&
    now.basis != engine.HomeEstimateBasis.carried &&
    now.basis == then.basis &&
    now.sourceRunId != null &&
    then.sourceRunId != null &&
    now.sourceRunId != then.sourceRunId;

RaceDuel? raceDuel(
  List<engine.HomeEstimateRow> now,
  List<engine.HomeEstimateRow> then,
) {
  if (now.isEmpty) return null;
  final first = now.first;
  final secs = clockSeconds(first.time);
  if (secs == null) return null;
  final match = then
      .where((r) => r.label == first.label && comparableEstimates(first, r))
      .firstOrNull;
  final before = match == null ? null : clockSeconds(match.time);
  return RaceDuel(
    label: first.label,
    nowText: first.time,
    nowSeconds: secs,
    thenText: before == null ? null : match!.time,
    thenSeconds: before,
  );
}

const _weekdays = [
  'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', //
  'Sunday',
];

/// The week page's columns read aloud: each day by name with its distance
/// ([distance] words metres in the runner's units), "rest" for none, then
/// the daily usual. [km] runs oldest to today, as `lastSevenDays` gives it.
String weekColumnsLabel(
  List<double> km,
  DateTime today,
  double usualKmPerDay,
  String Function(double metres) distance,
) {
  final n = km.length;
  final days = [
    for (final (i, v) in km.indexed)
      '${_weekdays[today.subtract(Duration(days: n - 1 - i)).weekday - 1]} '
          '${v > 0 ? distance(v * 1000) : 'rest'}',
  ];
  return 'Daily distance, last 7 days: ${days.join(', ')}. '
      'Daily usual ${distance(usualKmPerDay * 1000)}.';
}
