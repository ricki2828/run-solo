import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/perf_diagnostics.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/live_context.dart';

import '../run_fixtures.dart';

/// Phase 4 LC1 builder, app side: candidates prepared off the UI isolate
/// (when Start opens), the Start's live context planned over them inside
/// 150 ms, or none.
void main() {
  final d1 = DateTime.utc(2026, 9, 1, 6);
  late Directory dir;
  late Directory runsDir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('runsolo-live-');
    runsDir = Directory('${dir.path}/runs');
  });
  // Stores that build derived data: their background writes land before
  // the directory goes (#60 review P3).
  final stores = <FileRunStore>[];
  tearDown(() async {
    for (final s in stores) {
      await s.derivedIdle;
    }
    stores.clear();
    await dir.delete(recursive: true);
  });

  /// Free runs long enough for the 5K board (40 min at 6:00/km).
  Future<FileRunStore> storeWithFreeRuns(int n, {int from = 1}) async {
    final store = FileRunStore(runsDir);
    // The live context reads derived data: build it (tests default to none).
    store.deriveBatch = FileRunStore.deriveInIsolate;
    stores.add(store);
    await store.importBundles([
      for (var i = from; i < from + n; i++)
        engine.RunBundle(
          run: freeRunFile(
            n: i,
            start: d1.add(Duration(days: 2 * i)),
            seconds: 2400,
          ),
        ),
    ]);
    await store.list();
    await store.derivedIdle;
    return store;
  }

  test('a nudge spoken on the last run is blocked in the next Start\'s plan '
      '(run file -> derived -> index -> plan)', () async {
    Future<List<String?>?> blockedWith(
      List<engine.FiredNudge> fired, {
      required String sub,
    }) async {
      final runs = Directory('${dir.path}/$sub/runs');
      final store = FileRunStore(runs);
      store.deriveBatch = FileRunStore.deriveInIsolate;
      stores.add(store);
      await store.importBundles([
        for (var i = 1; i <= 3; i++)
          engine.RunBundle(
            run: freeRunFile(
              n: i,
              start: d1.add(Duration(days: 2 * i)),
              seconds: 2400,
            ).copyWith(nudgesFired: i == 3 ? fired : const []),
          ),
      ]);
      await store.list();
      await store.derivedIdle;
      final src = LiveContextSource(indexFile: store.indexFile);
      await src.prepare();
      final ctx = await src.build(mode: RecordMode.free);
      return ctx?.nudges?.blocked;
    }

    expect(
      await blockedWith(const [
        engine.FiredNudge(engine.NudgeRule.fastStart, 1),
      ], sub: 'said'),
      ['fast_start:1'],
    );
    expect(await blockedWith(const [], sub: 'quiet'), isEmpty);
  });

  test('CR1 nudge plan converts to the Pigeon NudgePlan', () {
    expect(LiveContextSource.nudgesToPigeon(null).version, 0);
    final p = LiveContextSource.nudgesToPigeon(
      const engine.NudgePlanSpec(
        fastStart: engine.FastStartRule(
          km1MaxMs: 282000,
          text: 'Fast start. Ease off a little.',
        ),
        repFade: engine.RepFadeRule(
          maxDropSecPerKm: [null, null, 6.5],
          text: 'Hold your form.',
        ),
        hrDrift: engine.HrDriftRule(
          kmSamples: [
            [(300.0, 150.0), (305.0, 152.0)],
          ],
          text: 'Ease a touch.',
        ),
        blocked: ['fast_start:1'],
      ),
    );
    expect(p.version, engine.NudgePlanSpec.version);
    expect(p.fastStart!.km1MaxMs, 282000);
    expect(p.repFade!.maxDropSecPerKm, [null, null, 6.5]);
    expect(p.hrDrift!.kmSamples, [
      [
        [300.0, 150.0],
        [305.0, 152.0],
      ],
    ]);
    expect(p.hrDrift!.firstKm, engine.HrDriftRule.firstKm);
    expect(p.hrDrift!.bpmOver, engine.HrDriftRule.bpmOver);
    expect(p.blocked, ['fast_start:1']);
  });

  test('prepare and Start timings reach Settings → Diagnostics', () async {
    PerfDiagnostics.instance.reset();
    final store = await storeWithFreeRuns(2);
    final src = LiveContextSource(indexFile: store.indexFile);
    await src.prepare();
    expect(PerfDiagnostics.instance.prepareMs, isNotNull);
    expect(PerfDiagnostics.instance.runCount, 2);
    await src.build(mode: RecordMode.free);
    expect(PerfDiagnostics.instance.buildMs, isNotNull);
    expect(kPerfDiagnostics, isTrue, reason: 'every build but play');
  });

  group('the Start choice rides in', () {
    // Free runs on 3, 5 and 7 Sep 2026 (06:00 UTC), 40 min at 6:00/km.
    Future<LiveContextSource> sourceAt(DateTime now) async {
      final store = await storeWithFreeRuns(3);
      final src = LiveContextSource(indexFile: store.indexFile, now: () => now);
      await src.prepare();
      return src;
    }

    test('chase carries the month\'s furthest run so far', () async {
      final src = await sourceAt(DateTime(2026, 9, 20, 7));
      final base = await src.build(mode: RecordMode.free);
      expect(base!.coachChoice, isNull, reason: 'not asked by default');
      expect(base.monthFurthestM, isNull);
      final ctx = src.withCoachChoice(base, engine.CoachChoice.chase)!;
      expect(identical(ctx, base), isTrue, reason: 'the same context, filled');
      expect(ctx.coachChoice, 'chase');
      expect(ctx.monthFurthestM, closeTo(6667, 60));
      expect(ctx.boards.single.key, 'be:5000', reason: 'boards untouched');
    });

    test('a month with no run has no base, and steady never has one', () async {
      final oct = await sourceAt(DateTime(2026, 10, 2, 7));
      final base = await oct.build(mode: RecordMode.free);
      final chase = oct.withCoachChoice(base, engine.CoachChoice.chase)!;
      expect(chase.coachChoice, 'chase');
      expect(chase.monthFurthestM, isNull, reason: 'no run in October');
      final sep = await sourceAt(DateTime(2026, 9, 20, 7));
      final steady = sep.withCoachChoice(
        await sep.build(mode: RecordMode.free),
        engine.CoachChoice.steady,
      )!;
      expect(steady.coachChoice, 'steady');
      expect(steady.monthFurthestM, isNull);
    });

    test('no choice leaves the context alone, null included', () async {
      final src = await sourceAt(DateTime(2026, 9, 20, 7));
      final base = await src.build(mode: RecordMode.free);
      expect(identical(src.withCoachChoice(base, null), base), isTrue);
      expect(src.withCoachChoice(null, null), isNull);
    });

    test('with nothing to compare the choice still goes, muted as Settings '
        'says', () async {
      final src = LiveContextSource.prepared(
        const [],
        now: () => DateTime(2026, 9, 20, 7),
      );
      final spoken = src.withCoachChoice(null, engine.CoachChoice.chase)!;
      expect(spoken.boards, isEmpty);
      expect(spoken.coachChoice, 'chase');
      expect(
        spoken.coachingMuted,
        isFalse,
        reason: 'tips on: 2 k to go speaks',
      );
      expect(spoken.monthFurthestM, isNull);
      final off = src.withCoachChoice(
        null,
        engine.CoachChoice.steady,
        coachingMuted: true,
      )!;
      expect(off.coachingMuted, isTrue);
    });
  });

  test('on by default now the Voice detail mute (Minimal) ships', () {
    expect(kLiveCompare, isTrue);
  });

  test(
    'prepared: a 5K board with both earlier runs, splits from Start',
    () async {
      final store = await storeWithFreeRuns(2);
      final src = LiveContextSource(indexFile: store.indexFile);
      await src.prepare();
      final ctx = await src.build(mode: RecordMode.free);
      expect(ctx, isNotNull);
      final board = ctx!.boards.single;
      expect(board.key, 'be:5000');
      expect(board.kind, LiveBoardKind.distance);
      expect(board.targetM, 5000);
      expect(board.entries, hasLength(2));
      expect(board.entries.first.fromStartSplitsMs, hasLength(5));
      // A free run's 5K window starts at the Start press: its km splits are 4
      // inside marks plus the finish, rising, and end at the PB's finish.
      final pb = board.pbSplitsMs!;
      expect(pb, hasLength(5));
      expect(pb, [...pb]..sort(), reason: 'cumulative');
      expect(
        pb.last,
        closeTo(
          board.entries
              .map((e) => e.finalMetric)
              .reduce((a, b) => a < b ? a : b),
          1500,
        ),
        reason: 'the PB window the runner sees on Home',
      );
      expect(ctx.nudges!.version, 0, reason: 'LC1 stub');
      expect(ctx.engineVersion, engine.engineVersion);
      expect(ctx.coachingMuted, isFalse);
    },
  );

  test(
    'not prepared for this index: none at Start, ready right after',
    () async {
      final store = await storeWithFreeRuns(2);
      final src = LiveContextSource(indexFile: store.indexFile);
      expect(
        await src.build(mode: RecordMode.free),
        isNull,
        reason: 'Start never decodes the index itself',
      );
      await src.prepare(); // the one build() kicked off, or a fresh one
      expect(await src.build(mode: RecordMode.free), isNotNull);
    },
  );

  test('one earlier run: no board, no context (nothing said)', () async {
    final store = await storeWithFreeRuns(1);
    final src = LiveContextSource(indexFile: store.indexFile);
    await src.prepare();
    expect(await src.build(mode: RecordMode.free), isNull);
  });

  test('no index yet, or a damaged one: none, prepare never throws', () async {
    final f = File('${dir.path}/state/index.json');
    final src = LiveContextSource(indexFile: f);
    await src.prepare();
    expect(await src.build(mode: RecordMode.free), isNull);
    f
      ..createSync(recursive: true)
      ..writeAsStringSync('{not json');
    await src.prepare();
    expect(await src.build(mode: RecordMode.free), isNull);
  });

  test('over the 150 ms budget: none, and Start is not held up', () async {
    final store = await storeWithFreeRuns(2);
    final src = LiveContextSource(indexFile: store.indexFile)
      ..beforeFold = () => Future<void>.delayed(const Duration(seconds: 2));
    await src.prepare();
    final sw = Stopwatch()..start();
    final ctx = await src.build(mode: RecordMode.free);
    sw.stop();
    expect(ctx, isNull);
    expect(sw.elapsedMilliseconds, lessThan(1000));
  });

  test('a slow or failed Start still reaches Diagnostics; the slowest '
      'stays (#69 review P2)', () async {
    PerfDiagnostics.instance.reset();
    final store = await storeWithFreeRuns(2);
    var slow = true;
    var fail = false;
    final src = LiveContextSource(indexFile: store.indexFile)
      ..beforeFold = () async {
        if (fail) throw StateError('boom');
        if (slow) await Future<void>.delayed(const Duration(seconds: 2));
      };
    await src.prepare();
    expect(await src.build(mode: RecordMode.free), isNull);
    final d = PerfDiagnostics.instance;
    expect(d.buildOutcome, BuildOutcome.timedOut);
    expect(d.buildMs, greaterThanOrEqualTo(src.budget.inMilliseconds));
    expect(
      d.lines,
      contains('Live compare at Start: ${d.buildMs} ms (timed out)'),
    );
    final worst = d.buildMs;

    slow = false;
    expect(await src.build(mode: RecordMode.free), isNotNull);
    expect(d.buildOutcome, BuildOutcome.ok);
    expect(d.lines, contains('Live compare at Start: ${d.buildMs} ms'));
    expect(
      d.lines,
      contains('Slowest Start this session: $worst ms (timed out)'),
    );

    fail = true;
    expect(await src.build(mode: RecordMode.free), isNull);
    expect(d.buildOutcome, BuildOutcome.failed);
    expect(
      d.lines,
      contains('Live compare at Start: ${d.buildMs} ms (failed)'),
    );
    expect(d.worstBuildMs, worst);
    PerfDiagnostics.instance.reset();
  });

  test(
    'a changed index: the last candidates race, then the new ones',
    () async {
      final store = await storeWithFreeRuns(2);
      final src = LiveContextSource(indexFile: store.indexFile);
      await src.prepare();
      expect(
        (await src.build(mode: RecordMode.free))!.boards.single.entries,
        hasLength(2),
      );
      await storeWithFreeRuns(1, from: 9);
      // The index moved after prepare: the candidates we had still race
      // (a derived batch landing after Start opened must not lose the
      // compare), and a fresh prepare starts.
      expect(
        (await src.build(mode: RecordMode.free))!.boards.single.entries,
        hasLength(2),
      );
      await src.prepare();
      expect(
        (await src.build(mode: RecordMode.free))!.boards.single.entries,
        hasLength(3),
      );
    },
  );

  test(
    '200 runs: prepare off the UI isolate, Start plans fast (host)',
    () async {
      // Measures this host, not the A-series phone the plan budgets for.
      final store = await storeWithFreeRuns(200);
      final src = LiveContextSource(indexFile: store.indexFile);
      final prep = Stopwatch()..start();
      await src.prepare();
      prep.stop();
      final start = Stopwatch()..start();
      final ctx = await src.build(mode: RecordMode.free);
      start.stop();
      expect(ctx!.boards.first.entries.length, lessThanOrEqualTo(20));
      // ignore: avoid_print
      print(
        'live context, 200 runs: prepare ${prep.elapsedMilliseconds} ms '
        '(background isolate), Start ${start.elapsedMilliseconds} ms',
      );
      expect(start.elapsedMilliseconds, lessThan(150));
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test('the trend line is worked out once per index, max HR and day', () {
    var at = DateTime(2026, 10, 12, 9);
    var max = 190.0;
    final live = LiveContextSource.prepared(
      const [],
      now: () => at,
      effortHr: () => engine.EffortHr(max),
    );
    live.vo2TrendLine();
    at = at.add(const Duration(hours: 3));
    live.vo2TrendLine();
    expect(live.trendComputes, 1);
    live.debugNewIndex([], 'v2');
    live.vo2TrendLine();
    expect(live.trendComputes, 2);
    max = 185;
    live.vo2TrendLine();
    at = at.add(const Duration(days: 1));
    live.vo2TrendLine();
    expect(live.trendComputes, 4);
  });
}
