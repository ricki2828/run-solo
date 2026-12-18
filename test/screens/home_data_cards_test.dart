import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/services.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/progress_screen.dart';
import 'package:run_solo/screens/start_screen.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/widgets/home_data_cards.dart';

import '../helpers.dart';
import '../run_fixtures.dart';
import 'home_hero_support.dart';

class _CountingStore extends MemoryRunStore {
  _CountingStore({super.files});
  int loads = 0;

  @override
  Future<RunDetail?> load(String id) {
    loads++;
    return super.load(id);
  }
}

void main() {
  final splits = find.byKey(const ValueKey('home-last-splits'));
  final vo2 = find.byKey(const ValueKey('home-vo2-tile'));
  final best = find.byKey(const ValueKey('home-5k-tile'));
  final paces = find.byKey(const ValueKey('home-paces'));

  Future<void> pump(WidgetTester tester, AppServices services) async {
    await pumpApp(tester, services, home: underLedger(const ProgressScreen()));
    await useTallPhoneView(tester);
    await pumpTimes(tester, 8);
  }

  testWidgets('a new runner has none of the cards', (tester) async {
    await pump(tester, fakeServices());
    for (final card in [splits, vo2, best, paces]) {
      expect(card, findsNothing);
    }
  });

  testWidgets('HomeDataCards free runs: pace by km and the 5K best with gain', (
    tester,
  ) async {
    final services = fakeServices(
      files: [
        freeRunFile(
          n: 1,
          start: testNow.subtract(const Duration(days: 8)),
          seconds: 2100,
          secPerKm: 360,
        ),
        freeRunFile(
          n: 2,
          start: testNow.subtract(const Duration(days: 1)),
          seconds: 2100,
          secPerKm: 330,
        ),
      ],
    );
    await pumpApp(
      tester,
      services,
      home: underLedger(
        Scaffold(
          body: SingleChildScrollView(
            child: HomeDataCards(
              load: 0,
              runs: services.history.list(),
              units: Units.km,
              now: testNow,
              onOpenRun: (_) {},
            ),
          ),
        ),
      ),
    );
    await useTallPhoneView(tester);
    await pumpTimes(tester, 8);
    expect(splits, findsOneWidget);
    expect(find.text('LAST RUN · PACE PER KM'), findsOneWidget);
    expect(best, findsOneWidget);
    expect(find.textContaining('quicker than before'), findsOneWidget);
    // No prepared live context in this fixture: no VO2 figure, no paces.
    expect(vo2, findsNothing);
    expect(paces, findsNothing);
  });

  testWidgets('Progress hides duplicate last-run splits and 5K tile', (
    tester,
  ) async {
    await pump(
      tester,
      fakeServices(
        files: [
          freeRunFile(
            n: 1,
            start: testNow.subtract(const Duration(days: 1)),
            seconds: 2100,
            secPerKm: 330,
          ),
        ],
      ),
    );
    expect(splits, findsNothing);
    expect(best, findsNothing);
  });

  testWidgets('a session last: no km chart; VO2 and paces from live', (
    tester,
  ) async {
    await pump(tester, heroServices(reducedMotion: true));
    expect(splits, findsNothing);
    expect(vo2, findsOneWidget);
    expect(paces, findsOneWidget);
    for (final label in ['Easy', 'Tempo', 'Threshold', 'VO2 max']) {
      expect(
        find.descendant(of: paces, matching: find.text(label)),
        findsOneWidget,
      );
    }
  });

  final nudge = find.byKey(const ValueKey('home-vo2-test'));
  final nudgeText = find.text('Run a test to update ›');

  testWidgets('paces from a 10 week old figure: dated, no nudge', (
    tester,
  ) async {
    await pump(
      tester,
      heroServices(reducedMotion: true, age: const Duration(days: 70)),
    );
    expect(
      find.descendant(of: paces, matching: find.textContaining('weeks ago')),
      findsOneWidget,
    );
    expect(nudgeText, findsNothing);
  });

  testWidgets('past 12 weeks: one nudge that opens the test picker', (
    tester,
  ) async {
    final services = heroServices(
      reducedMotion: true,
      age: const Duration(days: 182),
    );
    await pump(tester, services);
    // Once, on the VO2 tile; the paces card below does not repeat it.
    expect(nudgeText, findsOneWidget);
    expect(find.descendant(of: vo2, matching: nudgeText), findsOneWidget);
    expect(paces, findsOneWidget);
    expect(find.descendant(of: paces, matching: nudgeText), findsNothing);
    await tester.ensureVisible(nudge);
    await tester.tap(nudge);
    await pumpTimes(tester, 6);
    expect(find.byType(StartScreen), findsOneWidget);
    expect(services.settings.settings.lastMode, RecordMode.cooper);
    expect(services.settings.settings.goalRun, isFalse);
  });

  testWidgets('a fresh figure is plain; over 6 weeks it reads rough', (
    tester,
  ) async {
    final rough = find.descendant(of: vo2, matching: find.textContaining('~'));
    await pump(tester, heroServices(reducedMotion: true));
    expect(rough, findsNothing);
    await pump(
      tester,
      heroServices(reducedMotion: true, age: const Duration(days: 70)),
    );
    expect(rough, findsOneWidget);
    expect(
      find.descendant(
        of: vo2,
        matching: find.textContaining('Rough, from your'),
      ),
      findsOneWidget,
    );
    expect(nudge, findsNothing);
  });

  testWidgets('a 5K best from another year says which', (tester) async {
    final services = fakeServices(
      files: [
        freeRunFile(
          n: 1,
          start: testNow.subtract(const Duration(days: 400)),
          seconds: 2100,
          secPerKm: 330,
        ),
      ],
    );
    await pumpApp(
      tester,
      services,
      home: underLedger(
        Scaffold(
          body: SingleChildScrollView(
            child: HomeDataCards(
              load: 0,
              runs: services.history.list(),
              units: Units.km,
              now: testNow,
              onOpenRun: (_) {},
            ),
          ),
        ),
      ),
    );
    await useTallPhoneView(tester);
    await pumpTimes(tester, 8);
    expect(
      find.descendant(of: best, matching: find.textContaining(' 2025')),
      findsOneWidget,
    );
  });

  testWidgets('two refreshes read the last run file once', (tester) async {
    final run = freeRunFile(
      n: 1,
      start: testNow.subtract(const Duration(days: 1)),
    );
    final store = _CountingStore(files: [run]);
    final refresh = ValueNotifier(0);
    addTearDown(refresh.dispose);
    await pumpApp(
      tester,
      fakeServices(history: store),
      home: Scaffold(
        body: ValueListenableBuilder<int>(
          valueListenable: refresh,
          builder: (context, n, _) => SingleChildScrollView(
            child: HomeDataCards(
              load: n,
              runs: store.list(),
              units: Units.km,
              now: testNow,
              onOpenRun: (_) {},
            ),
          ),
        ),
      ),
    );
    await pumpTimes(tester, 6);
    expect(splits, findsOneWidget);
    for (var i = 0; i < 2; i++) {
      refresh.value++;
      await pumpTimes(tester, 6);
    }
    expect(store.loads, 1);
    // The runner edits the run: read again.
    store.sidecars[run.id] = engine.RunSidecar(runId: run.id);
    refresh.value++;
    await pumpTimes(tester, 6);
    expect(store.loads, 2);
  });

  testWidgets('large text on 360: the cards do not overflow', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(tester, heroServices(reducedMotion: true));
    expect(tester.takeException(), isNull);
  });
}
