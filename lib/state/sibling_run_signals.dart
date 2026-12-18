import 'dart:async';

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
  }) : _now = now ?? DateTime.now;

  final RecordingController recording;
  final SiblingSignal signal;
  final RunTimes runTimes;
  final DateTime Function() _now;

  final Map<String, DateTime> _started = {};
  final Set<String> _ended = {};

  void attach() => recording.addListener(_onChange);

  void detach() => recording.removeListener(_onChange);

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
      unawaited(_finish(id));
    }
  }

  Future<void> _finish(String id) async {
    final fallback = _started.remove(id);
    ({DateTime start, DateTime end})? times;
    try {
      times = await runTimes(id);
    } catch (_) {
      times = null;
    }
    if (times != null) {
      await signal.end(id, times.start, times.end);
    } else if (fallback != null) {
      // No run file: nothing was kept. Close the session Health opened.
      await signal.delete(id, fallback, _now());
    }
  }

  /// After the run's times changed (none of Run's edits move them today).
  Future<void> runEdited(String id, DateTime start, DateTime end) =>
      signal.edit(id, start, end);

  /// A saved run is being deleted: send its original times.
  Future<void> runDeleted(String id, DateTime start, DateTime end) =>
      signal.delete(id, start, end);
}
