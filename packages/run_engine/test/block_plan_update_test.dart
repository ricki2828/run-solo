import 'dart:math' as math;

import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

/// What an app update does to a block that is already running: the plan as the
/// app resolved it before runs could count as eased, against how it does now,
/// over the same runs. Nothing is saved by the resolver, so on the day of the
/// update the new answer simply replaces the old one.
///
/// [_Old] is a frozen copy of the matching at 89fe0a05. Do not "fix" it.
class _Old {
  _Old(BlockPlan plan, List<PlanRun> all, DateTime now) {
    final runs = [...all.where((r) => !r.start.isBefore(plan.start))]
      ..sort((a, b) => a.start.compareTo(b.start));
    final today = dateOnly(now);
    for (var w = 1; w <= BlockPlanner.weeks; w++) {
      final sessions = [
        for (final s in plan.sessions)
          if (s.week == w) s,
      ];
      var from = BlockPlanner.weekStart(plan.start, w, shifts);
      var to = BlockPlanner.weekEnd(plan.start, w, shifts);
      bool within(PlanRun r) => !r.start.isBefore(from) && r.start.isBefore(to);
      Map<String, String> match() {
        final out = <String, String>{};
        for (final r in runs.where(within)) {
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

      var m = match();
      while (!today.isBefore(to) &&
          m.isEmpty &&
          !runs.any(
            (r) => r.kind != PlanRunKind.other && r.minutes >= 10 && within(r),
          ) &&
          shifts < BlockPlanner.maxShifts) {
        shifts++;
        from = BlockPlanner.weekStart(plan.start, w, shifts);
        to = BlockPlanner.weekEnd(plan.start, w, shifts);
        m = match();
      }
      ticks.add(m);
      starts.add(from);
      if (current == null && today.isBefore(to)) current = w;
    }
  }

  int shifts = 0;
  int? current;
  final List<Map<String, String>> ticks = [];

  /// The first day of each week.
  final List<DateTime> starts = [];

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

  List<PlanRun> runsOf(BlockPlan plan, List<String> history) {
    final out = <PlanRun>[];
    for (final (w, name) in history.indexed) {
      for (final (i, x) in weeks[name]!.indexed) {
        final at = start.add(Duration(days: 7 * w + i * 2, hours: 7));
        final hard = x == 'H'
            ? plan.sessions.firstWhere(
                (s) => s.week == w + 1 && s.kind == BlockKind.interval,
              )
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
    void Function(_Old old, BlockView v)? also,
  }) {
    final old = _Old(plan, runs, now);
    final v = BlockResolver.resolve(plan, runs, now: now);
    also?.call(old, v);
    final out = <String>{};
    if (v.shifts != old.shifts) out.add('block shift');
    if (v.currentWeek != old.current) out.add('current week');
    var moved = false;
    for (final (i, week) in v.weeks.indexed) {
      final past = v.currentWeek == null || i + 1 < v.currentWeek!;
      final from = addDays(week.first.date, -week.first.session.dayOffset);
      final sameDates = from == old.starts[i];
      final when =
          '${sameDates ? 'same dates' : 'other dates'}, '
          '${past ? 'past week' : 'open week'}';
      if (!sameDates && !moved) {
        // Where the two part: a week that ticks only runs the old rule gave
        // nothing for. Nothing else in the new matching moves a block.
        moved = true;
        expect(from.isBefore(old.starts[i]), isTrue);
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
      final was = old.ticks[i];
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

  BlockPlan plan(IdentityLane lane, int n) =>
      BlockPlanner.build(lane: lane, perWeek: n, start: start);

  BlockPlan legacyOf(BlockPlan p) {
    final j = p.toJson()..remove('easedCounts');
    return BlockPlan.tryParse(j)!;
  }

  /// Proves that with easedCounts false, old and new give the exact same plan:
  /// same shifts, current week, week dates, ticks, runs, statuses, and zero
  /// eased sessions.
  void expectSameAsOld(
    BlockPlan legacy,
    List<PlanRun> runs,
    DateTime now, {
    String? reason,
  }) {
    expect(legacy.easedCounts, isFalse, reason: reason);
    final d = differences(
      legacy,
      runs,
      now,
      also: (old, v) {
        expect(v.shifts, old.shifts, reason: reason);
        expect(v.currentWeek, old.current, reason: reason);
        expect(v.easedCount, 0, reason: reason);
        expect(v.weekStarts, old.starts, reason: reason);
        for (final (i, week) in v.weeks.indexed) {
          final past = old.current == null || i + 1 < old.current!;
          final ticks = {
            for (final s in week)
              if (s.runId != null) s.session.id: s.runId!,
          };
          expect(ticks, old.ticks[i], reason: '$reason week ${i + 1}');
          for (final s in week) {
            expect(s.eased, isFalse, reason: '$reason ${s.session.id}');
            if (old.ticks[i].containsKey(s.session.id)) {
              expect(s.status, BlockStatus.done, reason: reason);
              expect(s.runId, old.ticks[i][s.session.id], reason: reason);
            } else {
              expect(s.runId, isNull, reason: reason);
              expect(s.status, isNot(BlockStatus.done), reason: reason);
              if (past) {
                expect(s.status, BlockStatus.missed, reason: reason);
              }
            }
          }
        }
      },
    );
    expect(d, isEmpty, reason: reason);
  }

  test('one finished week, every kind: easedCounts false vs true', () {
    final p = plan(IdentityLane.aerobic, 3); // hard, easy 30, long 45
    final oldP = legacyOf(p);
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
          '$name | ${show(old.current, old.shifts, old.ticks.first)} | '
          '${show(v.currentWeek, v.shifts, {for (final s in v.weeks.first)
            if (s.runId != null) s.session.id: s.runId!})}, eased ${v.weeks.first.where((s) => s.eased).length} | ',
        ),
      );
      if (d.isNotEmpty) easedDiffs++;
      lines.last += d.isEmpty ? 'same' : d.join('; ');
    }
    expect(easedDiffs, greaterThan(0));
    // ignore: avoid_print
    print('UPDATE one week\n${lines.join('\n')}');
  });

  test('histories of up to three weeks: easedCounts false matches old, true applies new', () {
    final counts = <String, int>{};
    final example = <String, String>{};
    var all = 0, same = 0;
    void check(IdentityLane lane, int n, List<String> h, int day) {
      final p = plan(lane, n);
      final oldP = legacyOf(p);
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

    for (final a in weeks.keys) {
      for (final b in weeks.keys) {
        for (final lane in IdentityLane.values) {
          for (final n in [2, 3, 4, 5]) {
            for (final day in [9, 13, 14, 16]) {
              check(lane, n, [a, b], day);
            }
          }
        }
        for (final c in weeks.keys) {
          for (final day in [18, 22, 29]) {
            check(IdentityLane.aerobic, 3, [a, b, c], day);
          }
        }
      }
    }
    expect(same, lessThan(all));
    // ignore: avoid_print
    print(
      'UPDATE histories: $all, same $same\n'
      '${(counts.keys.toList()..sort()).map((k) => '$k: ${counts[k]} (e.g. ${example[k]})').join('\n')}',
    );
  }, timeout: const Timeout(Duration(minutes: 3)));
}
