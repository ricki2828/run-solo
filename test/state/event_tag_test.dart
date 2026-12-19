import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/state/courses.dart';
import 'package:run_solo/state/history_store.dart';

import '../run_fixtures.dart';

/// Retroactive "tag as the event": a finished Free run of about 5 km ranks
/// on the 5K board as an event run once tagged, and stops when untagged.
void main() {
  final start = DateTime.utc(2026, 12, 18, 23, 37);
  // 4.95 km at 5:00 per km: under 5 km on GPS, so only the event path (the
  // elapsed time) or the 0.5% tolerance can put it on the 5K board.
  engine.RunFile run({int n = 1, int seconds = 1485}) =>
      freeRunFile(n: n, start: start, seconds: seconds, secPerKm: 300);

  Future<engine.BoardRun?> onBoard(MemoryRunStore store, String id) async {
    final boards = await store.boards();
    final b = boards.byKey['be:5000'];
    if (b == null) return null;
    for (final r in b.ranked) {
      if (r.runId == id) return r;
    }
    return null;
  }

  test('tagging puts the run on the 5K board as an event; untagging removes '
      'it', () async {
    final r = run();
    final store = MemoryRunStore(files: [r]);
    await store.list();
    final before = (await store.load(r.id))!;
    expect(canTagAsEvent(before), isTrue);
    expect(eventTagged(before), isFalse);
    expect(await onBoard(store, r.id), isNull);

    final tagged = await store.setEventTag(r.id, true);
    expect(eventTagged(tagged), isTrue);
    expect(canTagAsEvent(tagged), isFalse, reason: 'already tagged');
    final row = await onBoard(store, r.id);
    expect(row, isNotNull);
    expect(row!.isEvent, isTrue);
    expect(row.metric, closeTo(1485, 1));

    final untagged = await store.setEventTag(r.id, false);
    expect(eventTagged(untagged), isFalse);
    expect(untagged.sidecar.parkrun, isNull);
    expect(await onBoard(store, r.id), isNull);
  });

  test(
    'official time rides beside the watch time and goes with the tag',
    () async {
      final r = run();
      final store = MemoryRunStore(files: [r]);
      await store.list();
      await store.setEventTag(r.id, true);
      await store.setOfficialTime(r.id, 1495);
      final row = (await onBoard(store, r.id))!;
      expect(row.metric, closeTo(1485, 1));
      expect(row.officialMetric, 1495);
      final gone = await store.setEventTag(r.id, false);
      expect(gone.sidecar.parkrun, isNull);
      expect(await onBoard(store, r.id), isNull);
    },
  );

  test(
    'a run too short, or already started as the event, offers no tag',
    () async {
      final short = run(n: 2, seconds: 1200);
      final started = eventRunFile(
        n: 3,
        start: start.add(const Duration(days: 7)),
        eventName: 'x',
      );
      final store = MemoryRunStore(files: [short, started]);
      await store.list();
      expect(canTagAsEvent((await store.load(short.id))!), isFalse);
      expect(canTagAsEvent((await store.load(started.id))!), isFalse);
    },
  );

  test('the tag survives the index: boardInput carries it', () async {
    final r = run();
    final store = MemoryRunStore(files: [r]);
    await store.list();
    await store.setEventTag(r.id, true);
    final boards = await store.boards();
    expect(boards.inputOf(r.id)!.eventTagged, isTrue);
  });
}
