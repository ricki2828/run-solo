import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/state/history_store.dart';

import '../run_fixtures.dart';

/// The file store's change key: what Home's last-run cache reads.
void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('runsolo-changekey-');
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });

  test(
    'steady across loads, new after a sidecar edit, null once deleted',
    () async {
      final run = freeRunFile(n: 1, start: DateTime.utc(2026, 9, 10, 6));
      final store = FileRunStore(
        Directory('${dir.path}/runs'),
        profile: () => const engine.UserProfile(age: 40),
      );
      await store.importBundles([engine.RunBundle(run: run)]);
      await store.list();
      await store.derivedIdle;

      final first = await store.changeKey(run.id);
      expect(first, isNotNull);
      await store.load(run.id);
      await store.derivedIdle;
      final loaded = await store.changeKey(run.id);
      expect(await store.changeKey(run.id), loaded);

      await store.setOverride(run.id, RecordMode.trail);
      await store.derivedIdle;
      expect(await store.changeKey(run.id), isNot(loaded));

      await store.delete(run.id);
      expect(await store.changeKey(run.id), isNull);
    },
  );
}
