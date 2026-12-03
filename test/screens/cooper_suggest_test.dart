import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/cooper_suggest_card.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/settings.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// The "was this a 12-minute test?" prompt on a past Free run.
void main() {
  final d1 = DateTime.utc(2026, 9, 24, 6);
  // 12.8 minutes of Free running.
  final short = freeRunFile(n: 1, start: d1, seconds: 768);

  test('the effect on the VO2 number is said before Yes', () {
    final result = candidateOf(short)!;
    String line(engine.FitnessHero? hero) => cooperEffectLine(
      test: result,
      localStart: DateTime(2026, 9, 24, 6),
      distance: '2.61 km',
      hero: hero,
    );
    expect(line(null), startsWith('It would count as VO2 max '));
    expect(line(null), contains('(2.61 km, '));
  });

  testWidgets('asks on run detail; No is remembered', (tester) async {
    final services = fakeServices(
      files: [short],
      settings: const AppSettings(onboardingDone: true),
    );
    await pumpApp(
      tester,
      services,
      pushRoute: Routes.runDetail,
      pushArguments: short.id,
    );
    await pumpTimes(tester, 8);
    expect(find.text('Was this a 12-minute test?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('cooper-no')));
    await pumpTimes(tester, 6);
    expect(find.byKey(const ValueKey('cooper-suggest')), findsNothing);
    expect(services.settings.settings.cooperAnswered, {short.id});
  });

  testWidgets('Yes counts it, and Not a test takes it back', (tester) async {
    final services = fakeServices(
      files: [short],
      settings: const AppSettings(onboardingDone: true),
    );
    await pumpApp(
      tester,
      services,
      pushRoute: Routes.runDetail,
      pushArguments: short.id,
    );
    await pumpTimes(tester, 8);
    await tester.tap(find.byKey(const ValueKey('cooper-yes')));
    await pumpTimes(tester, 8);
    var detail = (await services.history.load(short.id))!;
    expect(detail.sidecar.runTypeOverride, engine.RunMode.cooper);
    await tester.ensureVisible(find.byKey(const ValueKey('cooper-undo')));
    await tester.tap(find.byKey(const ValueKey('cooper-undo')));
    await pumpTimes(tester, 8);
    detail = (await services.history.load(short.id))!;
    expect(detail.sidecar.runTypeOverride, isNull);
    expect(find.byKey(const ValueKey('cooper-suggest')), findsNothing);
  });

  testWidgets('a Yes that fails says so and is asked again', (tester) async {
    final services = fakeServices(
      history: _FailingStore(files: [short]),
      settings: const AppSettings(onboardingDone: true),
    );
    await pumpApp(
      tester,
      services,
      pushRoute: Routes.runDetail,
      pushArguments: short.id,
    );
    await pumpTimes(tester, 8);
    await tester.tap(find.byKey(const ValueKey('cooper-yes')));
    await pumpTimes(tester, 8);
    expect(find.text('Could not save that. Try again.'), findsOneWidget);
    expect(find.byKey(const ValueKey('cooper-suggest')), findsOneWidget);
    expect(services.settings.settings.cooperAnswered, isEmpty);
  });

  test('the answer survives the settings round trip', () {
    final s = const AppSettings().copyWith(cooperAnswered: {'a', 'b'});
    expect(AppSettings.fromJson(s.toJson()).cooperAnswered, {'a', 'b'});
    expect(AppSettings.fromJson(const {}).cooperAnswered, isEmpty);
  });
}

class _FailingStore extends MemoryRunStore {
  _FailingStore({super.files});

  @override
  Future<RunDetail> setOverride(String id, RecordMode? mode) =>
      Future.error(StateError('disk full'));
}

engine.CooperResult? candidateOf(engine.RunFile run) =>
    engine.CooperRetag.candidate(
      run,
      const engine.RunEngine().analyze(run, now: run.end),
      null,
    );
