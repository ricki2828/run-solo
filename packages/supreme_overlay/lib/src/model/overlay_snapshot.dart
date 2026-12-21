import 'package:meta/meta.dart';

import '../util/days.dart';
import 'habits.dart';
import 'health_age.dart';
import 'progress_score.dart';
import 'week.dart';

/// One `GET /v1/overlay` reply (contract v1). Unknown keys are ignored.
@immutable
class OverlaySnapshot {
  const OverlaySnapshot({
    required this.generatedAt,
    required this.today,
    required this.editableDays,
    required this.habits,
    required this.week,
    required this.healthAge,
    required this.why,
    required this.formulaV,
    this.hasProgress = false,
    this.progress,
  });

  final DateTime? generatedAt;

  /// The runner's local date on the server.
  final DateTime today;
  final List<DateTime> editableDays;
  final List<HabitEntry> habits;
  final WeekPlan? week;
  final HealthAge? healthAge;

  /// What still blocks the first number: `need_vo2`, `need_answers`,
  /// `need_run`. Unknown codes are kept and shown as a generic line.
  final List<String> why;
  final int formulaV;

  /// The reply carried a `progress` key at all: an older server leaves it out,
  /// which is not the same as "nothing for today" (null).
  final bool hasProgress;

  /// The score for the server's today; check its day against the phone's.
  final ProgressScore? progress;

  /// Null when [j] is not a version-1 reply: the caller treats it as no data.
  static OverlaySnapshot? parse(Object? j) {
    if (j is! Map || j['v'] != 1) return null;
    final today = parseDay(j['today']);
    if (today == null) return null;
    final gen = j['generated_at'];
    final fv = j['formula_v'];
    return OverlaySnapshot(
      generatedAt: gen is String ? DateTime.tryParse(gen) : null,
      today: today,
      editableDays: [
        if (j['editable_days'] is List)
          for (final d in j['editable_days'] as List) ?parseDay(d),
      ],
      habits: [
        if (j['habits'] is List)
          for (final h in j['habits'] as List) ?HabitEntry.fromJson(h),
      ],
      week: WeekPlan.fromJson(j['week']),
      healthAge: HealthAge.fromJson(j['health_age']),
      why: [
        if (j['why'] is List)
          for (final w in j['why'] as List)
            if (w is String) w,
      ],
      formulaV: fv is int ? fv : 1,
      hasProgress: j.containsKey('progress'),
      progress: ProgressScore.fromJson(j['progress']),
    );
  }

  /// The stored value for (day, row), or null when unanswered.
  String? valueOf(String day, HabitRow row) {
    String? out;
    DateTime? at;
    for (final h in habits) {
      if (h.day != day || h.row != row) continue;
      final t = h.editedAt;
      if (at == null || (t != null && !t.isBefore(at))) {
        out = h.value;
        at = t ?? at;
      }
    }
    return out;
  }
}
