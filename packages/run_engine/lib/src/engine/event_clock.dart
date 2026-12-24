import '../model/run_file.dart';
import 'best_efforts.dart';
import 'leaderboards.dart';

/// How far the clock of an event run (started or tagged as the 5 km event)
/// can be trusted when its GPS gives no clean 5 km window. The index and the
/// run page both ask here, so the page never says something else than the
/// board.
class EventClock {
  const EventClock._({this.cleanMs = 0, this.brokenMs = 0, this.miss});

  /// The whole run's time when the trace is one clean stretch.
  final int cleanMs;

  /// The start-to-finish time when it is not, for a run of about 5 km
  /// ([Leaderboards.eventShortMinM] to [Leaderboards.eventClockMaxM]).
  /// Pauses, recording gaps and GPS losses all stay in, as on the event's own
  /// clock: the time can be slower than the runner was, never faster.
  final int brokenMs;

  /// What broke the trace, for the run page; null on a clean one or when the
  /// cause is not in it.
  final EffortMiss? miss;

  static const EventClock none = EventClock._();

  /// [indoor] and [noisy] are the analysis's. A run with a [warmUp] before
  /// the event has no start-to-finish time of its own.
  static EventClock of(
    RunFile run, {
    required bool indoor,
    required bool noisy,
    bool warmUp = false,
  }) {
    if (indoor || warmUp || run.samples.length < 2) return none;
    if (!noisy && BestEffortFinder.cleanWholeRun(run)) {
      return EventClock._(cleanMs: run.elapsedMs);
    }
    final miss = noisy
        ? const EffortMiss(EffortMissKind.noisy)
        : const BestEffortFinder().breakIn(run);
    final m = run.distanceM;
    if (m < Leaderboards.eventShortMinM || m > Leaderboards.eventClockMaxM) {
      return EventClock._(miss: miss);
    }
    return EventClock._(brokenMs: _finishMs(run), miss: miss);
  }

  /// The run clock at the finish: a pause that lasts to the end (the runner
  /// paused at the line and ended the run later) is not running time.
  static int _finishMs(RunFile run) {
    var end = run.elapsedMs;
    final s = run.samples;
    for (final p in [...run.pauses]..sort((a, b) => b.t0Ms - a.t0Ms)) {
      final at = s.lastWhere((x) => x.tMs <= p.t0Ms, orElse: () => s.first);
      if (s.last.distM - at.distM > trailM || at.tMs == s.first.tMs) break;
      if (p.t0Ms < end) end = p.t0Ms;
    }
    return end;
  }

  /// Distance after the last pause that is still "stood at the finish".
  static const double trailM = 10;
}
