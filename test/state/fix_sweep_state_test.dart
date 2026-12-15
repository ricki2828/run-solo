import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/format.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/platform/transfer_gateway.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/progress_snapshot.dart';
import 'package:run_solo/state/route_library.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/state/weather.dart';

import '../route_fixtures.dart';
import '../run_fixtures.dart';

class _FailsOnce extends MemoryRouteStore {
  var failed = false;

  @override
  Future<void> save(List<engine.SavedRoute> routes) async {
    if (!failed) {
      failed = true;
      throw const FileSystemException('disk full');
    }
    await super.save(routes);
  }
}

class _Held implements WeatherProvider {
  _Held(this.onFirst);
  final Future<void> Function() onFirst;
  var calls = 0;

  @override
  Future<WeatherFetch> fetch(Uri uri) async {
    if (calls++ == 0) await onFirst();
    return const WeatherRejected(404);
  }
}

void main() {
  final d1 = DateTime.utc(2026, 9, 10, 6);
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('rs-fix-sweep-'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('one failed save does not poison later saves', () async {
    final store = _FailsOnce();
    final lib = RouteLibrary(store, now: () => d1);
    await expectLater(
      lib.importText(gpxText(name: 'first')),
      throwsA(isA<Object>()),
    );
    await lib.addFromRun(freeRunFile(n: 1, start: d1), name: 'second');
    expect(store.routes.map((r) => r.name), contains('second'));
  });

  test('a run that cannot be written is counted as failed', () async {
    final runsDir = Directory('${dir.path}/runs');
    final run = fourByFourFile(n: 1, start: d1);
    Directory('${runsDir.path}/run-${run.id}.json.gz.tmp')
        .createSync(recursive: true);
    final r = await FileRunStore(runsDir)
        .importBundles([engine.RunBundle(run: run)]);
    expect(r.imported, 0);
    expect(r.failed, 1);
  });

  test('a run finishing during a backfill pass keeps its weather', () async {
    final old = fourByFourFile(n: 1, start: d1);
    final fresh = fourByFourFile(n: 2, start: d1.add(const Duration(hours: 1)));
    // A second queued run: the urgent one is only slotted in mid-pass when
    // the pass still has work left.
    final next = fourByFourFile(n: 3, start: d1.add(const Duration(hours: 2)));
    final store = FileRunStore(Directory('${dir.path}/runs'));
    await store.importBundles([
      engine.RunBundle(run: old),
      engine.RunBundle(run: next),
    ]);
    late final WeatherQueue q;
    late Future<void> urgent;
    final provider = _Held(() async {
      await store.importBundles([engine.RunBundle(run: fresh)]);
      urgent = q.fetchForVerdict(fresh.id);
      for (var i = 0; i < 500 && !(await q.queued()).contains(fresh.id); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      // Long enough for fetchForVerdict to mark the run as urgent.
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    q = WeatherQueue(
      file: File('${dir.path}/state/weather-queue.json'),
      store: store,
      provider: provider,
      now: () => d1.add(const Duration(days: 1)),
    );
    await q.enqueue(old.id);
    await q.enqueue(next.id);
    await q.drain();
    await urgent;
    expect(provider.calls, 3);
  });

  test('every picker group names iOS types', () {
    for (final g in [
      ShareSheetTransferGateway.exportGroup,
      ShareSheetTransferGateway.routeGroup,
    ]) {
      expect(g.uniformTypeIdentifiers, isNotEmpty, reason: g.label);
    }
  });

  test('a pace spread is converted for miles', () {
    expect(Fmt.paceSpread(10, Units.km), '10 s/km');
    expect(Fmt.paceSpread(10, Units.mi), '16 s/mi');
  });

  test('the weekly story headline is in miles for a miles runner', () async {
    final runs = await MemoryRunStore(
      files: [freeRunFile(n: 1, start: d1, seconds: 1800)],
    ).list();
    final snap = buildProgressSnapshot(
      runs,
      now: d1.add(const Duration(days: 7)),
      sex: ProfileSex.values.first,
      birthYear: null,
      units: Units.mi,
    );
    expect(snap.story!.headline, contains(' mi'));
    expect(snap.story!.headline, isNot(contains(' km')));
  });
}
