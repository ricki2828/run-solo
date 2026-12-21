import 'package:meta/meta.dart';

import '../util/days.dart';

/// Health Supreme's daily score as `GET /v1/overlay` carries it (`progress`).
@immutable
class ProgressScore {
  const ProgressScore({required this.day, this.score, this.delta});

  /// The local date the score belongs to.
  final DateTime day;

  /// 0-100, or null when the day has too little data to score.
  final int? score;

  /// Against the same day a week earlier, only when the server sends it.
  final int? delta;

  /// Null when [j] carries no day: there is then no score to show.
  static ProgressScore? fromJson(Object? j) {
    if (j is! Map) return null;
    final day = parseDay(j['day']);
    if (day == null) return null;
    final score = j['score'];
    final delta = j['delta'];
    return ProgressScore(
      day: day,
      score: score is int && score >= 0 && score <= 100 ? score : null,
      delta: delta is int ? delta : null,
    );
  }
}
