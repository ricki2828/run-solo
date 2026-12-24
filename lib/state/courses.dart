/// K1 app half: course names (`files/state/courses.json`), official-time
/// entry checks and the per-course board fold. The engine owns course ids
/// (`ParkrunCourses`) and the official-time rules; names are app state only
/// and never go in a sidecar. The event's own name only ever comes from
/// `kEventNames` (tools/check_event_names.py).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../app/event_names.dart';
import '../app/format.dart';
import '../platform/gateway.dart' show RecordMode, Units;
import 'history_store.dart';

abstract class CourseNamesStore {
  Future<Map<String, String>> load();
  Future<void> save(Map<String, String> names);
}

class MemoryCourseNamesStore implements CourseNamesStore {
  MemoryCourseNamesStore([Map<String, String>? initial])
    : names = {...?initial};
  Map<String, String> names;

  @override
  Future<Map<String, String>> load() async => {...names};

  @override
  Future<void> save(Map<String, String> names) async => this.names = {...names};
}

/// `{"schema": 1, "names": {id: name}}`; a missing or damaged file reads as
/// no names (every course shows its default label).
class FileCourseNamesStore implements CourseNamesStore {
  FileCourseNamesStore(this.stateDir);
  final Directory stateDir;
  static const int schema = 1;

  File get file => File('${stateDir.path}/courses.json');

  @override
  Future<Map<String, String>> load() async {
    try {
      if (!await file.exists()) return {};
      final j = jsonDecode(await file.readAsString());
      if (j is! Map || j['names'] is! Map) return {};
      return {
        for (final e in (j['names'] as Map).entries)
          if (e.key is String && e.value is String && '${e.value}'.isNotEmpty)
            e.key as String: e.value as String,
      };
    } catch (e) {
      debugPrint('courses: damaged file, no names ($e)');
      return {};
    }
  }

  @override
  Future<void> save(Map<String, String> names) async {
    await stateDir.create(recursive: true);
    final tmp = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    await tmp.writeAsString(
      jsonEncode({'schema': schema, 'names': names}),
      flush: true,
    );
    await tmp.rename(file.path);
  }
}

class CourseNamesController extends ChangeNotifier {
  CourseNamesController(this._store);
  final CourseNamesStore _store;
  Map<String, String> _names = const {};
  Future<void> _writes = Future.value();

  static const int maxLength = 40;

  Future<void> load() async {
    _names = await _store.load();
    notifyListeners();
  }

  /// Synchronous seed for tests and the fake APK.
  void preload(Map<String, String> names) => _names = {...names};

  /// The runner's name, or null (callers fall back to [CourseLabels]).
  String? nameOf(String courseId) => _names[courseId];

  /// Blank clears the name back to the default label.
  Future<void> rename(String courseId, String name) {
    final n = name.trim();
    final clipped = n.length > maxLength ? n.substring(0, maxLength) : n;
    _names = {..._names};
    if (clipped.isEmpty) {
      _names.remove(courseId);
    } else {
      _names[courseId] = clipped;
    }
    notifyListeners();
    final snapshot = {..._names};
    final write = _writes.then((_) => _store.save(snapshot));
    // The caller sees a failure; the next write still runs.
    _writes = write.then((_) {}, onError: (Object _) {});
    return write;
  }
}

/// A run's course: the sidecar tag (memory store, loaded runs) or its
/// comparison key `<event key>:<id>` (the index, W5b).
String? courseIdOf(RunSummary r) {
  if (!r.isParkrun) return null;
  final tagged = r.parkrun?.courseId;
  if (tagged != null) return tagged;
  final key = r.comparisonKey;
  const prefix = '${engine.ComparisonKey.parkrun}:';
  return key != null && key.startsWith(prefix)
      ? key.substring(prefix.length)
      : null;
}

/// K1 at Start: the course whose known start (any of its runs' first fix)
/// is nearest to where the runner stands, within the engine's 150 m
/// cluster radius; null when no course is that close.
String? courseAt(List<RunSummary> runs, double lat, double lon) {
  String? best;
  var bestM = double.infinity;
  for (final r in runs) {
    final id = courseIdOf(r);
    final s = r.eventStart;
    if (id == null || s == null || r.missing) continue;
    final d = engine.haversineM(lat, lon, s.lat, s.lon);
    if (d <= engine.ParkrunCourses.clusterRadiusM && d < bestM) {
      bestM = d;
      best = id;
    }
  }
  return best;
}

/// Default labels: "Course 1", "Course 2" … in order of each course's first
/// run, so they stay put as runs are added.
class CourseLabels {
  CourseLabels(List<RunSummary> runs, this.names) : _order = _orderOf(runs);
  final CourseNamesController names;
  final List<String> _order;

  static List<String> _orderOf(List<RunSummary> runs) {
    final first = <String, DateTime>{};
    for (final r in runs) {
      final id = courseIdOf(r);
      if (id == null) continue;
      final have = first[id];
      if (have == null || r.start.isBefore(have)) first[id] = r.start;
    }
    return first.keys.toList()..sort((a, b) => first[a]!.compareTo(first[b]!));
  }

  /// Oldest first.
  List<String> get courseIds => _order;

  String labelOf(String courseId) {
    final n = names.nameOf(courseId);
    if (n != null) return n;
    final i = _order.indexOf(courseId);
    return i < 0 ? 'New course' : 'Course ${i + 1}';
  }
}

/// Parses "23:20", "23.20" or "1:02:05"; null when it is not a time.
int? parseFinishTime(String text) {
  final parts = text.trim().split(RegExp(r'[:.]'));
  if (parts.length < 2 || parts.length > 3) return null;
  final nums = parts.map(int.tryParse).toList();
  if (nums.any((n) => n == null || n < 0)) return null;
  final v = nums.cast<int>();
  if (v.skip(1).any((n) => n > 59)) return null;
  final s = v.length == 3 ? v[0] * 3600 + v[1] * 60 + v[2] : v[0] * 60 + v[1];
  return s > 0 ? s : null;
}

/// The GPS finish of an event run, seconds: the one 5 km rep as measured,
/// which the official time never replaces.
double? gpsFinishSeconds(engine.IntervalMetrics? m) {
  if (m == null || m.nominalRepMetres == null) return null;
  final pace = m.reps.isEmpty ? null : m.reps.first.paceSecPerKm;
  if (pace == null) return m.avgRepSeconds;
  return pace * m.nominalRepMetres! / 1000;
}

/// Why an official time cannot be used, or null when it is fine: the
/// engine's own rule (`ParkrunInfo.officialTimeProblem`, 12:00 to 1:30:00
/// and within 20% of the GPS finish), so the entry screen and the verdict
/// never disagree. Said plainly rather than dropped silently.
///
/// Without a GPS finish only a time far below [movingSeconds] is refused.
String? officialTimeProblem(
  int? seconds,
  double? gpsSeconds, {
  double? movingSeconds,
}) {
  if (seconds == null) {
    return 'Type the time as minutes and seconds, like 23:20.';
  }
  return engine.ParkrunInfo.officialTimeProblem(
    seconds,
    gpsSeconds: gpsSeconds,
    movingSeconds: gpsSeconds == null ? movingSeconds : null,
  );
}

@immutable
class CourseBoardEntry {
  const CourseBoardEntry({
    required this.run,
    required this.finishSeconds,
    required this.official,
    this.trueSeconds,
    this.byActual = false,
  });

  /// The board's switch is on Actual.
  final bool byActual;
  final RunSummary run;

  /// Official when entered and used, else the GPS finish.
  final double finishSeconds;
  final bool official;

  /// The finish at TRUE PACE (hills and heat taken out): what the board
  /// ranks and trends on. Null without a work pace.
  final double? trueSeconds;

  /// The time this entry ranks by: the true time, else the actual finish.
  double get rankSeconds =>
      byActual ? finishSeconds : trueSeconds ?? finishSeconds;
}

/// One course's board (plan §7 K1: best, last 5, trend, true column). A fold
/// over History until LB2's boards land.
@immutable
class CourseBoard {
  const CourseBoard({
    required this.courseId,
    required this.ranked,
    required this.last5,
    this.trendSecPerMonth,
  });
  final String courseId;

  /// Fastest first; ties go to the earlier date.
  final List<CourseBoardEntry> ranked;

  /// Newest first.
  final List<CourseBoardEntry> last5;

  /// Theil–Sen over the last 8 entries, seconds per 30 days (negative =
  /// quicker); null with fewer than 4 entries in 90 days.
  final double? trendSecPerMonth;

  CourseBoardEntry? get best => ranked.isEmpty ? null : ranked.first;

  /// Switching between True Pace and actual changes some time here.
  bool get hasTwins => ranked.any(
    // The course screen prints whole seconds, rounded.
    (e) =>
        e.trueSeconds != null &&
        e.trueSeconds!.round() != e.finishSeconds.round(),
  );

  /// 1-based rank of [runId], or null when it is not on the board.
  int? rankOf(String runId) {
    final i = ranked.indexWhere((e) => e.run.id == runId);
    return i < 0 ? null : i + 1;
  }

  static CourseBoard fold(
    List<RunSummary> runs,
    String courseId, {
    required DateTime now,
    bool actual = false,
  }) {
    final entries = <CourseBoardEntry>[];
    for (final r in runs) {
      if (courseIdOf(r) != courseId || r.missing) continue;
      final pace = r.workPaceSecPerKm;
      final nominal = r.spec?.steps.isEmpty ?? true
          ? null
          : r.spec!.steps.first.value;
      if (pace == null || nominal == null) continue;
      // Same gates as verdicts: indoor, noisy or flagged runs stay off.
      if (!r.eligibleAsPrior) continue;
      final finish = pace * nominal / 1000;
      final entered = r.parkrun?.officialTimeSeconds;
      final truePace = r.trueWorkPaceSecPerKm;
      entries.add(
        CourseBoardEntry(
          run: r,
          byActual: actual,
          finishSeconds: finish,
          official:
              r.indexedOfficialTime ??
              (entered != null && (finish - entered).abs() < 0.5),
          trueSeconds: truePace == null ? null : truePace * nominal / 1000,
        ),
      );
    }
    final ranked = List.of(entries)
      ..sort((a, b) {
        final c = a.rankSeconds.compareTo(b.rankSeconds);
        return c != 0 ? c : a.run.start.compareTo(b.run.start);
      });
    final newest = List.of(entries)
      ..sort((a, b) => b.run.start.compareTo(a.run.start));
    return CourseBoard(
      courseId: courseId,
      ranked: ranked,
      last5: newest.take(5).toList(),
      trendSecPerMonth: _trend(newest, now),
    );
  }

  static double? _trend(List<CourseBoardEntry> newestFirst, DateTime now) {
    final recent = newestFirst
        .where((e) => now.difference(e.run.start).inDays <= 90)
        .length;
    if (recent < 4) return null;
    final pts = [
      for (final e in newestFirst.take(8))
        (e.run.start.millisecondsSinceEpoch / 86400000.0, e.rankSeconds),
    ];
    final slopes = <double>[];
    for (var i = 0; i < pts.length; i++) {
      for (var j = i + 1; j < pts.length; j++) {
        final dx = pts[j].$1 - pts[i].$1;
        if (dx == 0) continue;
        slopes.add((pts[j].$2 - pts[i].$2) / dx);
      }
    }
    if (slopes.isEmpty) return null;
    slopes.sort();
    final n = slopes.length;
    final median = n.isOdd
        ? slopes[n ~/ 2]
        : (slopes[n ~/ 2 - 1] + slopes[n ~/ 2]) / 2;
    return median * 30;
  }
}

/// The shortest run the tag is offered on: GPS lost for a few minutes reads
/// well short of 5 km. Under 4.9 km the tag alone gives no place; the run page
/// says so and takes the official time.
const double kEventTagMinM = 4250;

/// Whether run detail offers "tag as the event" on [detail]: a finished
/// outdoor Free or Laps run of [kEventTagMinM] or more that was not started as the
/// event. A tagged run offers the way back instead ([eventTagged]).
bool canTagAsEvent(RunDetail detail) {
  if (eventTagged(detail) || startedAsEvent(detail)) return false;
  final mode = detail.summary.mode;
  return !detail.analysis.indoor &&
      (mode == RecordMode.free || mode == RecordMode.laps) &&
      detail.run.distanceM >= kEventTagMinM;
}

/// The runner tagged this finished run as the event.
bool eventTagged(RunDetail detail) =>
    detail.sidecar.parkrun?.eventTagged == true;

/// The run was started as the event session (not a later tag).
bool startedAsEvent(RunDetail detail) =>
    detail.run.session?.templateId == engine.SessionSpec.parkrunId;

/// The watch time the 5K board ranks a tagged run by (and the official time
/// is checked against), seconds: its GPS 5K window, else the whole elapsed
/// time of a clean 4.9 to 5 km run; null when neither stands.
double? eventWatchSeconds(RunDetail detail) =>
    engine.Leaderboards.eventWatchS(_eventInput(detail));

/// [detail] as the 5K board folds it in, tagged or started as the event.
engine.BoardInput _eventInput(RunDetail d) {
  final a = d.analysis;
  final efforts = _efforts(d);
  final clock = _eventClock(d, efforts);
  final official = d.sidecar.parkrun?.officialTimeSeconds;
  return engine.BoardInput(
    runId: d.run.id,
    date: d.summary.start,
    mode: a.mode,
    comparisonKey: a.comparisonKey,
    efforts: efforts,
    officialTimeMs: official == null ? null : official * 1000,
    runDistanceM: d.run.distanceM,
    runElapsedMs: clock.cleanMs,
    eventClockMs: clock.brokenMs,
    eventMovingMs: clock.movingMs,
    eventTagged: eventTagged(d),
  );
}

typedef _Efforts = Map<engine.BestEffortDistance, engine.BestEffort>;

_Efforts _efforts(RunDetail d) =>
    const engine.BestEffortFinder().find(d.run, d.analysis).efforts;

/// The run's time seen running, seconds, for the official time check when
/// there is no GPS 5K; null when not known.
double? eventMovingSeconds(RunDetail d) {
  final ms = _eventClock(d, _efforts(d)).movingMs;
  return ms > 0 ? ms / 1000 : null;
}

engine.EventClock _eventClock(RunDetail d, _Efforts efforts) =>
    engine.EventClock.of(
      d.run,
      indoor: d.analysis.indoor,
      noisy: d.analysis.noisy,
      has5k: efforts.containsKey(engine.BestEffortDistance.k5),
      warmUp: startedAsEvent(d) && d.run.session?.warmupSeconds != 0,
    );

/// Kept per loaded run: the page rebuilds often and the search reads the
/// whole trace.
final _fiveKLines = Expando<Map<bool, String?>>();

/// Where this run stands on the 5K board, for the run page: its time there,
/// or why it has none and what puts it there. An event run (started or
/// tagged) always gets a line; any other run only when it could be tagged,
/// went about 5 km and is missing from the board. Null when there is nothing
/// to say.
String? fiveKBoardLine(RunDetail d, {required Units units}) =>
    (_fiveKLines[d] ??= {}).putIfAbsent(
      units == Units.mi,
      () => _fiveKBoardLine(d, units),
    );

String? _fiveKBoardLine(RunDetail d, Units units) {
  final event = eventTagged(d) || startedAsEvent(d);
  final m = d.run.distanceM;
  final near = m <= engine.Leaderboards.eventClockMaxM;
  if (!event &&
      !(canTagAsEvent(d) && near && m >= engine.Leaderboards.eventShortMinM)) {
    return null;
  }
  final input = _eventInput(d);
  final reason = _eventClock(
    d,
    input.efforts,
  ).miss?.reasonIn(units == Units.mi ? engine.Units.mi : engine.Units.km);
  if (!event) {
    if (input.efforts.containsKey(engine.BestEffortDistance.k5)) return null;
    return 'Not on the 5K board: '
        '${reason ?? 'GPS read ${Fmt.distance(m, units)}'}. '
        'If this was ${kEventNames.parkrun}, tag it to add it.';
  }
  final row = engine.Leaderboards.membership(
    input,
  )[engine.BestEffortDistance.k5.key];
  if (row == null) {
    final why = d.analysis.indoor
        ? 'no GPS track'
        : m < engine.Leaderboards.eventShortMinM || !near
        ? 'GPS read ${Fmt.distance(m, units)}'
        : reason ?? 'no clean 5K in the GPS';
    return 'Not on the 5K board: $why. Enter your official time to add it.';
  }
  final at = 'On the 5K board at ${Fmt.clock((row.metric * 1000).round())}';
  if (row.official) return '$at, your official time.';
  if (!row.byClock) return '$at.';
  return '$at, start to finish'
      '${reason == null ? '' : ' ($reason)'}. '
      'An official time replaces it.';
}

final _needsOfficial = Expando<bool>();

/// [fiveKBoardLine] for the event's own panel after a run: only when the run
/// is off the board or placed by its clock, where an official time helps.
String? fiveKBoardNotice(RunDetail d, {required Units units}) {
  final needs = _needsOfficial[d] ??= () {
    final row = engine.Leaderboards.membership(
      _eventInput(d),
    )[engine.BestEffortDistance.k5.key];
    return row == null || row.byClock;
  }();
  return needs ? fiveKBoardLine(d, units: units) : null;
}
