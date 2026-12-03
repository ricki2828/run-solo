import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/live_context.dart';

import '../run_fixtures.dart';

/// A Free run counted as a 12-minute test: it sets the VO2 figure under its
/// own day, and the answer travels with an export.
void main() {
  final d1 = DateTime.utc(2026, 9, 24, 6);
  late Directory dir;
  final stores = <FileRunStore>[];

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('runsolo-retag-');
  });
  tearDown(() async {
    for (final s in stores) {
      await s.derivedIdle;
    }
    stores.clear();
    await dir.delete(recursive: true);
  });

  Future<FileRunStore> storeAt(
    String sub,
    List<engine.RunBundle> bundles,
  ) async {
    final store = FileRunStore(Directory('${dir.path}/$sub/runs'));
    store.deriveBatch = FileRunStore.deriveInIsolate;
    stores.add(store);
    await store.importBundles(bundles);
    await store.list();
    await store.derivedIdle;
    return store;
  }

  final short = freeRunFile(n: 1, start: d1, seconds: 768);

  test('after Yes the VO2 figure is the test, on the run\'s day', () async {
    final store = await storeAt('a', [engine.RunBundle(run: short)]);
    await store.setOverride(short.id, RecordMode.cooper);
    await store.list();
    await store.derivedIdle;
    final src = LiveContextSource(
      indexFile: store.indexFile,
      now: () => d1.add(const Duration(days: 1)),
    );
    await src.prepare();
    final hero = src.vo2Hero()!;
    expect(hero.sourceLabel, 'Cooper test');
    final day = (await store.load(short.id))!.summary.localStart;
    expect(
      (hero.asOf.year, hero.asOf.month, hero.asOf.day),
      (day.year, day.month, day.day),
    );
  });

  test('export then import keeps the re-tag', () async {
    final from = await storeAt('from', [engine.RunBundle(run: short)]);
    await from.setOverride(short.id, RecordMode.cooper);
    final text = (await engine.RunExportCodec.encode(
      from.exportBundleStream(),
      exportedAt: d1,
    ).toList()).join();
    final to = await storeAt('to', engine.RunExportCodec.decode(text));
    final detail = (await to.load(short.id))!;
    expect(detail.sidecar.runTypeOverride, engine.RunMode.cooper);
    expect(detail.summary.mode, RecordMode.cooper);
  });
}
