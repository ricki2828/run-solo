import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/health_app.dart';
import 'package:run_solo/screens/home_screen.dart';
import 'package:run_solo/state/progress_snapshot.dart';
import 'package:run_solo/state/settings.dart';

import '../helpers.dart';
import '../overlay/overlay_support.dart';

/// The Health score chip on Home at 360 wide: a score, a dash, and hidden
/// (Health not installed), each at text 1.0 and 1.3.
void main() {
  late OverlayRig rig;
  tearDown(() async => rig.dispose());

  Future<void> shot(
    WidgetTester tester,
    String name, {
    required int? score,
    bool installed = true,
    double textScale = 1.0,
  }) async {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      HealthApp.channel,
      (MethodCall call) async => call.method == 'installed' ? installed : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        HealthApp.channel,
        null,
      ),
    );
    await tester.runAsync(() async {
      rig = await overlayRig(
        server: FakeOverlayServer(
          reply: () => {
            ...overlayReply(),
            'progress': {
              'day': '2026-09-24',
              'score': score,
              'parts': 3,
              'of': 3,
              'computed_at': '2026-09-24T07:00:00Z',
              'delta': score == null ? null : 12,
            },
          },
        ),
        switchedOn: true,
        memoryStore: true,
      );
    });
    await pumpApp(
      tester,
      fakeServices(
        companion: rig.companion,
        overlay: rig.host,
        settings: const AppSettings(
          onboardingDone: true,
          profileSex: ProfileSex.male,
          birthYear: 1982,
        ),
      ),
      home: HomeScreen(now: now, snapshot: ProgressSnapshot.sample('week2')),
    );
    tester.view.physicalSize = const Size(1080, 800 * 3);
    await pumpTimes(tester, 10);
    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey('health-score-chip')),
      installed ? findsOneWidget : findsNothing,
    );
    expect(
      File('test/golden/goldens/$name.png').existsSync() ||
          autoUpdateGoldenFiles,
      isTrue,
      reason: 'missing golden $name',
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  for (final (suffix, scale) in [('', 1.0), ('_text13', 1.3)]) {
    testWidgets('chip with a score$suffix', (tester) async {
      await shot(
        tester,
        'health_chip_score${suffix}_360x800',
        score: 73,
        textScale: scale,
      );
    });

    testWidgets('chip with a dash$suffix', (tester) async {
      await shot(
        tester,
        'health_chip_dash${suffix}_360x800',
        score: null,
        textScale: scale,
      );
    });

    testWidgets('chip hidden without Health$suffix', (tester) async {
      await shot(
        tester,
        'health_chip_hidden${suffix}_360x800',
        score: 73,
        installed: false,
        textScale: scale,
      );
    });
  }
}
