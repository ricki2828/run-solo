import '../model/run_file.dart';
import 'best_efforts.dart';
import 'leaderboards.dart';

/// How far the clock of an event run (started or tagged as the 5 km event)
/// can be trusted when its GPS gives no clean 5 km window. The index and the
/// run page both ask here, so the page never says something else than the
/// board.
class EventClock {
  const EventClock._({
    this.cleanMs = 0,
    this.brokenMs = 0,
    this.movingMs = 0,
    this.miss,
  });

  /// The whole run's time when the trace is one clean stretch.
  final int cleanMs;

  /// The start-to-finish time of a run of about 5 km
  /// ([Leaderboards.eventShortMinM] to [Leaderboards.eventClockMaxM]) that has
  /// no GPS 5K and no clean short run to count by. Pauses, recording gaps and
  /// GPS losses all stay in, as on the event's own clock: the time can be
  /// slower than the runner was, never faster.
  final int brokenMs;

  /// Time seen running 5 km (or what GPS read of it), for a run with no GPS
  /// 5K: an official time far below it is a typo. Standing and walking (a
  /// watch nobody stopped, the walk back to the car) are not in it, so a real
  /// official time is not refused for those. 0 when not known.
  final int movingMs;

  /// What broke the trace, for the run page; null on a clean one or when the
  /// cause is not in it.
  final EffortMiss? miss;

  static const EventClock none = EventClock._();

  /// [indoor] and [noisy] are the analysis's; [has5k] is whether the finder
  /// has a GPS 5K for the run, known here so that a board built before the
  /// efforts are ready never shows the clock in their place. A run with a
  /// [warmUp] before the event has no start-to-finish time of its own.
  static EventClock of(
    RunFile run, {
    required bool indoor,
    required bool noisy,
    required bool has5k,
    bool warmUp = false,
  }) {
    if (indoor || warmUp || run.samples.length < 2) return none;
    final m = run.distanceM;
    final clean = !noisy && BestEffortFinder.cleanWholeRun(run);
    final cleanMs = clean ? run.elapsedMs : 0;
    if (has5k) return EventClock._(cleanMs: cleanMs);
    final near = m <= Leaderboards.eventClockMaxM;
    // Clean and just short of 5 km counts at its elapsed time already.
    final counts = clean && m < BestEffortDistance.k5.metres;
    return EventClock._(
      cleanMs: cleanMs,
      brokenMs: near && !counts && m >= Leaderboards.eventShortMinM
          ? _finishMs(run)
          : 0,
      movingMs: _runningMs(run),
      miss: clean
          ? null
          : noisy
          ? const EffortMiss(EffortMissKind.noisy)
          : const BestEffortFinder().breakIn(run),
    );
  }

  /// The run clock less a pause taken at the finish (the runner paused at the
  /// line and ended the run later). Only a pause with next to nothing after
  /// it, in distance and in time: with GPS lost the distance stands still
  /// while the runner does not.
  static int _finishMs(RunFile run) {
    final s = run.samples;
    var out = run.elapsedMs, tail = 0;
    var next = run.elapsedMs;
    for (final p in [...run.pauses]..sort((a, b) => b.t0Ms - a.t0Ms)) {
      final at = s.lastWhere((x) => x.tMs <= p.t0Ms, orElse: () => s.first);
      final end = p.t1Ms < next ? p.t1Ms : next;
      tail += next - end;
      if (tail > trailMs || s.last.distM - at.distM > trailM) break;
      if (at.tMs == s.first.tMs) break;
      out -= end - p.t0Ms;
      next = p.t0Ms;
    }
    return out;
  }

  /// Of a longer recording, 5 km at its average running pace, less
  /// [warmUpSlack]: jogging there and back is slower than the event was.
  static int _runningMs(RunFile run) {
    final s = run.samples;
    final stops = [...run.pauses, ...run.gaps];
    var ms = 0, m = 0.0;
    for (var i = 1; i < s.length; i++) {
      final a = s[i - 1], b = s[i];
      final dt = b.tMs - a.tMs;
      if (dt <= 0 || (b.distM - a.distM) * 1000 / dt < movingMps) continue;
      if (stops.any((p) => p.t0Ms < b.tMs && p.t1Ms > a.tMs)) continue;
      ms += dt;
      m += b.distM - a.distM;
    }
    if (m <= Leaderboards.eventClockMaxM) return ms;
    return (ms * BestEffortDistance.k5.metres / m * (1 - warmUpSlack)).round();
  }

  /// After a pause at the finish: this little distance and time.
  static const double trailM = 5;
  static const int trailMs = 15000;

  /// Slower than this is standing or walking (about 9:15 per km).
  static const double movingMps = 1.8;
  static const double warmUpSlack = 0.125;
}
