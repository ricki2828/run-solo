import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

import '../platform/gateway.dart' show RecorderState;
import '../platform/sibling_signal.dart';
import 'recording_controller.dart';

/// A run's start and end as stored, or null when the run is gone.
typedef RunTimes = Future<({DateTime start, DateTime end})?> Function(
  String id,
);

/// Turns the recording lifecycle into Health Supreme sibling signals: `start`
/// when a run begins (or is seen live after a restore), `end` when it
/// finishes, `delete` for one that left no file. Edit and delete of a saved
/// run go through [runEdited] / [runDeleted].
class SiblingRunSignals {
  SiblingRunSignals({
    required this.recording,
    required this.signal,
    required this.runTimes,
    DateTime Function()? now,
    this.retryDelay = const Duration(seconds: 2),
    this.attempts = 3,
  }) : _now = now ?? DateTime.now;

  /// Wait between tries when the saved run cannot be read yet.
  final Duration retryDelay;
  final int attempts;

  final RecordingController recording;
  final SiblingSignal signal;
  final RunTimes runTimes;
  final DateTime Function() _now;

  final Map<String, DateTime> _started = {};
  final Set<String> _ended = {};

  /// Sessions with a discard in flight, and sessions deleted: no `end` may
  /// follow either, even one already waiting on a lookup.
  final Set<String> _discarding = {};
  final Set<String> _deleted = {};

  void attach() {
    recording.addListener(_onChange);
    recording.onDiscardBegin = _discarding.add;
    recording.onDiscardEnd = _discardEnd;
  }

  void detach() {
    recording.removeListener(_onChange);
    recording.onDiscardBegin = null;
    recording.onDiscardEnd = null;
  }

  void _discardEnd(String id, bool ok) {
    _discarding.remove(id);
    if (!ok) return;
    final start = _started.remove(id) ?? _now();
    unawaited(_sendDelete(id, start, _now()));
  }

  Future<void> _sendDelete(String id, DateTime start, DateTime end) {
    _deleted.add(id);
    return signal.delete(id, start, end);
  }

  void _onChange() {
    final s = recording.snapshot;
    final id = s.runId;
    if (id == null) return;
    if (s.state == RecorderState.recording || s.state == RecorderState.paused) {
      if (_started.containsKey(id)) return;
      final start = _now().subtract(Duration(milliseconds: s.elapsedMs));
      _started[id] = start;
      unawaited(signal.start(id, start));
    } else if (s.state == RecorderState.idle) {
      if (!_ended.add(id)) return;
      if (_discarding.contains(id) || _deleted.contains(id)) return;
      if (s.discarded) {
        // The service threw the run away (start failed): an explicit discard.
        final start = _started.remove(id);
        if (start != null) unawaited(signal.delete(id, start, _now()));
        return;
      }
      _started.remove(id);
      unawaited(_end(id));
    }
  }

  /// Sends `end` with the saved run's times. A lookup that fails or finds
  /// nothing is retried, then skipped: a delete is never inferred from it.
  Future<void> _end(String id) async {
    for (var i = 0; i < attempts; i++) {
      try {
        final times = await runTimes(id);
        if (_deleted.contains(id)) return; // deleted while we were reading
        if (times != null) {
          await signal.end(id, times.start, times.end);
          return;
        }
      } catch (_) {
        // Try again below.
      }
      if (_deleted.contains(id)) return;
      if (i + 1 < attempts) await Future<void>.delayed(retryDelay);
    }
    debugPrint('sibling signal: no times for $id, end not sent');
  }

  /// A recovered run was finished as it is (the recovery dialog).
  Future<void> recoveredFinished(String id) => _end(id);

  /// A recovered journal was discarded. [start] and [end] are the journal's
  /// own times; call only after the discard succeeded.
  Future<void> recoveredDiscarded(String id, DateTime start, DateTime end) =>
      _sendDelete(id, start, end);

  /// After the run's times changed (none of Run's edits move them today).
  Future<void> runEdited(String id, DateTime start, DateTime end) =>
      signal.edit(id, start, end);

  /// A saved run is being deleted: send its original times.
  Future<void> runDeleted(String id, DateTime start, DateTime end) =>
      _sendDelete(id, start, end);
}
