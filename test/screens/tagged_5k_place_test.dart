import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/event_names.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/board_detail_screen.dart';
import 'package:run_solo/screens/counted_runs_screen.dart';
import 'package:run_solo/screens/run_detail_screen.dart';
import 'package:run_solo/state/boards.dart';
import 'package:run_solo/state/courses.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/run_index.dart';

import '../helpers.dart';
import '../run_fixtures.dart';
import 'tagged_5k_fixtures.dart';

/// A run tagged as the event with a break in its trace keeps a place on the
/// 5K board, and the run page always says where it stands.
void main() {
  final name = kEventNames.parkrun;

  String? line(RunDetail d) => fiveKBoardLine(d, units: Units.km);

  test('tagging a run with a pause in it puts it on the board, start to '
      'finish; the page and every reader say the same', () async {
    final r = pausedFiveK();
    final store = MemoryRunStore(files: [plainFiveK(), r]);
    await store.list();
    final before = (await store.load(r.id))!;
    expect((await store.boards()).byKey['be:5000']!.rankOf(r.id), isNull);
    expect(line(before), startsWith('Not on the 5K board: paused at '));
    expect(line(before), endsWith('If this was $name, tag it to add it.'));

    final tagged = await store.setEventTag(r.id, true);
    final boards = await store.boards();
    final row = boards.byKey['be:5000']!.ranked.singleWhere(
      (e) => e.runId == r.id,
    );
    expect(row.byClock, isTrue);
    expect(row.metric, closeTo(r.elapsedMs / 1000, 1));
    expect(line(tagged), startsWith('On the 5K board at '));
    expect(line(tagged), contains('start to finish (paused at '));
    expect(line(tagged), endsWith('An official time replaces it.'));

    // The coach's PB reads the same time as the board and its chip.
    final pb = boards.companionPb(r.id);
    expect(pb?.wire, '5k');
    expect(pb?.seconds, row.metric.round());

    // An official time replaces it, even well off the paused clock.
    final entered = await store.setOfficialTime(r.id, 1440);
    final o = (await store.boards()).byKey['be:5000']!.ranked.singleWhere(
      (e) => e.runId == r.id,
    );
    expect(o.official, isTrue);
    expect(o.metric, 1440);
    expect(line(entered), 'On the 5K board at 24:00, your official time.');
  });

  test('a tagged run that cannot count says why', () async {
    final r = shortRun();
    final store = MemoryRunStore(
      files: [r],
      sidecars: {
        r.id: engine.RunSidecar(runId: r.id)
            .withParkrun(const engine.ParkrunInfo(eventTagged: true)),
      },
    );
    await store.list();
    final d = (await store.load(r.id))!;
    expect((await store.boards()).byKey['be:5000'], isNull);
    expect(line(d), startsWith('Not on the 5K board: GPS read 4.'));
    expect(line(d), endsWith('Enter your official time to add it.'));
  });

  test('a run with its GPS 5K, untagged, gets no line', () async {
    final r = plainFiveK();
    final store = MemoryRunStore(files: [r]);
    await store.list();
    expect(line((await store.load(r.id))!), isNull);
  });

  test('the index keeps the clock, and rows from before it are rebuilt', () {
    final r = pausedFiveK();
    final row = IndexRow.of(
      r,
      const engine.RunEngine().analyze(r),
      null,
      sidecar: engine.RunSidecar(runId: r.id)
          .withParkrun(const engine.ParkrunInfo(eventTagged: true)),
    );
    expect(row.eventClockMs, r.elapsedMs);
    expect(row.eventWholeRun, isFalse);
    expect(IndexRow.fromJson(row.toJson())!.eventClockMs, r.elapsedMs);
    expect(IndexRow.currentVersion, greaterThanOrEqualTo(23));
    // Untagged: nothing to fall back on.
    final plain = IndexRow.of(r, const engine.RunEngine().analyze(r), null);
    expect(plain.eventClockMs, isNull);
  });

  test('Counted runs lists it with its time, not as missing', () {
    engine.LiveCandidate c(bool tagged) => engine.LiveCandidate(
      engine.BoardInput(
        runId: 'x',
        date: DateTime.utc(2025, 3, 1),
        mode: engine.RunMode.free,
        runDistanceM: 5010,
        eventTagged: tagged,
        eventClockMs: tagged ? 1500000 : 0,
      ),
      engine.RunDerived(
        bestEfforts: const engine.RunBestEfforts(
          efforts: {},
          fromStartSplitsMs: [],
          miss: engine.EffortMiss(engine.EffortMissKind.pause, atM: 2000),
        ),
      ),
    );
    final on = CountedRun.all([c(true)]).single;
    expect(on.counted, isTrue);
    expect(on.headline!.elapsedMs, 1500000);
    expect(on.notes.single, startsWith('Start to finish'));
    final off = CountedRun.all([c(false)]).single;
    expect(off.counted, isFalse);
    expect(off.reason, 'Paused at 2.0 km');
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets('the run page and the board show it ($scale x)', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final r = pausedFiveK();
      final services = taggedServices();
      await pumpApp(tester, services, home: RunDetailScreen(runId: r.id));
      await pumpTimes(tester, 6);
      final note = find.byKey(const ValueKey('event-5k-line'));
      await tester.scrollUntilVisible(note, 300);
      expect(tester.widget<Text>(note).data, contains('start to finish'));
      expect(tester.takeException(), isNull);

      await pumpApp(
        tester,
        taggedServices(),
        home: const BoardDetailScreen(boardKey: 'be:5000'),
      );
      await pumpTimes(tester, 6);
      tester.view.physicalSize = const Size(1080, 6000);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await pumpTimes(tester, 8);
      expect(find.byKey(ValueKey('board-row-clock-${r.id}')), findsOneWidget);
      expect(find.byKey(ValueKey('board-row-event-${r.id}')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  test('the coach pb of a tagged run is the board time', () {
    engine.BoardInput i(String id, int day, int ms, {bool tag = false}) =>
        engine.BoardInput(
          runId: id,
          date: DateTime.utc(2025, 3, day),
          mode: engine.RunMode.free,
          eventTagged: tag,
          runDistanceM: 5010,
          eventClockMs: tag ? ms : 0,
        );
    final old = i('a', 1, 1500000, tag: true);
    final mine = i('b', 8, 1450000, tag: true);
    expect(Boards.pbOf(mine, [old, mine], waiting: false)?.seconds, 1450);
    final plain = i('b', 8, 1450000);
    expect(Boards.pbOf(plain, [old, plain], waiting: false), isNull);
  });

  test('a run the GPS read short can still be tagged and take its official '
      'time', () async {
    final r = shortRun();
    final store = MemoryRunStore(files: [r]);
    await store.list();
    final before = (await store.load(r.id))!;
    expect(canTagAsEvent(before), isTrue);
    // Only the offer: an untagged run this short is not called missing.
    expect(line(before), isNull);
    await store.setEventTag(r.id, true);
    expect((await store.boards()).byKey['be:5000'], isNull);
    final d = await store.setOfficialTime(r.id, 1500);
    final row = (await store.boards()).byKey['be:5000']!.ranked.single;
    expect(row.official, isTrue);
    expect(row.metric, 1500);
    expect(line(d), 'On the 5K board at 25:00, your official time.');
  });

  test('a mistyped official time is refused with nothing but a broken trace '
      'to check it against', () async {
    final r = pausedFiveK();
    final store = MemoryRunStore(files: [r]);
    await store.list();
    final d = await store.setEventTag(r.id, true);
    final moving = eventMovingSeconds(d)!;
    expect(moving, closeTo(1452, 5));
    expect(
      officialTimeProblem(843, null, movingSeconds: moving),
      contains('faster than your watch'),
    );
    expect(officialTimeProblem(1440, null, movingSeconds: moving), isNull);
    // A slower one stands: the clock may have stopped early.
    expect(officialTimeProblem(2400, null, movingSeconds: moving), isNull);
  });

  testWidgets('a run started as the event has the official time row on its '
      'page', (tester) async {
    final r = eventRunFile(
      n: 9,
      start: DateTime.utc(2025, 3, 15, 6),
      eventName: name,
      warmup: false,
    );
    await pumpApp(
      tester,
      fakeServices(files: [r]),
      home: RunDetailScreen(runId: r.id),
    );
    await pumpTimes(tester, 6);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('event-official')),
      300,
    );
    expect(find.byKey(const ValueKey('event-untag')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('the panel after an event run speaks up only when an official time '
      'would help', () async {
    final broken = pausedFiveK(), fine = plainFiveK();
    final store = MemoryRunStore(files: [broken, fine]);
    await store.list();
    final b = await store.setEventTag(broken.id, true);
    final f = await store.setEventTag(fine.id, true);
    expect(fiveKBoardNotice(b, units: Units.km), contains('start to finish'));
    expect(fiveKBoardNotice(f, units: Units.km), isNull);
    expect(line(f), startsWith('On the 5K board at '));
  });
}
