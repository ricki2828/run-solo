import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/state/block_plan.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/run_index.dart';
import 'package:run_solo/state/sessions.dart';
import 'package:run_solo/state/settings.dart';

import '../run_fixtures.dart';

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('plan-'));
  tearDown(() => dir.delete(recursive: true));

  engine.BlockPlan plan0() => engine.BlockPlanner.build(
    lane: engine.IdentityLane.speed,
    perWeek: 4,
    start: DateTime(2026, 10, 5),
  );

  group('store', () {
    test('file round trip, then clear', () async {
      final store = FileBlockPlanStore(dir);
      expect(await store.load(), isNull);
      final p = plan0();
      await store.save(p);
      expect((await store.load())!.toJson(), p.toJson());
      await store.save(null);
      expect(await store.load(), isNull);
      expect(store.file.existsSync(), isFalse);
    });

    test('a damaged or newer file reads as no plan', () async {
      final store = FileBlockPlanStore(dir);
      await store.file.writeAsString('{not json');
      expect(await store.load(), isNull);
      await store.file.writeAsString('{"schema": 99}');
      expect(await store.load(), isNull);
    });
  });

  group('controller', () {
    test('create, swap one session, end', () async {
      final c = BlockPlanController(FileBlockPlanStore(dir));
      var ticks = 0;
      c.addListener(() => ticks++);
      await c.create(plan0());
      final first = c.plan!.sessions.first;
      final alt = engine.BlockPlanner.alternatives(first).first;
      await c.swap(alt);
      expect(c.plan!.sessions.first.swapped, isTrue);
      expect(c.plan!.sessions[1].toJson(), plan0().sessions[1].toJson());
      final back = BlockPlanController(FileBlockPlanStore(dir));
      await back.load();
      expect(back.plan!.sessions.first.swapped, isTrue);
      await c.end();
      expect(c.plan, isNull);
      expect(ticks, 3);
      await back.load();
      expect(back.plan, isNull);
    });
  });

  group('Start preset', () {
    test('4x4 sets reps; other presets set their own edit', () {
      final p = engine.BlockPlanner.build(
        lane: engine.IdentityLane.aerobic,
        perWeek: 4,
        start: DateTime(2026, 10, 5),
      );
      final four = p.sessions.firstWhere(
        (s) => s.week == 3 && s.role == engine.BlockRole.key,
      );
      final a = PlanStart.apply(four)(const AppSettings());
      expect(a.sessionId, engine.SessionSpec.norwegian4x4Id);
      expect(a.reps, 5);
      expect(a.goalRun, isFalse);
      final tempo = p.sessions.firstWhere((s) => s.presetId == 'tempo');
      final b = PlanStart.apply(tempo)(const AppSettings());
      expect(b.sessionId, 'tempo');
      expect(b.presetEdits['tempo']!.reps, tempo.reps);
      final easy = p.sessions.firstWhere(
        (s) => s.kind == engine.BlockKind.easy,
      );
      final c = PlanStart.apply(easy)(const AppSettings(goalRun: true));
      expect(c.lastMode, RecordMode.free);
      expect(c.goalRun, isFalse);
      final mid = engine.BlockPlanner.build(
        lane: engine.IdentityLane.mid,
        perWeek: 2,
        start: DateTime(2026, 10, 5),
      ).sessions.firstWhere((s) => s.isTest);
      final d = PlanStart.apply(mid)(const AppSettings());
      expect(d.goalRun, isTrue);
      expect(d.goalId, 'd5000');
    });
  });

  group('from History (FileRunStore, index rows only)', () {
    test('real runs tick the plan and size the baseline', () async {
      final d1 = DateTime(2026, 10, 5, 6);
      final store = FileRunStore(
        Directory('${dir.path}/runs'),
        profile: () => const engine.UserProfile(age: 40),
      );
      store.deriveBatch = FileRunStore.deriveInIsolate;
      await store.importBundles([
        engine.RunBundle(run: fourByFourFile(n: 1, start: d1)),
        engine.RunBundle(
          run: freeRunFile(n: 2, start: d1.add(const Duration(days: 1))),
        ),
      ]);
      final rows = await store.list();
      await store.derivedIdle;
      expect(rows.every((r) => r.analysis == null), isTrue);
      final ctx = PlanContext(
        runs: rows,
        scores: const {},
        now: d1.add(const Duration(days: 2)),
      );
      final kinds = {for (final r in ctx.planRuns) r.id: r.kind};
      expect(kinds.values, contains(engine.PlanRunKind.intervals));
      expect(kinds.values, contains(engine.PlanRunKind.other));
      expect(ctx.planRuns.every((r) => r.movingMs > 0), isTrue);
      final plan = engine.BlockPlanner.build(
        lane: engine.IdentityLane.aerobic,
        perWeek: 3,
        start: DateTime(2026, 10, 5),
      );
      final view = ctx.view(plan)!;
      expect(view.weeks[0][0].status, engine.BlockStatus.done);
      expect(view.weekDone, greaterThanOrEqualTo(1));
      await store.derivedIdle;
    });
  });

  group('dates are the runner\'s own wall clock', () {
    RunSummary run(String id, DateTime startUtc, int? offsetMin) => RunSummary(
      id: id,
      mode: RecordMode.intervals,
      start: startUtc,
      durationMs: 2400000,
      distanceM: 6000,
      laps: 4,
      utcOffsetMin: offsetMin,
      row: const IndexRow(lapCount: 4, movingMs: 2400000),
    );

    test('an SGT 6am run stored as UTC lands on its own Monday', () {
      // 22:00 UTC on Sunday 4 Oct is 06:00 Monday 5 Oct in Singapore.
      final sgt = run('sgt', DateTime.utc(2026, 10, 4, 22), 480);
      final w = PlanInputs.wallClock(sgt);
      expect([w.year, w.month, w.day, w.hour], [2026, 10, 5, 6]);
      expect(w.isUtc, isFalse);
      final plan = engine.BlockPlanner.build(
        lane: engine.IdentityLane.aerobic,
        perWeek: 3,
        start: DateTime(2026, 10, 5),
      );
      final ctx = PlanContext(
        runs: [sgt],
        scores: const {},
        now: DateTime(2026, 10, 5, 12),
      );
      expect(ctx.view(plan)!.weekDone, 1);
    });

    test(
      'a run before the recorded offset existed falls back to the phone',
      () {
        final r = run('old', DateTime.utc(2026, 10, 5, 3), null);
        final w = PlanInputs.wallClock(r);
        expect(w, DateTime.utc(2026, 10, 5, 3).toLocal());
      },
    );
  });

  group('Start preset keeps saved edits', () {
    test('a saved recovery edit survives the plan setting the reps', () {
      final rec = engine.SessionStep.recoveryDistance(300, rep: 1);
      final s = AppSettings(
        presetEdits: {'400s': PresetEdit(reps: 12, recovery: rec)},
      );
      final plan = engine.BlockPlanner.build(
        lane: engine.IdentityLane.speed,
        perWeek: 3,
        start: DateTime(2026, 10, 5),
      );
      final key = plan.sessions.first;
      final a = PlanStart.apply(key)(s);
      expect(a.presetEdits['400s']!.reps, key.reps);
      expect(a.presetEdits['400s']!.recovery, rec);
      final other = AppSettings(presetEdits: {'tempo': PresetEdit(reps: 4)});
      expect(PlanStart.apply(key)(other).presetEdits['tempo']!.reps, 4);
    });
  });

  group('text', () {
    final p = plan0();
    test('home line, today, next week and finished', () {
      final start = DateTime(2026, 10, 5);
      var v = engine.BlockResolver.resolve(p, [], now: start);
      expect(
        PlanText.homeLine(v, start),
        'This week: 0 of 4 done · Next: 6 × 400 m today',
      );
      v = engine.BlockResolver.resolve(
        p,
        [],
        now: start.subtract(const Duration(days: 3)),
      );
      expect(v.currentWeek, 1);
      v = engine.BlockResolver.resolve(
        p,
        [],
        now: start.add(const Duration(days: 90)),
      );
      expect(
        PlanText.homeLine(v, start),
        'Your 4 weeks are done: 0 of 16 sessions.',
      );
    });

    test('target line labels the pace an estimate; none without a VDOT', () {
      final rep = p.sessions.first;
      // No estimate: effort-only guidance, never nothing.
      final fallback = PlanText.targetLine(rep, null, Units.km);
      expect(fallback, contains('No pace estimate yet'));
      expect(fallback, isNot(contains('/km')));
      final easy = p.sessions.firstWhere(
        (s) => s.kind == engine.BlockKind.easy,
      );
      expect(
        PlanText.targetLine(easy, null, Units.km),
        contains('full sentences'),
      );
      final line = PlanText.targetLine(rep, 45, Units.km);
      expect(line, contains('estimate'));
      expect(line, contains('/km'));
    });

    test('a row and the hero show the pace alone, or nothing', () {
      final rep = p.sessions.first;
      expect(PlanText.rowTarget(rep, null, Units.km), isNull);
      expect(PlanText.blockTarget(p, null, Units.km), isNull);
      final pace = PlanText.rowTarget(rep, 45, Units.km)!;
      expect(pace, matches(RegExp(r'^\d:\d\d/km target$')));
      expect(
        PlanText.blockTarget(p, 45, Units.km),
        endsWith('target ${pace.split(' ').first}'),
      );
      // A 5K goal test names the time its pace gives over 5 km.
      final mid = engine.BlockPlanner.build(
        lane: engine.IdentityLane.mid,
        perWeek: 4,
        start: DateTime(2026, 10, 5),
      );
      final goal = mid.sessions.firstWhere((s) => s.isTest);
      expect(goal.kind, engine.BlockKind.goal);
      final row = PlanText.rowTarget(goal, 45, Units.km)!;
      final m = RegExp(r'^About (\d+):(\d\d), (\d):(\d\d)/km$')
          .firstMatch(row)!;
      final total = int.parse(m[1]!) * 60 + int.parse(m[2]!);
      final perKm = int.parse(m[3]!) * 60 + int.parse(m[4]!);
      expect(total, closeTo(perKm * 5, 3));
    });

    test('week tags and no em dashes anywhere', () {
      expect(PlanText.weekTag(p, 4), 'TEST WEEK');
      expect(PlanText.weekTag(p, 2), isNull);
      expect(PlanText.weekTag(plan0(), 1), isNull);
      expect(PlanText.shiftLine(1), isNot(contains('—')));
      expect(PlanText.shiftLine(2), contains('2 weeks'));
    });
  });

  test('the eased rule says every condition that applies', () {
    final p = plan0();
    engine.BlockSession of(engine.BlockKind kind, int minutes) =>
        p.sessions.firstWhere((s) => s.kind == kind).copyWith(minutes: minutes);
    final easy = PlanText.easedRule(p, of(engine.BlockKind.easy, 30))!;
    expect(
      easy,
      'A plain run counts from 15 min. '
      'With laps, a goal or an event it counts from 21 min. '
      'Under 25 min it is marked eased.',
    );
    expect(easy, isNot(contains('%')));
    expect(easy, isNot(contains('—')));
    final long = PlanText.easedRule(p, of(engine.BlockKind.long, 60))!;
    expect(
      long,
      'A plain run counts from 30 min. '
      'With laps, a goal or an event it counts from 48 min. '
      'It must also be longer than the week\'s easy run. '
      'Under 50 min it is marked eased.',
    );
    // A 5-runs/week plan has two easy runs in week 1: plural wording.
    final five = engine.BlockPlanner.build(
      lane: engine.IdentityLane.aerobic,
      perWeek: 5,
      start: DateTime(2026, 10, 5),
    );
    final longFive = PlanText.easedRule(
      five,
      five.sessions.firstWhere((s) => s.kind == engine.BlockKind.long),
    )!;
    expect(
      longFive,
      'A plain run counts from 23 min. '
      'With laps, a goal or an event it counts from 35 min. '
      'It must also be longer than every easy run that week. '
      'Under 35 min it is marked eased.',
    );
    // A 2-runs/week plan has no easy run: never mention one.
    final two = engine.BlockPlanner.build(
      lane: engine.IdentityLane.aerobic,
      perWeek: 2,
      start: DateTime(2026, 10, 5),
    );
    final longTwo = PlanText.easedRule(
      two,
      two.sessions.firstWhere((s) => s.kind == engine.BlockKind.long),
    )!;
    expect(
      longTwo,
      'A plain run counts from 23 min. '
      'With laps, a goal or an event it counts from 35 min. '
      'Under 35 min it is marked eased.',
    );
    expect(longTwo, isNot(contains('easy run')));
    // Zero or negative planned minutes has no eased rule.
    expect(PlanText.easedRule(p, of(engine.BlockKind.easy, 0)), isNull);
    expect(PlanText.easedRule(p, of(engine.BlockKind.long, -5)), isNull);
    // A pre-update plan (easedCounts false) shows no eased rule.
    final legacy = engine.BlockPlan.tryParse(
      p.toJson()..remove('easedCounts'),
    )!;
    expect(PlanText.easedRule(legacy, of(engine.BlockKind.easy, 30)), isNull);
  });

  test(
    'easedRule numbers match what the resolver does at and below each limit',
    () {
      final start = DateTime(2026, 10, 5);
      final base = engine.BlockPlanner.build(
        lane: engine.IdentityLane.aerobic,
        perWeek: 2,
        start: start,
      );
      final pattern = RegExp(
        r'^A plain run counts from (\d+) min\. '
        r'With laps, a goal or an event it counts from (\d+) min\.'
        r'(?: Under (\d+) min it is marked eased\.)?$',
      );

      for (final (kind, sizes) in [
        (engine.BlockKind.easy, [15, 20, 25, 30, 35, 40, 60]),
        (engine.BlockKind.long, [15, 30, 35, 40, 45, 50, 60, 90]),
      ]) {
        for (final minutes in sizes) {
          final label = '${kind.name} $minutes';
          final s = base.sessions[1].copyWith(kind: kind, minutes: minutes);
          final p = base.withSession(s);
          final rule = PlanText.easedRule(p, s)!;
          expect(rule, isNot(contains('%')), reason: label);
          final m = pattern.firstMatch(rule);
          expect(m, isNotNull, reason: '$label -> "$rule"');
          final plainFrom = int.parse(m![1]!);
          final otherFrom = int.parse(m[2]!);
          final full = m[3] == null ? null : int.parse(m[3]!);

          engine.BlockSessionState at(int min, {required bool plain}) {
            final v = engine.BlockResolver.resolve(p, [
              engine.PlanRun(
                id: 'r',
                start: start.add(const Duration(days: 1, hours: 7)),
                movingMs: min * 60000,
                distanceM: min * 160.0,
                kind: engine.PlanRunKind.other,
                plain: plain,
              ),
            ], now: start.add(const Duration(days: 2, hours: 10)));
            return v.all.firstWhere((st) => st.session.id == s.id);
          }

          final belowPlain = at(plainFrom - 1, plain: true);
          expect(
            belowPlain.status,
            isNot(engine.BlockStatus.done),
            reason: '$label plain ${plainFrom - 1}',
          );
          final atPlain = at(plainFrom, plain: true);
          expect(
            (atPlain.status, atPlain.eased),
            (engine.BlockStatus.done, full != null),
            reason: '$label plain $plainFrom',
          );

          final belowOther = at(otherFrom - 1, plain: false);
          expect(
            belowOther.status,
            isNot(engine.BlockStatus.done),
            reason: '$label other ${otherFrom - 1}',
          );
          final atOther = at(otherFrom, plain: false);
          expect(
            (atOther.status, atOther.eased),
            (engine.BlockStatus.done, full != null && otherFrom < full),
            reason: '$label other $otherFrom',
          );

          if (full != null) {
            expect(plainFrom, lessThan(full), reason: label);
            final belowFullPlain = at(full - 1, plain: true);
            expect(
              (belowFullPlain.status, belowFullPlain.eased),
              (engine.BlockStatus.done, true),
              reason: '$label plain ${full - 1}',
            );
            final atFullPlain = at(full, plain: true);
            expect(
              (atFullPlain.status, atFullPlain.eased),
              (engine.BlockStatus.done, false),
              reason: '$label plain $full',
            );
            final atFullOther = at(full, plain: false);
            expect(
              (atFullOther.status, atFullOther.eased),
              (engine.BlockStatus.done, false),
              reason: '$label other $full',
            );
            final belowFullOther = at(full - 1, plain: false);
            if (otherFrom < full) {
              expect(
                (belowFullOther.status, belowFullOther.eased),
                (engine.BlockStatus.done, true),
                reason: '$label other ${full - 1}',
              );
            } else {
              expect(
                belowFullOther.status,
                isNot(engine.BlockStatus.done),
                reason: '$label other ${full - 1}',
              );
            }
          } else {
            expect(otherFrom, plainFrom, reason: label);
          }
        }
      }

      // Single easy session in week: "longer than the week's easy run."
      final oneEasy = engine.BlockPlanner.build(
        lane: engine.IdentityLane.aerobic,
        perWeek: 3,
        start: start,
      );
      final longOne = oneEasy.sessions.firstWhere(
        (s) => s.week == 1 && s.kind == engine.BlockKind.long,
      );
      expect(
        PlanText.easedRule(oneEasy, longOne),
        contains('It must also be longer than the week\'s easy run.'),
      );
      engine.BlockSessionState resolveLong(
        engine.BlockPlan plan,
        engine.BlockSession target,
        List<int> mins,
      ) {
        final v = engine.BlockResolver.resolve(plan, [
          for (final (i, min) in mins.indexed)
            engine.PlanRun(
              id: 'r$i',
              start: start.add(Duration(days: i, hours: 7)),
              movingMs: min * 60000,
              distanceM: min * 160.0,
              kind: engine.PlanRunKind.other,
              plain: true,
            ),
        ], now: start.add(const Duration(days: 6, hours: 10)));
        return v.all.firstWhere((st) => st.session.id == target.id);
      }

      expect(
        resolveLong(oneEasy, longOne, [30, 30]).status,
        isNot(engine.BlockStatus.done),
      );
      expect(
        (
          resolveLong(oneEasy, longOne, [30, 31]).status,
          resolveLong(oneEasy, longOne, [30, 31]).eased,
        ),
        (engine.BlockStatus.done, true),
      );

      // Multiple easy sessions in week: "longer than every easy run that week."
      final twoEasy = engine.BlockPlanner.build(
        lane: engine.IdentityLane.aerobic,
        perWeek: 5,
        start: start,
      );
      final secondEasy = twoEasy.sessions
          .where((s) => s.week == 1 && s.kind == engine.BlockKind.easy)
          .last;
      final variedEasy = twoEasy.withSession(secondEasy.copyWith(minutes: 35));
      final longMany = variedEasy.sessions.firstWhere(
        (s) => s.week == 1 && s.kind == engine.BlockKind.long,
      );
      expect(
        PlanText.easedRule(variedEasy, longMany),
        contains('It must also be longer than every easy run that week.'),
      );
      expect(
        resolveLong(variedEasy, longMany, [30, 35, 35]).status,
        isNot(engine.BlockStatus.done),
      );
      expect(
        (
          resolveLong(variedEasy, longMany, [30, 35, 36]).status,
          resolveLong(variedEasy, longMany, [30, 35, 36]).eased,
        ),
        (engine.BlockStatus.done, false),
      );
    },
  );

  test('weekRange shows each week\'s real dates after a shift in week 2', () {
    final p = engine.BlockPlanner.build(
      lane: engine.IdentityLane.aerobic,
      perWeek: 3,
      start: DateTime(2026, 10, 5),
    );
    final v = engine.BlockResolver.resolve(p, [
      engine.PlanRun(
        id: 'a',
        start: DateTime(2026, 10, 6, 7),
        movingMs: 40 * 60000,
        distanceM: 6000,
        kind: engine.PlanRunKind.intervals,
        templateId: engine.SessionSpec.norwegian4x4Id,
      ),
    ], now: DateTime(2026, 10, 20, 10));
    expect(v.shifts, 1);
    expect(PlanText.weekRange(v, 1), '5 Oct to 11 Oct');
    expect(PlanText.weekRange(v, 2), '19 Oct to 25 Oct');
  });

  test('an eased run is never rounded up to the time that is done', () {
    final s = plan0().sessions
        .firstWhere((s) => s.kind == engine.BlockKind.easy)
        .copyWith(minutes: 30);
    String? line(int seconds, {required bool eased}) => PlanText.rowLine(
      engine.BlockSessionState(
        session: s,
        status: engine.BlockStatus.done,
        date: DateTime(2026, 10, 7),
        runId: 'a',
        eased: eased,
      ),
      [
        engine.PlanRun(
          id: 'a',
          start: DateTime(2026, 10, 7, 7),
          movingMs: seconds * 1000,
          distanceM: 4000,
          kind: engine.PlanRunKind.other,
          plain: true,
        ),
      ],
      Units.km,
    );
    expect(line(24 * 60 + 50, eased: true), startsWith('24 of 30 min'));
    expect(line(29 * 60 + 50, eased: false), startsWith('30 min'));
  });

  test('a row stands on the day it was run; an overdue one on no past day', () {
    final p = engine.BlockPlanner.build(
      lane: engine.IdentityLane.aerobic,
      perWeek: 3,
      start: DateTime(2026, 10, 5),
    );
    final runs = [
      engine.PlanRun(
        id: 'a',
        start: DateTime(2026, 10, 6, 7),
        movingMs: 31 * 60000,
        distanceM: 5000,
        kind: engine.PlanRunKind.other,
        plain: true,
      ),
    ];
    // Thursday: Monday's hard session is still to do, and Wednesday's easy
    // run was done on Tuesday.
    final now = DateTime(2026, 10, 8, 10);
    final v = engine.BlockResolver.resolve(p, runs, now: now);
    expect(
      [
        for (final s in PlanText.weekRows(v, 1, runs, now))
          (s.status, PlanText.rowDate(s, runs, now)),
      ],
      [
        (engine.BlockStatus.done, DateTime(2026, 10, 6)),
        (engine.BlockStatus.next, null),
        (engine.BlockStatus.planned, DateTime(2026, 10, 9)),
      ],
    );
  });

  test('three weeks at once, moved along for the one left out', () {
    expect(PlanText.threeWeeks(1, 1), [1, 2, 3]);
    expect(PlanText.threeWeeks(2, 2), [1, 2, 3]);
    expect(PlanText.threeWeeks(3, 3), [2, 3, 4]);
    expect(PlanText.threeWeeks(4, 4), [2, 3, 4]);
    expect(PlanText.threeWeeks(1, 4), [2, 3, 4]);
    expect(PlanText.threeWeeks(4, 1), [1, 2, 3]);
  });

  test('only a free run with nothing on it can be an eased one', () {
    RunSummary run(RecordMode mode, {engine.ParkrunInfo? parkrun}) =>
        RunSummary(
          id: 'a',
          mode: mode,
          start: DateTime(2026, 10, 5),
          durationMs: 1200000,
          distanceM: 3000,
          laps: 0,
          parkrun: parkrun,
        );
    bool plain(RunSummary r) => PlanInputs.runs([r]).single.plain;
    for (final mode in RecordMode.values) {
      expect(
        plain(run(mode)),
        const {
          RecordMode.free,
          RecordMode.trail,
          RecordMode.treadmill,
        }.contains(mode),
        reason: mode.name,
      );
    }
    const tagged = engine.ParkrunInfo(eventTagged: true);
    expect(plain(run(RecordMode.free, parkrun: tagged)), isFalse);

    // Loaded from the store index via RunSummary.fromEntry: parkrun is null
    // and the persisted tag lives on row.eventTagged.
    RunSummary indexed({required bool eventTagged}) => RunSummary.fromEntry(
      RunIndexEntry(
        id: 'idx',
        mode: engine.RunMode.free,
        start: DateTime(2026, 10, 5, 7),
        durationMs: 1200000,
        distanceM: 3000,
        engineVersion: 1,
        runMtimeMs: 1,
        runBytes: 1,
        row: IndexRow(lapCount: 0, movingMs: 1200000, eventTagged: eventTagged),
      ),
    );
    expect(plain(indexed(eventTagged: true)), isFalse);
    expect(plain(indexed(eventTagged: false)), isTrue);
  });
}
