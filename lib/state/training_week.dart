/// This week with every sport in it: `GET /v1/overlay/training-week`. Kept in
/// memory only, because it names his other sports.
///
/// The figures are strain (0 to 21 a session), the one scale every sport has.
/// They are not this app's load: never add the two, never call one the other.
library;

import 'package:flutter/foundation.dart';
import 'package:supreme_overlay/supreme_overlay.dart' show parseDay;

@immutable
class TrainingSession {
  const TrainingSession({
    required this.date,
    required this.kind,
    required this.done,
    this.type = '',
    this.strain,
    this.estimated = true,
    this.minutes,
  });

  final DateTime date;

  /// `run`, `gym`, `hockey`, ... : a kind this app does not know is shown by
  /// its own name.
  final String kind;
  final bool done;

  /// Of the server's own planned run: `easy`, `long` or `quality`.
  final String type;

  /// Null when nobody knows it: never drawn as a zero.
  final double? strain;
  final bool estimated;
  final int? minutes;

  static TrainingSession? fromJson(Object? j) {
    if (j is! Map) return null;
    final date = parseDay(j['date']);
    final kind = j['kind'], strain = j['strain'], minutes = j['minutes'];
    final state = j['state'], type = j['type'];
    if (date == null || kind is! String || kind.isEmpty) return null;
    if (state != 'done' && state != 'planned') return null;
    return TrainingSession(
      date: date,
      kind: kind,
      done: state == 'done',
      type: type is String ? type : '',
      strain: strain is num && strain.isFinite && strain >= 0
          ? strain.toDouble()
          : null,
      estimated: j['estimated'] != false,
      minutes: minutes is int && minutes > 0 ? minutes : null,
    );
  }
}

/// One sport's part of the week.
typedef SportSplit = ({String kind, double done, double planned});

@immutable
class TrainingWeek {
  const TrainingWeek({
    required this.monday,
    required this.sessions,
    this.usual,
    this.usualWeeks = 0,
    this.usualNeeds = 3,
  });

  final DateTime monday;
  final List<TrainingSession> sessions;

  /// The mean of the last whole weeks; null until there are [usualNeeds].
  final double? usual;
  final int usualWeeks;
  final int usualNeeds;

  static TrainingWeek? fromJson(Object? j) {
    if (j is! Map || j['v'] != 1) return null;
    final monday = parseDay(j['monday']);
    final raw = j['sessions'], usual = j['usual'];
    final n = j['usual_weeks'], needs = j['usual_needs'];
    if (monday == null || raw is! List) return null;
    return TrainingWeek(
      monday: monday,
      sessions: [for (final s in raw) ?TrainingSession.fromJson(s)],
      usual: usual is num && usual > 0 ? usual.toDouble() : null,
      usualWeeks: n is int ? n : 0,
      usualNeeds: needs is int ? needs : 3,
    );
  }

  List<TrainingSession> on(DateTime day) => [
    for (final s in sessions)
      if (s.date == DateTime(day.year, day.month, day.day)) s,
  ];

  int get doneCount => sessions.where((s) => s.done).length;
  int get plannedCount => sessions.length - doneCount;
  double get doneStrain => _sum((s) => s.done);
  double get plannedStrain => _sum((s) => !s.done);
  int get doneMinutes =>
      sessions.fold(0, (a, s) => a + (s.done ? s.minutes ?? 0 : 0));

  /// Some planned session has no figure: the planned total is then not all.
  bool get plannedUnknown => sessions.any((s) => !s.done && s.strain == null);
  bool get anyEstimated => sessions.any((s) => s.estimated);

  double _sum(bool Function(TrainingSession) take) =>
      sessions.fold(0.0, (a, s) => a + (take(s) ? s.strain ?? 0 : 0));

  /// Every sport of the week, most strain first.
  List<SportSplit> get split {
    final out = <String, SportSplit>{};
    for (final s in sessions) {
      final o = out[s.kind] ?? (kind: s.kind, done: 0.0, planned: 0.0);
      final v = s.strain ?? 0;
      out[s.kind] = (
        kind: s.kind,
        done: o.done + (s.done ? v : 0),
        planned: o.planned + (s.done ? 0 : v),
      );
    }
    return out.values.toList()..sort((a, b) {
      final d = (b.done + b.planned).compareTo(a.done + a.planned);
      return d != 0 ? d : a.kind.compareTo(b.kind);
    });
  }
}
