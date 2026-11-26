import 'dart:math';

import '../model/habits.dart';
import '../util/uuid.dart';

/// Edits waiting for the server, keyed by (day, row): a newer local edit
/// replaces the queued one. Also remembers the rows the server refused
/// ("not saved").
class OverlayOutbox {
  OverlayOutbox({List<HabitEdit>? pending, Set<String>? notSaved})
    : _pending = {for (final e in pending ?? const <HabitEdit>[]) e.key: e},
      _notSaved = {...?notSaved};

  /// Edits older than this are dropped (the editable window is 3 days).
  static const Duration maxAge = Duration(days: 7);

  /// The server takes 1..20 edits a call.
  static const int batchSize = 20;

  final Map<String, HabitEdit> _pending;
  final Set<String> _notSaved;

  List<HabitEdit> get pending =>
      _pending.values.toList()
        ..sort((a, b) => a.editedAt.compareTo(b.editedAt));
  bool get isEmpty => _pending.isEmpty;
  int get length => _pending.length;

  /// True while an edit with this op id is still queued.
  bool hasOp(String opId) => _pending.values.any((e) => e.opId == opId);

  HabitEdit? edit(String day, HabitRow row) => _pending['$day|${row.wire}'];

  /// True when the server refused the last edit for this row.
  bool notSaved(String day, HabitRow row) =>
      _notSaved.contains('$day|${row.wire}');

  Set<String> get notSavedKeys => {..._notSaved};

  /// Queues an edit, replacing a queued one for the same row.
  HabitEdit enqueue(
    String day,
    HabitRow row,
    String? value,
    DateTime editedAt, {
    Random? random,
  }) {
    final e = HabitEdit(
      opId: uuid4(random),
      day: day,
      row: row,
      value: value,
      editedAt: editedAt.toUtc(),
    );
    _pending[e.key] = e;
    _notSaved.remove(e.key);
    return e;
  }

  /// The next call's edits, oldest first.
  List<HabitEdit> batch() => pending.take(batchSize).toList();

  /// Applies one op's answer. `applied` and `stale` drop the edit; `rejected`
  /// drops it and remembers "not saved". An edit replaced while the call was
  /// in flight (a different op_id) stays queued.
  void settle(String opId, String status) {
    final hit = _pending.values.where((e) => e.opId == opId);
    if (hit.isEmpty) return;
    final e = hit.first;
    switch (status) {
      case 'applied' || 'stale':
        _pending.remove(e.key);
      case 'rejected':
        _pending.remove(e.key);
        _notSaved.add(e.key);
      default:
      // Unknown status: keep it and try again.
    }
  }

  /// Drops edits older than [maxAge]. Returns how many went.
  int prune(DateTime now) {
    final cutoff = now.toUtc().subtract(maxAge);
    final old = [
      for (final e in _pending.values)
        if (e.editedAt.isBefore(cutoff)) e.key,
    ];
    old.forEach(_pending.remove);
    return old.length;
  }

  void clear() {
    _pending.clear();
    _notSaved.clear();
  }

  Map<String, Object?> toJson() => {
    'pending': [for (final e in pending) e.toJson()],
    'not_saved': _notSaved.toList()..sort(),
  };

  static OverlayOutbox fromJson(Map<String, Object?> doc) {
    final ob = doc['outbox'];
    if (ob is! Map) return OverlayOutbox();
    return OverlayOutbox(
      pending: [
        if (ob['pending'] is List)
          for (final e in ob['pending'] as List) ?HabitEdit.fromJson(e),
      ],
      notSaved: {
        if (ob['not_saved'] is List)
          for (final k in ob['not_saved'] as List)
            if (k is String) k,
      },
    );
  }
}

/// 30 s, 60 s, 2 min ... capped at 1 h.
class OverlayBackoff {
  OverlayBackoff({
    this.first = const Duration(seconds: 30),
    this.cap = const Duration(hours: 1),
  });

  final Duration first;
  final Duration cap;
  int _fails = 0;

  int get fails => _fails;

  /// Records a failure and returns how long to wait before the next try.
  Duration failed() {
    final secs = first.inSeconds * pow(2, min(_fails, 12)).toInt();
    _fails++;
    final d = Duration(seconds: secs);
    return d > cap ? cap : d;
  }

  void succeeded() => _fails = 0;
}
