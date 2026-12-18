import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_engine/testing.dart' as synth;
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/state/boards.dart';
import 'package:run_solo/state/history_store.dart';

import '../run_fixtures.dart';

/// LB3 (A10.3): the shared board fold and its chips, over real runs.
void main() {
  final d1 = DateTime.utc(2026, 9, 1, 6);
  DateTime day(int n) => d1.add(Duration(days: n));

  /// A steady free run of [seconds] at [secPerKm].
  engine.RunFile steady(int n, DateTime start, int secPerKm, int seconds) =>
      generator
          .generate(
            synth.SyntheticSpec(
              name: 'boards_$n',
              id: runId(n),
              mode: engine.RunMode.free,
              lapStyle: synth.LapStyle.none,
              start: start,
              segments: [synth.Segment.free(seconds, speedFor(secPerKm))],
            ),
          )
          .run;

  Future<Boards> fold(List<engine.RunFile> files) =>
      MemoryRunStore(files: files, now: () => day(30)).boards();

  List<BoardChip> chips(Boards b, engine.RunFile r) =>
      b.chipsFor(r.id, units: Units.km, names: engine.EventNames.generic);

  test(
    'distance boards: first entry, then PBs longest first, at most two',
    () async {
      final a = steady(1, day(0), 330, 2400); // 7.27 km: 1 km, mile, 5K
      final b = steady(2, day(2), 300, 2400); // faster on every board
      final boards = await fold([a, b]);
      expect(chips(boards, a).single.label, 'First 5K on your board');
      expect(chips(boards, a).single.pb, isFalse);
      final pbs = chips(boards, b);
      expect(pbs, hasLength(2), reason: 'at most two');
      expect(pbs.every((c) => c.pb), isTrue);
      expect(pbs.first.label, startsWith('New best 5K · '));
      expect(
        pbs.last.label,
        startsWith('New best mile · '),
        reason: 'then mile',
      );
    },
  );

  test('no PB: one rank chip for the longest board, with the gap', () async {
    final a = steady(1, day(0), 300, 2400);
    final b = steady(2, day(2), 330, 2400);
    final c = chips(await fold([a, b]), b).single;
    expect(c.pb, isFalse);
    expect(c.boardKey, engine.BestEffortDistance.k5.key);
    expect(
      c.label,
      matches(RegExp(r'^#2 of 2 5Ks · (\d+\u00A0s|\d+:\d\d) off your best$')),
    );
  });

  test(
    'ranked as the board stood that day: an old best stays a best',
    () async {
      final a = steady(1, day(0), 330, 2400);
      final b = steady(2, day(2), 310, 2400);
      final c = steady(3, day(4), 290, 2400);
      final boards = await fold([a, b, c]);
      expect(chips(boards, b).first.pb, isTrue, reason: 'best on day 2');
      expect(chips(boards, c).first.pb, isTrue);
      expect(boards.byKey[engine.BestEffortDistance.k5.key]!.pb!.runId, c.id);
    },
  );

  test(
    'intervals: the session board comes first, named by the session',
    () async {
      final a = fourByFourFile(n: 1, start: day(0), workSecPerKm: 290);
      final b = fourByFourFile(n: 2, start: day(2), workSecPerKm: 280);
      final c = fourByFourFile(n: 3, start: day(4), workSecPerKm: 300);
      final boards = await fold([a, b, c]);
      final key = engine.ComparisonKey.norwegian4x4;
      expect(chips(boards, a).first.boardKey, key);
      expect(chips(boards, a).first.label, 'First Norwegian 4x4 on your board');
      expect(
        chips(boards, b).first.label,
        startsWith('New best Norwegian 4x4 · '),
      );
      expect(chips(boards, b).first.label, endsWith('/km'));
      expect(
        chips(boards, c).single.label,
        matches(
          RegExp(
            r'^#3 of 3 Norwegian 4x4s · \d+\u00A0s/\u2060km off your best$',
          ),
        ),
      );
    },
  );

  test('a run on no board has no chips; an unknown id has none', () async {
    final short = steady(1, day(0), 360, 120); // 333 m: no board
    final boards = await fold([short]);
    expect(chips(boards, short), isEmpty);
    expect(
      boards.chipsFor(
        'nope',
        units: Units.km,
        names: engine.EventNames.generic,
      ),
      isEmpty,
    );
  });

  test('every VO2 label says estimate', () async {
    final a = cooperTestFile(n: 1, start: day(0), mps: 3.8);
    final b = cooperTestFile(n: 2, start: day(2), mps: 4.0);
    final c = cooperTestFile(n: 3, start: day(4), mps: 3.9);
    final boards = await fold([a, b, c]);
    for (final r in [b, c]) {
      final l = chips(boards, r).first.label;
      expect(engine.carriesEstimateMarker(l), isTrue, reason: l);
    }
  });

  test('a tie reads level with your best, never 0 s off', () async {
    final a = steady(1, day(0), 300, 2400);
    final b = steady(2, day(2), 300, 2400);
    final c = chips(await fold([a, b]), b).single;
    expect(c.pb, isFalse, reason: 'a tie: the earlier run ranks higher');
    expect(c.label, '#2 of 2 5Ks · level with your best');
  });

  test('the 4x4 New best stays best in 365 days (the verdict rule)', () async {
    final old = fourByFourFile(n: 1, start: day(-400), workSecPerKm: 265);
    final a = fourByFourFile(n: 2, start: day(-20), workSecPerKm: 300);
    final b = fourByFourFile(n: 3, start: day(0), workSecPerKm: 285);
    final boards = await fold([old, a, b]);
    final key = engine.ComparisonKey.norwegian4x4;
    final bChip = chips(boards, b).firstWhere((c) => c.boardKey == key);
    expect(bChip.pb, isTrue, reason: 'best in the last 365 days');
    expect(bChip.label, startsWith('New best Norwegian 4x4 · '));
  });

  group('file store: the new run waits for its best efforts (#71 P1)', () {
    late Directory dir;
    final stores = <FileRunStore>[];
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('runsolo-boards-');
    });
    tearDown(() async {
      for (final s in stores) {
        await s.derivedIdle;
      }
      stores.clear();
      await dir.delete(recursive: true);
    });

    final prior = steady(1, day(0), 330, 2400);
    final fresh = steady(2, day(2), 300, 2400); // faster: 5K and mile PBs

    /// A store holding [prior] with its best efforts built, then [fresh]
    /// saved, as a phone has it when the result screen opens.
    Future<FileRunStore> store(
      Future<Map<String, engine.RunDerived?>> Function(List<DeriveJob>) batch,
    ) async {
      final s = FileRunStore(Directory('${dir.path}/runs'))
        ..deriveBatch = FileRunStore.deriveInIsolate;
      stores.add(s);
      await s.importBundles([engine.RunBundle(run: prior)]);
      await s.list();
      await s.derivedIdle;
      s.deriveBatch = batch;
      await s.importBundles([engine.RunBundle(run: fresh)]);
      return s;
    }

    test('first fold: "Checking your boards", no PB', () async {
      final gate = Completer<void>();
      final s = await store((jobs) async {
        await gate.future;
        return FileRunStore.deriveInIsolate(jobs);
      });
      final quick = await s.boards();
      expect(quick.pendingFor(fresh.id), isTrue);
      final c = chips(quick, fresh).single;
      expect(c.pending, isTrue);
      expect(c.pb, isFalse);
      expect(c.label, BoardChip.pendingLabel);
      gate.complete();
    });

    test(
      'late landing: derivedChanged fires, the re-fold has the PB',
      () async {
        final gate = Completer<void>();
        final s = await store((jobs) async {
          await gate.future; // a slow phone: lands long after the screen opened
          return FileRunStore.deriveInIsolate(jobs);
        });
        final first = await s.boards();
        expect(chips(first, fresh).single.pending, isTrue);
        var fired = 0;
        s.derivedChanged.addListener(() => fired++);
        gate.complete();
        await s.derivedIdle;
        expect(fired, 1);
        final again = await s.boards();
        expect(again.updating, isFalse);
        final pbs = chips(again, fresh);
        expect(pbs.first.pb, isTrue);
        expect(pbs.first.label, startsWith('New best 5K · '));
      },
    );

    test('a batch that changes nothing does not fire', () async {
      final s = await store((jobs) async => const {});
      var fired = 0;
      s.derivedChanged.addListener(() => fired++);
      await s.boards();
      await s.derivedIdle;
      expect(fired, 0, reason: 'no re-fold loop on a batch that built nothing');
    });

    test('other runs still rebuilding: no best-effort PB (P1-2)', () async {
      // The new run is built, the older one is not (after an engine bump):
      // the 5K board is missing a run, so nothing claims to beat it.
      final s = FileRunStore(Directory('${dir.path}/runs'))
        ..deriveBatch = (jobs) => FileRunStore.deriveInIsolate([
          for (final j in jobs)
            if (j.id == fresh.id) j,
        ]);
      stores.add(s);
      await s.importBundles([
        engine.RunBundle(run: steady(3, day(-5), 280, 2400)),
        engine.RunBundle(run: fresh),
      ]);
      await s.list();
      await s.derivedIdle;
      final boards = await s.boards();
      expect(boards.pendingFor(fresh.id), isFalse);
      expect(boards.updating, isTrue);
      expect(chips(boards, fresh).any((c) => c.pb), isFalse);
    });
  });

  group('companionPb (the upload\'s pb)', () {
    test('the fastest of 12 5Ks is a 5K pb', () async {
      final runs = [
        for (var i = 0; i < 11; i++) steady(10 + i, day(i), 330 - i, 2000),
        steady(30, day(20), 280, 2000),
      ];
      final b = await fold(runs);
      expect(b.updating, isFalse);
      expect(b.companionPb(runs.last.id)?.wire, '5k');
      // The result screen's own chip says the same.
      expect(
        chips(b, runs.last).any((c) => c.pb && c.boardKey == 'be:5000'),
        isTrue,
      );
      // The one before it only beat the runs before it, still a pb then.
      expect(b.companionPb(runs[10].id)?.wire, '5k');
    });

    test('a slower run than an earlier best is no pb', () async {
      final runs = [
        steady(40, day(0), 300, 2000),
        steady(41, day(2), 330, 2000),
      ];
      final b = await fold(runs);
      expect(b.companionPb(runs.last.id), isNull);
    });

    test('a tie is not a pb', () async {
      final runs = [
        steady(42, day(0), 300, 2000),
        steady(43, day(2), 300, 2000),
      ];
      final b = await fold(runs);
      expect(b.companionPb(runs.last.id), isNull);
    });

    test('the first 5K ever is no pb', () async {
      final only = steady(44, day(0), 300, 2000);
      final b = await fold([only]);
      expect(b.companionPb(only.id), isNull);
    });

    test('a first 10K slower over its 5K than the 5K best is no pb', () async {
      final fives = [
        steady(45, day(0), 300, 2000),
        steady(46, day(2), 305, 2000),
      ];
      final ten = steady(47, day(4), 340, 3800);
      final b = await fold([...fives, ten]);
      expect(b.companionPb(ten.id), isNull);
    });

    test('a first 10K that is also the best 5K reports 5k only', () async {
      final five = steady(48, day(0), 330, 2000);
      final ten = steady(49, day(4), 290, 3300);
      final b = await fold([five, ten]);
      final pb = b.companionPb(ten.id)!;
      expect(pb.wire, '5k');
      // The effort's own time, not the 3300 s run.
      expect(pb.seconds, lessThan(1500));
      expect(pb.seconds, closeTo(5000 * 290 / 1000, 20));
    });

    test('a trail run never carries a pb', () async {
      final road = steady(50, day(0), 300, 2000);
      final trail = steady(
        51,
        day(2),
        330,
        2000,
      ).copyWith(mode: engine.RunMode.trail);
      final b = await fold([road, trail]);
      expect(b.companionPb(trail.id), isNull);
      final fast = steady(
        53,
        day(4),
        250,
        2000,
      ).copyWith(mode: engine.RunMode.trail);
      final c = await fold([road, trail, fast]);
      expect(c.companionPb(fast.id), isNull);
    });

    // BoardInputs straight, to set heat and pauses exactly.
    engine.BoardInput input(
      String id,
      int day, {
      required int ms,
      double heat = 0,
      int pausedMs = 0,
    }) => engine.BoardInput(
      runId: id,
      date: d1.add(Duration(days: day)),
      mode: engine.RunMode.free,
      heatFraction: heat,
      efforts: {
        engine.BestEffortDistance.k5: engine.BestEffort(
          distance: engine.BestEffortDistance.k5,
          elapsedMs: ms,
          startMs: 0,
          startOffsetM: 0,
          splitsMs: const [],
          pausedMs: pausedMs,
        ),
      },
    );

    String? pbOf(engine.BoardInput run, List<engine.BoardInput> all) =>
        Boards.pbOf(run, all, waiting: false)?.wire;

    test('a pause of 14.9 s inside the effort still counts, 15 s does not', () {
      final old = input('a', 0, ms: 1500000);
      final ok = input('b', 2, ms: 1400000, pausedMs: 14900);
      final no = input('c', 2, ms: 1400000, pausedMs: 15000);
      expect(pbOf(ok, [old, ok]), '5k');
      expect(pbOf(no, [old, no]), isNull);
    });

    test('raw-fastest but True Pace #2 is no pb (the chip says #2)', () {
      // The old run was hot: its True Pace time is far better than its clock.
      final old = input('a', 0, ms: 1300000, heat: 0.10);
      final mine = input('b', 2, ms: 1280000);
      expect(pbOf(mine, [old, mine]), isNull);
    });

    test('True Pace #1 but slower on the clock is no pb', () {
      final old = input('a', 0, ms: 1300000);
      final mine = input('b', 2, ms: 1320000, heat: 0.10);
      expect(pbOf(mine, [old, mine]), isNull);
    });

    test('cool, flat and fastest on both counts is a pb', () {
      final old = input('a', 0, ms: 1300000);
      final mine = input('b', 2, ms: 1280000);
      expect(Boards.pbOf(mine, [old, mine], waiting: false)?.seconds, 1280);
      expect(Boards.pbOf(mine, [old, mine], waiting: true), isNull);
    });

    test('unknown run id is null', () async {
      final b = await fold([steady(52, day(0), 300, 2000)]);
      expect(b.companionPb('nope'), isNull);
    });
  });

  group('dynamic goal board labels (P3)', () {
    engine.RunFile goalDistanceRun(
      int n,
      DateTime start, {
      required int metres,
      required String name,
      int secPerKm = 300,
    }) {
      final seconds = (metres / 1000 * secPerKm).round() + 60;
      return steady(n, start, secPerKm, seconds).copyWith(
        mode: engine.RunMode.intervals,
        session: engine.SessionSpec.goalDistance(metres, name),
      );
    }

    engine.RunFile goalTimeRun(
      int n,
      DateTime start, {
      required int targetSec,
      required String name,
      int secPerKm = 300,
    }) => steady(n, start, secPerKm, targetSec + 60).copyWith(
      mode: engine.RunMode.intervals,
      session: engine.SessionSpec.goalTime(targetSec, name),
    );

    test(
      'titleOf labels custom distance and time goals dynamically by unit',
      () {
        final b = Boards.empty;
        const names = engine.EventNames.generic;
        expect(b.titleOf('goal:d8000', names, units: Units.km), '8km board');
        expect(b.titleOf('goal:d8040', names, units: Units.km), '8.04km board');
        expect(
          b.titleOf('goal:d12300', names, units: Units.km),
          '12.3km board',
        );
        expect(b.titleOf('goal:d800', names, units: Units.km), '800m board');
        expect(b.titleOf('goal:d999.6', names, units: Units.km), '1km board');
        expect(b.titleOf('goal:d8047', names, units: Units.mi), '5 mi board');
        expect(
          b.titleOf('goal:d12070', names, units: Units.mi),
          '7.5 mi board',
        );
        expect(b.titleOf('goal:t2700', names, units: Units.km), '45 min board');
        expect(
          b.titleOf('goal:t2730', names, units: Units.km),
          '45m 30s board',
        );
        expect(b.titleOf('goal:t5400', names, units: Units.mi), '90 min board');
        // Standard boards stay clean without a "board" suffix.
        expect(b.titleOf('be:5000', names, units: Units.km), '5K');
        expect(b.titleOf('be:10000', names, units: Units.km), '10K');
      },
    );

    test('8km goal chips name the distance instead of loose "goal"', () async {
      final r1 = goalDistanceRun(
        60,
        day(0),
        metres: 8000,
        name: '8 km',
        secPerKm: 310,
      );
      final r2 = goalDistanceRun(
        61,
        day(4),
        metres: 8000,
        name: '8 km',
        secPerKm: 295,
      );
      final r3 = goalDistanceRun(
        62,
        day(8),
        metres: 8000,
        name: '8 km',
        secPerKm: 305,
      );
      final boards = await fold([r1, r2, r3]);
      final c1 = chips(boards, r1).first;
      expect(c1.boardKey, 'goal:d8000');
      expect(c1.label, 'First 8km on your board');
      final c2 = chips(boards, r2).first;
      expect(c2.boardKey, 'goal:d8000');
      expect(c2.pb, isTrue);
      expect(c2.label, startsWith('New best 8km · '));
      final c3 = chips(boards, r3).single;
      expect(c3.boardKey, 'goal:d8000');
      expect(c3.label, contains('#2 of 3 8km runs'));
    });

    test(
      '45 min goal chips name the duration instead of loose "goal"',
      () async {
        final r1 = goalTimeRun(
          63,
          day(0),
          targetSec: 2700,
          name: '45 min',
          secPerKm: 300,
        );
        final r2 = goalTimeRun(
          64,
          day(4),
          targetSec: 2700,
          name: '45 min',
          secPerKm: 315,
        );
        final boards = await fold([r1, r2]);
        expect(chips(boards, r1).first.label, 'First 45 min on your board');
        expect(chips(boards, r2).single.label, contains('#2 of 2 45 min runs'));
      },
    );
  });
}
