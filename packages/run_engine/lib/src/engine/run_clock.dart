import 'dart:math' as math;

import '../model/run_file.dart';
import 'hr_zones.dart';

/// One stop: paused time in one stretch. A pause the runner made straight
/// after an auto-pause is the same stop.
class RunStop {
  const RunStop(this.t0Ms, this.t1Ms, {required this.auto});
  final int t0Ms;
  final int t1Ms;

  /// Every part of it was made by auto-pause.
  final bool auto;

  int get ms => t1Ms - t0Ms;
}

/// One kilometre or mile of a run, or what was left after the last full one.
class UnitSplit {
  UnitSplit({
    required this.index,
    required this.distanceM,
    required this.full,
    required this.t0Ms,
    required this.t1Ms,
    required this.movingMs,
    required this.pausedMs,
    required this.gapMs,
    required this.offM,
    required this.stops,
    this.edgeLost = false,
    this.avgHr,
    this.zone,
  });

  /// From 0.
  final int index;
  final double distanceM;

  /// False for the last part of a unit.
  final bool full;
  final int t0Ms;
  final int t1Ms;
  final int movingMs;
  final int pausedMs;

  /// Time the recorder was not running.
  final int gapMs;

  /// Ground that was counted while paused or not recording.
  final double offM;

  /// Recording had stopped where this split begins or ends, so when that was is
  /// not known: it has no pace and no elapsed time. Its other times are of the
  /// part that was recorded.
  final bool edgeLost;

  /// The paused parts inside this split.
  final List<RunStop> stops;

  /// Over moving time; null when under half of it has a heart rate.
  final double? avgHr;

  /// The zone (1-5) most of its moving time was in; null with [avgHr], and
  /// without zones to go by.
  final int? zone;

  int get elapsedMs => t1Ms - t0Ms;

  /// Its times in whole seconds, adding up.
  late final ({int moving, int paused, int gap, int elapsed}) seconds = () {
    final total = (elapsedMs / 1000).round();
    final p = RunClock.wholeSeconds([
      movingMs.toDouble(),
      pausedMs.toDouble(),
      gapMs.toDouble(),
    ], total);
    return (moving: p[0], paused: p[1], gap: p[2], elapsed: total);
  }();

  /// Too short for its pace to mean anything.
  static const double minPaceM = 100;

  double? get movingPaceSecPerKm =>
      edgeLost ? null : _pace(movingMs, distanceM - offM);
  double? get elapsedPaceSecPerKm =>
      edgeLost ? null : _pace(elapsedMs, distanceM);

  static double? _pace(int ms, double m) =>
      m < minPaceM || ms <= 0 ? null : ms / m;
}

/// Where a run's time went: moving, paused, and not recorded. The three never
/// overlap and always add up to the run's whole time, whatever the file holds
/// (pauses that touch or overlap, a gap inside a pause, a run cut short), so a
/// screen can show the sum. Moving time is [RunTimes.movingMs]'s.
class RunClock {
  RunClock._(this._run, this.elapsedMs, this.stops, this._off, this.pausedMs)
    : gapMs = _sum(_off) - pausedMs;

  factory RunClock.of(RunFile run) {
    final total = math.max(0, run.end.difference(run.start).inMilliseconds);
    final pauses = _merged(run.pauses, total);
    return RunClock._(
      run,
      total,
      [
        for (final p in pauses)
          RunStop(
            p.$1,
            p.$2,
            auto: run.pauses.every(
              (s) => s.auto || s.t1Ms < p.$1 || s.t0Ms > p.$2,
            ),
          ),
      ],
      _merged([...run.pauses, ...run.gaps], total),
      _sum(pauses),
    );
  }

  final RunFile _run;

  /// Start to end.
  final int elapsedMs;
  final int pausedMs;

  /// Time the recorder was not running and the runner had not paused.
  final int gapMs;
  final List<RunStop> stops;

  /// Pauses and gaps together, merged and in order.
  final List<(int, int)> _off;

  int get movingMs => elapsedMs - pausedMs - gapMs;

  /// Whole seconds, as the clock shows [elapsedMs], that still add up.
  late final ({int moving, int paused, int gap}) seconds = () {
    final s = wholeSeconds([
      movingMs.toDouble(),
      pausedMs.toDouble(),
      gapMs.toDouble(),
    ], elapsedMs ~/ 1000);
    return (moving: s[0], paused: s[1], gap: s[2]);
  }();

  /// Pace over moving time, s/km, without ground counted while not moving.
  late final double? avgPaceSecPerKm = () {
    final m = _run.distanceM - _offM(0, double.infinity);
    return m <= 0 || movingMs <= 0 ? null : movingMs / m;
  }();

  late final double? elapsedPaceSecPerKm = _run.distanceM <= 0 || elapsedMs <= 0
      ? null
      : elapsedMs / _run.distanceM;

  /// Moving ms per zone: slot 0 has no heart rate, 1-5 the zones. The six
  /// add up to [movingMs].
  List<double> zoneMs(HrZones zones) {
    final out = _hrMs(0, elapsedMs, zones);
    out[0] = math.max(0, movingMs - out.fold(0.0, (a, b) => a + b));
    return out;
  }

  /// [zoneMs] in whole seconds that add up to [seconds]' moving time.
  List<int> zoneSeconds(HrZones zones) =>
      wholeSeconds(zoneMs(zones), seconds.moving);

  /// The run cut into units of [unitM], each crossing placed in moving time,
  /// so a stop belongs to one unit only. The part after the last full unit
  /// closes the list when it is long enough for a pace or holds a stop.
  List<UnitSplit> splits(double unitM, HrZones? zones) {
    final s = _run.samples;
    if (s.length < 2 || s.last.distM <= 0) return const [];
    final cuts = <int>[0];
    final lost = <bool>[false];
    var mark = unitM;
    for (var i = 1; i < s.length; i++) {
      final a = s[i - 1], b = s[i];
      while (b.distM >= mark) {
        final f = b.distM <= a.distM
            ? 1.0
            : ((mark - a.distM) / (b.distM - a.distM)).clamp(0.0, 1.0);
        final m0 = _movingAt(a.tMs), m1 = _movingAt(b.tMs);
        final t = _clockAt((m0 + (m1 - m0) * f).round());
        cuts.add(math.max(cuts.last, t));
        lost.add(_overGap(a, b));
        mark += unitM;
      }
    }
    final full = cuts.length - 1;
    final out = [
      for (var i = 0; i < full; i++)
        _split(
          i,
          i * unitM,
          (i + 1) * unitM,
          (cuts[i], cuts[i + 1]),
          zones,
          full: true,
          edgeLost: lost[i] || lost[i + 1],
        ),
    ];
    final restM = s.last.distM - full * unitM;
    if (cuts.last < elapsedMs) {
      final rest = _split(
        full,
        full * unitM,
        s.last.distM,
        (cuts.last, elapsedMs),
        zones,
        full: false,
        edgeLost: lost.last,
      );
      if (restM >= UnitSplit.minPaceM || rest.pausedMs >= 1000) out.add(rest);
    }
    return out;
  }

  UnitSplit _split(
    int i,
    double fromM,
    double toM,
    (int, int) time,
    HrZones? zones, {
    required bool full,
    required bool edgeLost,
  }) {
    final (t0, t1) = time;
    final stops = stopsWithin(t0, t1);
    final paused = stops.fold<int>(0, (a, p) => a + p.ms);
    final off = _offWithin(t0, t1);
    final moving = t1 - t0 - off;
    var withHr = 0, beats = 0.0;
    final inZone = List<int>.filled(6, 0);
    _eachHr(t0, t1, (hr, ms) {
      withHr += ms;
      beats += hr * ms;
      if (zones != null) inZone[zones.zoneOf(hr)] += ms;
    });
    final known = moving > 0 && withHr >= moving / 2;
    var zone = 1;
    for (var z = 2; z <= 5; z++) {
      if (inZone[z] > inZone[zone]) zone = z;
    }
    return UnitSplit(
      index: i,
      distanceM: toM - fromM,
      full: full,
      t0Ms: t0,
      t1Ms: t1,
      movingMs: moving,
      pausedMs: paused,
      gapMs: off - paused,
      offM: _offM(fromM, toM),
      stops: stops,
      edgeLost: edgeLost,
      avgHr: known ? beats / withHr : null,
      zone: known && zones != null ? zone : null,
    );
  }

  /// [stops] cut to [t0Ms, t1Ms].
  List<RunStop> stopsWithin(int t0Ms, int t1Ms) => [
    for (final p in stops)
      if (p.t0Ms < t1Ms && p.t1Ms > t0Ms)
        RunStop(math.max(p.t0Ms, t0Ms), math.min(p.t1Ms, t1Ms), auto: p.auto),
  ];

  /// Moving ms from the start to [tMs].
  int _movingAt(int tMs) => tMs - _offWithin(0, tMs);

  /// The first moment with [movingMs] moved: just before a stop, not after.
  int _clockAt(int movingMs) {
    var t = movingMs;
    for (final p in _off) {
      if (t <= p.$1) break;
      t += p.$2 - p.$1;
    }
    return math.min(t, elapsedMs);
  }

  int _offWithin(int aMs, int bMs) {
    var ms = 0;
    for (final p in _off) {
      final lo = math.max(p.$1, aMs), hi = math.min(p.$2, bMs);
      if (hi > lo) ms += hi - lo;
    }
    return ms;
  }

  /// Whether recording stopped somewhere between the samples [a] and [b].
  bool _overGap(Sample a, Sample b) =>
      _run.gaps.any((g) => g.t1Ms > g.t0Ms && a.tMs < g.t1Ms && b.tMs > g.t0Ms);

  /// Metres between [fromM] and [toM] that the file added on samples inside
  /// stops, or over a recording gap. By ground, not by time: a unit owns its
  /// own part of a jump, on whichever side of the mark the clock stood.
  double _offM(double fromM, double toM) {
    if (_off.isEmpty) return 0;
    final s = _run.samples;
    var m = 0.0;
    for (var i = 1; i < s.length; i++) {
      final a = s[i - 1], b = s[i];
      if (b.distM <= a.distM || b.distM <= fromM || a.distM >= toM) continue;
      final inOff = _off.any((p) => a.tMs >= p.$1 && b.tMs <= p.$2);
      final overGap = _run.gaps.any((g) => a.tMs <= g.t0Ms && b.tMs >= g.t1Ms);
      if (!inOff && !overGap) continue;
      m += math.min(b.distM, toM) - math.max(a.distM, fromM);
    }
    return m;
  }

  /// A reading holds until the next one, 5 s at most: a strap that drops out
  /// does not credit minutes to its last value. A watch that saved a point
  /// less often says so, and its readings hold that long.
  int _holdMs(int tMs) {
    var step = 0;
    for (final r in _run.watch?.rateChanges ?? const <RateChange>[]) {
      if (r.atMs <= tMs) step = r.rateS;
    }
    return math.max(5000, step * 1000);
  }

  /// Calls [each] with every heart-rate reading in [aMs, bMs] and the moving
  /// ms it stands for.
  void _eachHr(int aMs, int bMs, void Function(int hr, int ms) each) {
    final s = _run.samples;
    for (var i = 0; i < s.length; i++) {
      final hr = s[i].hr;
      if (hr == null) continue;
      final next = i + 1 < s.length ? s[i + 1].tMs : elapsedMs;
      final lo = math.max(s[i].tMs, aMs);
      final hi = math.min(math.min(next, s[i].tMs + _holdMs(s[i].tMs)), bMs);
      if (hi <= lo) continue;
      final ms = hi - lo - _offWithin(lo, hi);
      if (ms > 0) each(hr, ms);
    }
  }

  List<double> _hrMs(int aMs, int bMs, HrZones zones) {
    final out = List<double>.filled(6, 0);
    _eachHr(aMs, bMs, (hr, ms) => out[zones.zoneOf(hr)] += ms);
    return out;
  }

  static int _sum(List<(int, int)> spans) =>
      spans.fold(0, (a, p) => a + p.$2 - p.$1);

  /// [parts] (ms) as whole seconds adding up to [total]: rounded down, the
  /// seconds left going to the largest remainders. A part of zero stays zero.
  static List<int> wholeSeconds(List<double> parts, int total) {
    final out = [for (final p in parts) p ~/ 1000];
    final order = [
      for (var i = 0; i < parts.length; i++)
        if (parts[i] > 0) i,
    ]..sort((a, b) => (parts[b] % 1000).compareTo(parts[a] % 1000));
    var left = total - out.fold(0, (a, b) => a + b);
    for (final i in order) {
      if (left <= 0) break;
      out[i]++;
      left--;
    }
    return out;
  }

  /// Spans clipped to the run, sorted, and joined where they touch.
  static List<(int, int)> _merged(List<Span> spans, int end) {
    final clipped = [
      for (final p in spans)
        if (p.t1Ms > 0 && p.t0Ms < end && p.t1Ms > p.t0Ms)
          (math.max(0, p.t0Ms), math.min(end, p.t1Ms)),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final out = <(int, int)>[];
    for (final c in clipped) {
      if (out.isNotEmpty && c.$1 <= out.last.$2) {
        out.last = (out.last.$1, math.max(out.last.$2, c.$2));
      } else {
        out.add(c);
      }
    }
    return out;
  }
}
