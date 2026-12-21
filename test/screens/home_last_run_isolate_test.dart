import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/screens/home_screen.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/widgets/home_motion/motion_kit.dart';

import '../helpers.dart';
import 'home_hero_support.dart';
import 'home_motion_support.dart';

/// #519 re-review P1: on a phone the last run's picture is read in a real
/// isolate (FileRunStore.readRun, runOffThread = Isolate.run). Home's worker
/// must be sendable: a closure that shares a context with the State is not,
/// the isolate refuses it, readRun gives null and no route ever draws.
void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('runsolo-lastrun-'));
  tearDown(() => dir.deleteSync(recursive: true));

  testWidgets('a run file on disk draws its route on Home (real isolate)', (
    tester,
  ) async {
    final store = FileRunStore(Directory('${dir.path}/runs'));
    await tester.runAsync(() async {
      await store.importBundles([engine.RunBundle(run: zonedLoop())]);
      await store.list();
    });
    await pumpApp(
      tester,
      heroServices(history: store, intervalSummary: false),
      home: HomeScreen(now: now),
    );
    final route = find.descendant(
      of: find.byKey(const ValueKey('last-run-visual')),
      matching: find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is RouteReplayPainter,
      ),
    );
    // Real file reads and a real isolate: let them land between frames.
    for (var i = 0; i < 120 && route.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(find.byKey(const ValueKey('home-last-run')), findsOneWidget);
    expect(route, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
