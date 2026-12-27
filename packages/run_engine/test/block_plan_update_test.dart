import 'dart:math' as math;

import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

/// What an app update does to a block that is already running: the plan as the
/// app resolved it at commit 56e51dd5 (before runs could count as eased),
/// against how it does now, over the same runs. Nothing is saved by the
/// resolver, so on the day of the update the new answer simply replaces the old
/// one.
///
/// [_Old] is a frozen copy of `BlockResolver` and its date/pace helpers from
/// commit `56e51dd5` (`git show 56e51dd5:packages/run_engine/lib/src/engine/block_plan.dart`).
/// It never calls the new resolver or date/easing code. Do not "fix" it.
class _OldView {
  const _OldView({
    required this.weeks,
    required this.weekStarts,
    required this.weekEnds,
    required this.currentWeek,
    required this.shifts,
    this.next,
    this.nextIsNextWeek = false,
  });

  final List<List<BlockSessionState>> weeks;
  final List<DateTime> weekStarts;
  final List<DateTime> weekEnds;
  final int? currentWeek;
  final int shifts;
  final BlockSessionState? next;
  final bool nextIsNextWeek;

  List<Map<String, String>> get ticks => [
    for (final week in weeks)
      {
        for (final s in week)
          if (s.runId != null) s.session.id: s.runId!,
      },
  ];
}

abstract final class _Old {
  static const int _weeks = 4;
  static const int _maxShifts = 2;
  static const double _veryHardIntensity = 0.95;
  static const double _veryHardMinutes = 20;
  static const double _structuredMinutes = 10;
  static const _weekday = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  static DateTime _addDays(DateTime d, int n) =>
      DateTime(d.year, d.month, d.day + n);

  static int _calendarDays(DateTime a, DateTime b) => DateTime.utc(
    b.year,
    b.month,
    b.day,
  ).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

  static DateTime _firstMonday(DateTime start) {
    final d = _dateOnly(start);
    return _addDays(d, 8 - d.weekday);
  }

  static DateTime _weekStart(DateTime start, int week, int shifts) => week == 1
      ? _addDays(_dateOnly(start), 7 * shifts)
      : _addDays(_firstMonday(start), 7 * (week - 2 + shifts));

  static DateTime _weekEnd(DateTime start, int week, int shifts) =>
      _addDays(_firstMonday(start), 7 * (week - 1 + shifts));

  static int _round5(int v) => (v / 5).round() * 5;

  static double? _threshold(double vdot) {
    if (!vdot.isFinite || vdot <= 0) return null;
    var lo = 2000.0, hi = 30000.0;
    for (var i = 0; i < 50; i++) {
      final mid = (lo + hi) / 2;
      final t = RacePercentileNorms.equivalentSeconds(vdot, mid);
      if (t == null) return null;
      if (t < 3600) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return 3600 / ((lo + hi) / 2 / 1000);
  }

  static double? _intensity(double? truePaceSecPerKm, double? vdot) {
    if (truePaceSecPerKm == null || truePaceSecPerKm <= 0 || vdot == null) {
      return null;
    }
    final th = _threshold(vdot);
    return th == null ? null : th / truePaceSecPerKm;
  }

  static _OldView resolve(
    BlockPlan plan,
    List<PlanRun> runs, {
    required DateTime now,
    double? vdot,
    LoadFlag? load,
  }) {
    final sorted = [...runs.where((r) => !r.start.isBefore(plan.start))]
      ..sort((a, b) => a.start.compareTo(b.start));
    final today = _dateOnly(now);
    var shifts = 0;
    final byWeek = <List<BlockSession>>[
      for (var w = 1; w <= _weeks; w++)
        [
          for (final s in plan.sessions)
            if (s.week == w) s,
        ],
    ];
    final starts = <DateTime>[];
    final matches = <Map<String, String>>[];
    final ends = <DateTime>[];
    for (var w = 1; w <= _weeks; w++) {
      var ws = _weekStart(plan.start, w, shifts);
      var we = _weekEnd(plan.start, w, shifts);
      var m = _match(byWeek[w - 1], sorted, ws, we);
      while (!today.isBefore(we) &&
          m.isEmpty &&
          !sorted.any((r) => _structured(r) && _inWeek(r, ws, we)) &&
          shifts < _maxShifts) {
        shifts++;
        ws = _weekStart(plan.start, w, shifts);
        we = _weekEnd(plan.start, w, shifts);
        m = _match(byWeek[w - 1], sorted, ws, we);
      }
      starts.add(ws);
      ends.add(we);
      matches.add(m);
    }
    int? current;
    for (var w = 1; w <= _weeks; w++) {
      if (today.isBefore(ends[w - 1])) {
        current = w;
        break;
      }
    }
    final out = <List<BlockSessionState>>[];
    var nextFound = false;
    BlockSessionState? next;
    var nextIsNextWeek = false;
    for (var w = 1; w <= _weeks; w++) {
      final ws = starts[w - 1];
      final m = matches[w - 1];
      final past = current == null || w < current;
      final states = <BlockSessionState>[];
      final undone = [
        for (final s in byWeek[w - 1])
          if (!m.containsKey(s.id)) s,
      ];
      final dropped = <String>{};
      if (w == current) {
        final ranToday = sorted.any((r) => _dateOnly(r.start) == today);
        var from = today.isBefore(ws) ? ws : today;
        if (ranToday && !today.isBefore(ws)) from = _addDays(today, 1);
        final room = math.max(0, _calendarDays(from, ends[w - 1]));
        if (undone.length > room) {
          final order = [...undone]
            ..sort((a, b) {
              final c = a.role.index.compareTo(b.role.index);
              return c != 0 ? c : b.dayOffset.compareTo(a.dayOffset);
            });
          for (final s in order.take(undone.length - room)) {
            dropped.add(s.id);
          }
        }
      }
      for (final s in byWeek[w - 1]) {
        final date = _addDays(ws, s.dayOffset);
        if (m.containsKey(s.id)) {
          states.add(
            BlockSessionState(
              session: s,
              status: BlockStatus.done,
              date: date,
              runId: m[s.id],
            ),
          );
        } else if (past) {
          states.add(
            BlockSessionState(
              session: s,
              status: BlockStatus.missed,
              date: date,
              note: 'Missed. It is not added on top of the next week.',
            ),
          );
        } else if (dropped.contains(s.id)) {
          states.add(
            BlockSessionState(
              session: s,
              status: BlockStatus.missed,
              date: date,
              note: 'No room left this week, so it is skipped, not crammed in.',
            ),
          );
        } else {
          states.add(
            BlockSessionState(
              session: s,
              status: BlockStatus.planned,
              date: date,
            ),
          );
        }
      }
      out.add(states);
    }
    final hard = _lastVeryHardRun(sorted, now: now, vdot: vdot);
    final String? easeWhy = hard != null
        ? 'Your run on ${_weekday[hard.start.weekday - 1]} was a very hard '
              'one, so this is easier.'
        : load?.planReason;
    var easeLeft = hard != null ? 1 : (load?.easeCount ?? 0);
    for (var w = 1; w <= _weeks; w++) {
      if (current == null || w < current) continue;
      for (var i = 0; i < out[w - 1].length; i++) {
        if (out[w - 1][i].status != BlockStatus.planned) continue;
        final first = !nextFound;
        var st = out[w - 1][i];
        if (easeLeft > 0 && easeWhy != null && !st.session.isTest) {
          st = _soften(st, easeWhy);
          easeLeft--;
        }
        if (first) {
          st = _with(st, BlockStatus.next);
          next = st;
          nextIsNextWeek = w != current;
          nextFound = true;
        }
        out[w - 1][i] = st;
        if (!first && easeLeft == 0) break;
        if (first && easeLeft == 0) break;
      }
      if (nextFound && easeLeft == 0) break;
    }
    return _OldView(
      weeks: out,
      weekStarts: starts,
      weekEnds: ends,
      currentWeek: current,
      shifts: shifts,
      next: next,
      nextIsNextWeek: nextIsNextWeek,
    );
  }

  static BlockSessionState _soften(BlockSessionState st, String why) {
    final s = st.session;
    final BlockSession eased;
    switch (s.kind) {
      case BlockKind.interval:
      case BlockKind.goal:
        eased = s.copyWith(
          kind: BlockKind.easy,
          minutes: 30,
          clearPreset: true,
          isTest: false,
          reason: why,
        );
      case BlockKind.long:
        eased = s.copyWith(
          minutes: _round5(((s.minutes ?? 60) * 0.8).round()),
          reason: why,
        );
      case BlockKind.easy:
        eased = s.copyWith(
          minutes: math.max(15, _round5(((s.minutes ?? 30) * 0.8).round())),
          reason: why,
        );
    }
    return BlockSessionState(
      session: eased,
      status: st.status,
      date: st.date,
      softened: true,
    );
  }

  static BlockSessionState _with(BlockSessionState st, BlockStatus status) =>
      BlockSessionState(
        session: st.session,
        status: status,
        date: st.date,
        runId: st.runId,
        note: st.note,
        softened: st.softened,
      );

  static PlanRun? _lastVeryHardRun(
    List<PlanRun> runs, {
    required DateTime now,
    required double? vdot,
  }) {
    for (final r in runs.reversed) {
      if (now.difference(r.start).inDays >= 2) return null;
      if (r.kind != PlanRunKind.other || r.minutes < _veryHardMinutes) continue;
      final i = _intensity(r.truePaceSecPerKm, vdot);
      if (i != null && i >= _veryHardIntensity) return r;
    }
    return null;
  }

  static bool _inWeek(PlanRun r, DateTime weekStart, DateTime end) =>
      !r.start.isBefore(weekStart) && r.start.isBefore(end);

  static bool _structured(PlanRun r) =>
      r.kind != PlanRunKind.other && r.minutes >= _structuredMinutes;

  static Map<String, String> _match(
    List<BlockSession> sessions,
    List<PlanRun> runs,
    DateTime weekStart,
    DateTime end,
  ) {
    final out = <String, String>{};
    for (final r in runs) {
      if (!_inWeek(r, weekStart, end)) continue;
      BlockSession? best;
      var bestScore = 0;
      for (final s in sessions) {
        if (out.containsKey(s.id)) continue;
        final sc = _score(s, r);
        if (sc > bestScore) {
          best = s;
          bestScore = sc;
        }
      }
      if (best != null) out[best.id] = r.id;
    }
    return out;
  }

  static int _score(BlockSession s, PlanRun r) {
    final steady = r.kind == PlanRunKind.other;
    switch (s.kind) {
      case BlockKind.interval:
        return r.kind == PlanRunKind.intervals && r.templateId == s.presetId
            ? 3
            : 0;
      case BlockKind.goal:
        return steady && r.distanceM >= 5000 ? 3 : 0;
      case BlockKind.long:
        if (!steady) return 0;
        if (s.minDistanceM != null) {
          return r.distanceM >= s.minDistanceM! ? 3 : 0;
        }
        return r.minutes >= (s.minutes ?? 60) * 0.8 ? 2 : 0;
      case BlockKind.easy:
        return steady && r.minutes >= math.max(15, (s.minutes ?? 30) * 0.7)
            ? 1
            : 0;
    }
  }
}

void main() {
  final fileWatch = Stopwatch()..start();
  var totalCompared = 0;
  tearDownAll(() {
    fileWatch.stop();
    // ignore: avoid_print
    print(
      'UPDATE total histories compared: $totalCompared '
      'in ${(fileWatch.elapsedMilliseconds / 1000).toStringAsFixed(2)}s',
    );
  });

  final start = DateTime(2026, 10, 5); // a Monday

  /// A week by its runs in order: minutes of a plain run, 'L20' for 20 min
  /// with laps on it, 'H' for the week's hard session.
  const weeks = <String, List<Object>>{
    'skipped': [],
    'short 12': [12],
    'laps 20': ['L20'],
    'eased 16': [16],
    'eased 20': [20],
    '22': [22],
    'easy 30': [30],
    'long 50': [50],
    'hard': ['H'],
    'hard + eased 20': ['H', 20],
    '30 then 34': [30, 34],
    '34 then 30': [34, 30],
    '20 then 30': [20, 30],
    '22 then 30': [22, 30],
    '16 and 18': [16, 18],
    'full: hard, 30, 50': ['H', 30, 50],
    'hard, 20, 34': ['H', 20, 34],
    '34, 30, 26': [34, 30, 26],
    '20, 22, 50': [20, 22, 50],
  };

  /// Representative week shapes for the multi-week generated matrix.
  const matrixWeeks = [
    'skipped',
    'short 12',
    'laps 20',
    'eased 16',
    'eased 20',
    '22',
    'easy 30',
    'long 50',
    'hard',
    '30 then 34',
    '34 then 30',
    'full: hard, 30, 50',
  ];

  const threeWeekShapes = [
    'skipped',
    'short 12',
    'laps 20',
    'eased 16',
    '22',
    'easy 30',
    'hard',
    '30 then 34',
    'full: hard, 30, 50',
  ];

  List<PlanRun> runsOf(BlockPlan plan, List<String> history) {
    final out = <PlanRun>[];
    for (final (w, name) in history.indexed) {
      for (final (i, x) in weeks[name]!.indexed) {
        final at = plan.start.add(Duration(days: 7 * w + i * 2, hours: 7));
        final hard = x == 'H'
            ? plan.sessions
                  .where((s) => s.week == w + 1 && s.kind == BlockKind.interval)
                  .firstOrNull
            : null;
        final min = hard != null
            ? 40
            : x is int
            ? x
            : 20;
        out.add(
          PlanRun(
            id: 'w${w + 1}r${i + 1}',
            start: at,
            movingMs: min * 60000,
            distanceM: min * 150.0,
            kind: hard == null ? PlanRunKind.other : PlanRunKind.intervals,
            templateId: hard?.presetId,
            plain: x is int,
          ),
        );
      }
    }
    return out;
  }

  /// What differs, by name; empty when the runner sees the same plan.
  Set<String> differences(
    BlockPlan plan,
    List<PlanRun> runs,
    DateTime now, {
    void Function(_OldView old, BlockView v)? also,
  }) {
    final old = _Old.resolve(plan, runs, now: now);
    final v = BlockResolver.resolve(plan, runs, now: now);
    also?.call(old, v);
    final out = <String>{};
    if (v.shifts != old.shifts) out.add('block shift');
    if (v.currentWeek != old.currentWeek) out.add('current week');
    var moved = false;
    final oldTicks = old.ticks;
    for (final (i, week) in v.weeks.indexed) {
      final past = v.currentWeek == null || i + 1 < v.currentWeek!;
      final from = v.weekStarts[i];
      final sameDates = from == old.weekStarts[i];
      final when =
          '${sameDates ? 'same dates' : 'other dates'}, '
          '${past ? 'past week' : 'open week'}';
      if (!sameDates && !moved) {
        // Where the two part: a week that ticks only runs the old rule gave
        // nothing for. Nothing else in the new matching moves a block.
        moved = true;
        expect(from.isBefore(old.weekStarts[i]), isTrue);
        final ticked = week.where((s) => s.runId != null);
        expect(ticked, isNotEmpty);
        for (final s in ticked) {
          final r = runs.firstWhere((r) => r.id == s.runId);
          expect(_Old._score(s.session, r), 0);
        }
      }
      final done = {
        for (final s in week)
          if (s.runId != null) s.session.id: s.runId!,
      };
      final was = oldTicks[i];
      if (was.keys.any((k) => !done.containsKey(k))) {
        out.add('$when: a tick is lost');
      }
      if (done.keys.any((k) => !was.containsKey(k))) {
        out.add('$when: a new tick');
      }
      if (done.keys.any((k) => was.containsKey(k) && was[k] != done[k])) {
        out.add('$when: another run has the tick');
      }
      if (week.any((s) => s.eased && was.containsKey(s.session.id))) {
        out.add('$when: DONE now reads EASED');
      }
    }
    return out;
  }

  final planCache = <(IdentityLane, int, DateTime), BlockPlan>{};
  final legacyCache = <(IdentityLane, int, DateTime), BlockPlan>{};

  BlockPlan plan(IdentityLane lane, int n, {DateTime? at}) {
    final s = at ?? start;
    return planCache.putIfAbsent((
      lane,
      n,
      s,
    ), () => BlockPlanner.build(lane: lane, perWeek: n, start: s));
  }

  BlockPlan legacyOf(BlockPlan p) {
    final j = p.toJson()..remove('easedCounts');
    return BlockPlan.tryParse(j)!;
  }

  BlockPlan legacyPlan(IdentityLane lane, int n, {DateTime? at}) {
    final s = at ?? start;
    return legacyCache.putIfAbsent((
      lane,
      n,
      s,
    ), () => legacyOf(plan(lane, n, at: s)));
  }

  /// Proves that with easedCounts false, frozen 56e51dd5 and the new resolver
  /// give the exact same plan: shifts, currentWeek, weekStarts, weekEnds, next,
  /// nextIsNextWeek, every session's exact status (done, next, planned,
  /// missed/dropped), dates, runIds, softened state/size, and zero eased.
  BlockView expectSameAsOld(
    BlockPlan legacy,
    List<PlanRun> runs,
    DateTime now, {
    double? vdot,
    LoadFlag? load,
    String? reason,
  }) {
    expect(legacy.easedCounts, isFalse, reason: reason);
    totalCompared++;
    final old = _Old.resolve(legacy, runs, now: now, vdot: vdot, load: load);
    final v = BlockResolver.resolve(
      legacy,
      runs,
      now: now,
      vdot: vdot,
      load: load,
    );
    expect(v.shifts, old.shifts, reason: reason);
    expect(v.currentWeek, old.currentWeek, reason: reason);
    expect(v.weekStarts, old.weekStarts, reason: reason);
    expect(v.weekEnds, old.weekEnds, reason: reason);
    expect(v.easedCount, 0, reason: reason);
    expect(v.nextIsNextWeek, old.nextIsNextWeek, reason: reason);

    void expectState(
      BlockSessionState got,
      BlockSessionState want,
      String tag,
    ) {
      expect(got.session.id, want.session.id, reason: tag);
      expect(got.status, want.status, reason: tag);
      expect(got.date, want.date, reason: tag);
      expect(got.runId, want.runId, reason: tag);
      expect(got.softened, want.softened, reason: tag);
      expect(got.eased, isFalse, reason: tag);
      expect(got.session.kind, want.session.kind, reason: tag);
      expect(got.session.minutes, want.session.minutes, reason: tag);
      expect(got.session.presetId, want.session.presetId, reason: tag);
      expect(got.session.reps, want.session.reps, reason: tag);
      expect(got.session.isTest, want.session.isTest, reason: tag);
      if (want.status == BlockStatus.missed &&
          old.currentWeek != null &&
          want.session.week == old.currentWeek) {
        expect(got.note, want.note, reason: tag);
      }
    }

    if (old.next == null) {
      expect(v.next, isNull, reason: '$reason next');
    } else {
      expect(v.next, isNotNull, reason: '$reason next');
      expectState(v.next!, old.next!, '$reason next');
    }

    expect(v.weeks.length, old.weeks.length, reason: reason);
    for (final (i, week) in v.weeks.indexed) {
      final oldWeek = old.weeks[i];
      expect(week.length, oldWeek.length, reason: '$reason week ${i + 1}');
      for (final (j, s) in week.indexed) {
        expectState(s, oldWeek[j], '$reason w${i + 1} ${s.session.id}');
      }
    }
    return v;
  }

  test('one finished week, every kind: easedCounts false vs true', () {
    final p = plan(IdentityLane.aerobic, 3); // hard, easy 30, long 45
    final oldP = legacyPlan(IdentityLane.aerobic, 3);
    final now = start.add(const Duration(days: 8, hours: 10));
    final lines = <String>[];
    var easedDiffs = 0;
    for (final name in weeks.keys) {
      final runs = runsOf(p, [name]);
      expectSameAsOld(oldP, runs, now, reason: name);
      String show(int? week, int shifts, Map<String, String> ticks) =>
          'week $week, moved $shifts, ticks ${ticks.length}';
      final d = differences(
        p,
        runs,
        now,
        also: (old, v) => lines.add(
          '$name | ${show(old.currentWeek, old.shifts, old.ticks.first)} | '
          '${show(v.currentWeek, v.shifts, {for (final s in v.weeks.first)
            if (s.runId != null) s.session.id: s.runId!})}, eased ${v.weeks.first.where((s) => s.eased).length} | ',
        ),
      );
      if (d.isNotEmpty) easedDiffs++;
      lines.last += d.isEmpty ? 'same' : d.join('; ');
    }
    expect(easedDiffs, greaterThan(0));
    // ignore: avoid_print
    print('UPDATE one week (${weeks.length} histories)\n${lines.join('\n')}');
  });

  test('targeted legacy parity: 0 ms today, week 4 test, softening, mid-week start, 6/week, swaps', () {
    var compared = 0;
    BlockView verify(
      BlockPlan legacy,
      List<PlanRun> runs,
      DateTime now, {
      double? vdot,
      LoadFlag? load,
      required String reason,
    }) {
      compared++;
      return expectSameAsOld(
        legacy,
        runs,
        now,
        vdot: vdot,
        load: load,
        reason: reason,
      );
    }

    // 1. A run of 0 ms today (triggers ranToday drop in legacy 56e51dd5).
    final p6 = legacyPlan(IdentityLane.aerobic, 6);
    for (final day in [2, 5, 6]) {
      final now = start.add(Duration(days: day, hours: 10));
      final zeroToday = PlanRun(
        id: 'z$day',
        start: start.add(Duration(days: day, hours: 7)),
        movingMs: 0,
        distanceM: 0,
        kind: PlanRunKind.other,
        plain: true,
      );
      final v = verify(p6, [zeroToday], now, reason: '0 ms today day $day');
      expect(
        v.weeks[0].any((s) => s.status == BlockStatus.missed),
        isTrue,
        reason: '0 ms today day $day should drop at least one session',
      );
    }

    // 2. Week 4 with its test, across all four lanes (before, softened-check,
    // after, and finished).
    final w4 = start.add(const Duration(days: 21));
    const hotLoad = LoadFlag(
      trigger: LoadTrigger.load,
      loadRatio: 1.6,
      distanceRatio: 1.1,
    );
    for (final lane in IdentityLane.values) {
      for (final n in [3, 6]) {
        final p = legacyPlan(lane, n);
        final w1to3 = [
          for (var w = 0; w < 3; w++)
            PlanRun(
              id: 'w$w',
              start: start.add(Duration(days: 7 * w, hours: 7)),
              movingMs: 70 * 60000,
              distanceM: 12000,
              kind: PlanRunKind.other,
              plain: true,
            ),
        ];
        final testSession = p.sessions.firstWhere((s) => s.isTest);
        final before = verify(
          p,
          w1to3,
          w4.add(const Duration(hours: 10)),
          load: hotLoad,
          reason: '${lane.name} x$n w4 before test',
        );
        expect(before.currentWeek, 4);
        expect(before.next!.session.isTest, isTrue);
        expect(before.next!.softened, isFalse);

        final testRun = switch (testSession.kind) {
          BlockKind.interval => PlanRun(
            id: 'test',
            start: w4.add(const Duration(hours: 7)),
            movingMs: 40 * 60000,
            distanceM: 7000,
            kind: PlanRunKind.intervals,
            templateId: testSession.presetId,
          ),
          BlockKind.goal => PlanRun(
            id: 'test',
            start: w4.add(const Duration(hours: 7)),
            movingMs: 24 * 60000,
            distanceM: 5200,
            kind: PlanRunKind.other,
          ),
          BlockKind.long => PlanRun(
            id: 'test',
            start: w4.add(const Duration(hours: 7)),
            movingMs: 85 * 60000,
            distanceM: 15500,
            kind: PlanRunKind.other,
          ),
          BlockKind.easy => throw StateError('unexpected easy test'),
        };
        final after = verify(
          p,
          [...w1to3, testRun],
          w4.add(const Duration(days: 1, hours: 10)),
          reason: '${lane.name} x$n w4 after test',
        );
        expect(
          after.all.firstWhere((s) => s.session.id == testSession.id).status,
          BlockStatus.done,
        );
        final finished = verify(
          p,
          [...w1to3, testRun],
          w4.add(const Duration(days: 8, hours: 10)),
          reason: '${lane.name} x$n after block',
        );
        expect(finished.currentWeek, isNull);
        expect(finished.next, isNull);
      }
    }

    // 3. Softened sessions: very hard run yesterday and load flags (1 and 2
    // sessions, including wrapping into next week).
    const vdot = 45.0;
    final th = BlockPaces.threshold(vdot)!;
    final aero3 = legacyPlan(IdentityLane.aerobic, 3);
    final hardYesterday = PlanRun(
      id: 'hard',
      start: start.add(const Duration(hours: 7)),
      movingMs: 35 * 60000,
      distanceM: 7500,
      kind: PlanRunKind.other,
      truePaceSecPerKm: th * 0.96,
    );
    final vHard = verify(
      aero3,
      [hardYesterday],
      start.add(const Duration(days: 1, hours: 10)),
      vdot: vdot,
      reason: 'softened by very hard run',
    );
    expect(vHard.next!.softened, isTrue);

    for (final flag in const [
      LoadFlag(trigger: LoadTrigger.load, loadRatio: 1.3, distanceRatio: 1.0),
      hotLoad,
      LoadFlag(
        trigger: LoadTrigger.distance,
        loadRatio: 1.0,
        distanceRatio: 1.35,
      ),
    ]) {
      final vFlag = verify(
        aero3,
        [],
        start.add(const Duration(hours: 10)),
        load: flag,
        reason: 'softened by load ${flag.trigger.name} ${flag.loadRatio}',
      );
      expect(vFlag.all.where((s) => s.softened).length, flag.easeCount);
    }
    // All of week 1 done: nextIsNextWeek and softening carry into week 2.
    final allW1 = runsOf(plan(IdentityLane.aerobic, 3), ['full: hard, 30, 50']);
    final vNextWeek = verify(
      aero3,
      allW1,
      start.add(const Duration(days: 5, hours: 10)),
      load: hotLoad,
      reason: 'nextIsNextWeek softened',
    );
    expect(vNextWeek.nextIsNextWeek, isTrue);
    expect(vNextWeek.next!.softened, isTrue);

    // 4. Mid-week block starts (Thu and Sat), including shifts and drops.
    for (final midStart in [DateTime(2026, 10, 8), DateTime(2026, 10, 10)]) {
      for (final n in [2, 3, 5, 6]) {
        final p = legacyPlan(IdentityLane.aerobic, n, at: midStart);
        for (final day in [0, 2, 4, 8, 12]) {
          final now = midStart.add(Duration(days: day, hours: 10));
          verify(
            p,
            [],
            now,
            reason: 'mid-week ${midStart.weekday} x$n empty day $day',
          );
          verify(
            p,
            [
              PlanRun(
                id: 'r1',
                start: midStart.add(const Duration(hours: 7)),
                movingMs: 30 * 60000,
                distanceM: 5000,
                kind: PlanRunKind.other,
              ),
              PlanRun(
                id: 'r2',
                start: midStart.add(const Duration(days: 5, hours: 7)),
                movingMs: 50 * 60000,
                distanceM: 8000,
                kind: PlanRunKind.other,
              ),
            ],
            now,
            reason: 'mid-week ${midStart.weekday} x$n runs day $day',
          );
        }
      }
    }

    // 5. 6 runs a week across open-week days, drops, and shifts.
    for (final lane in [IdentityLane.aerobic, IdentityLane.long]) {
      final p = legacyPlan(lane, 6);
      for (final h in [
        ['skipped'],
        ['easy 30'],
        ['hard', 'eased 20'],
        ['30 then 34', 'long 50'],
        ['full: hard, 30, 50', '34, 30, 26'],
      ]) {
        final runs = runsOf(plan(lane, 6), h);
        for (final day in [0, 3, 5, 6, 10, 13]) {
          verify(
            p,
            runs,
            start.add(Duration(days: day, hours: 10)),
            reason: '6/week ${lane.name} $h day $day',
          );
        }
      }
    }

    // 6. Swapped sessions (interval->tempo, interval->easy, easy->40, long shorter).
    final base = legacyPlan(IdentityLane.aerobic, 4);
    final w1Key = base.sessions[0];
    final w1Easy = base.sessions[1];
    final w1Long = base.sessions[3];
    final swappedPlans = [
      base.withSession(
        BlockPlanner.alternatives(w1Key)
            .firstWhere((a) => a.presetId == 'tempo'),
      ),
      base.withSession(
        BlockPlanner.alternatives(w1Key)
            .firstWhere((a) => a.kind == BlockKind.easy),
      ),
      base.withSession(
        BlockPlanner.alternatives(w1Easy).firstWhere((a) => a.minutes == 40),
      ),
      base.withSession(BlockPlanner.alternatives(w1Long).first),
    ];
    for (final (idx, sp) in swappedPlans.indexed) {
      final runs = [
        PlanRun(
          id: 't',
          start: start.add(const Duration(hours: 7)),
          movingMs: 35 * 60000,
          distanceM: 6000,
          kind: PlanRunKind.intervals,
          templateId: 'tempo',
        ),
        PlanRun(
          id: 'e',
          start: start.add(const Duration(days: 2, hours: 7)),
          movingMs: 28 * 60000,
          distanceM: 4500,
          kind: PlanRunKind.other,
        ),
        PlanRun(
          id: 'l',
          start: start.add(const Duration(days: 4, hours: 7)),
          movingMs: 32 * 60000,
          distanceM: 5200,
          kind: PlanRunKind.other,
        ),
      ];
      for (final day in [1, 5, 8]) {
        verify(
          sp,
          runs,
          start.add(Duration(days: day, hours: 10)),
          reason: 'swapped #$idx day $day',
        );
      }
    }

    // ignore: avoid_print
    print('UPDATE targeted legacy histories compared: $compared');
  });

  test('histories of up to three weeks: easedCounts false matches old, true applies new', () {
    final counts = <String, int>{};
    final example = <String, String>{};
    var all = 0, same = 0;
    void check(IdentityLane lane, int n, List<String> h, int day) {
      final p = plan(lane, n);
      final oldP = legacyPlan(lane, n);
      final runs = runsOf(p, h);
      final now = start.add(Duration(days: day, hours: 21));
      expectSameAsOld(
        oldP,
        runs,
        now,
        reason: '${lane.name} x$n day ${day + 1}: $h',
      );
      final d = differences(
        p,
        runs,
        now,
        also: (old, v) {
          // Only ever forwards, and only for a week that ticked nothing.
          expect(v.shifts, lessThanOrEqualTo(old.shifts), reason: '$h');
        },
      );
      all++;
      if (d.isEmpty) same++;
      for (final k in d) {
        counts[k] = (counts[k] ?? 0) + 1;
        example[k] ??= '${lane.name} x$n, day ${day + 1}: ${h.join(' / ')}';
      }
    }

    for (final a in matrixWeeks) {
      for (final b in matrixWeeks) {
        for (final lane in IdentityLane.values) {
          for (final n in [2, 3, 5, 6]) {
            for (final day in [9, 14]) {
              check(lane, n, [a, b], day);
            }
          }
        }
      }
    }
    for (final a in threeWeekShapes) {
      for (final b in threeWeekShapes) {
        for (final c in threeWeekShapes) {
          for (final day in [18, 22, 29]) {
            check(IdentityLane.aerobic, 3, [a, b, c], day);
          }
        }
      }
    }
    expect(same, lessThan(all));
    // ignore: avoid_print
    print(
      'UPDATE histories compared: $all, same $same\n'
      '${(counts.keys.toList()..sort()).map((k) => '$k: ${counts[k]} (e.g. ${example[k]})').join('\n')}',
    );
  }, timeout: const Timeout(Duration(minutes: 1)));
}
