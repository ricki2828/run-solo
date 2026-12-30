/// The coach's week around other sports: `coach_week` in `GET /v1/overlay`.
/// What moved, why, and what can be put back. Kept in memory only: the reasons
/// name his other sports, and are the server's words for right now.
library;

import 'package:flutter/foundation.dart';
import 'package:supreme_overlay/supreme_overlay.dart' show parseDay;

/// One day with a run on it.
@immutable
class CoachDay {
  const CoachDay({
    required this.date,
    required this.monday,
    required this.title,
    this.type = '',
    this.planned = false,
    this.from,
    this.why,
    this.undo = const [],
  });

  final DateTime date;

  /// Of its week: what an undo is asked with.
  final DateTime monday;
  final String title;

  /// `easy`, `long` or `quality`.
  final String type;

  /// Still to come.
  final bool planned;

  /// Its own day, when it moved.
  final DateTime? from;

  /// Ready to show.
  final String? why;

  /// What can go back to its own day: `quality`, `long`.
  final List<String> undo;

  bool get changed => from != null || why != null || undo.isNotEmpty;

  static CoachDay? fromJson(Object? j, DateTime monday) {
    if (j is! Map) return null;
    final date = parseDay(j['date']);
    final title = j['title'], why = j['why'], undo = j['undo'];
    if (date == null || title is! String) return null;
    return CoachDay(
      date: date,
      monday: monday,
      title: title,
      type: '${j['type']}',
      planned: j['state'] == 'planned',
      from: parseDay(j['from']),
      why: why is String && why.trim().isNotEmpty ? why.trim() : null,
      undo: [
        if (undo is List)
          for (final t in undo)
            if (t == 'quality' || t == 'long') '$t',
      ],
    );
  }
}

/// The changed days still to come, soonest first; empty when there are none or
/// the server sends no such week.
List<CoachDay> coachChanges(Object? overlayReply) {
  final week = overlayReply is Map ? overlayReply['coach_week'] : null;
  final weeks = week is Map ? week['weeks'] : null;
  final out = <CoachDay>[];
  if (weeks is List) {
    for (final w in weeks) {
      final monday = w is Map ? parseDay(w['monday']) : null;
      final days = w is Map ? w['days'] : null;
      if (monday == null || days is! List) continue;
      for (final d in days) {
        final day = CoachDay.fromJson(d, monday);
        if (day != null && day.planned && day.changed) out.add(day);
      }
    }
  }
  return out..sort((a, b) => a.date.compareTo(b.date));
}

/// What `POST /v1/overlay/coach-week/undo` came to.
enum CoachUndo { done, over, failed }
