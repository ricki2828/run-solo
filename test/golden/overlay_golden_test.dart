import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/screens/home_screen.dart';
import 'package:run_solo/state/progress_snapshot.dart';
import 'package:run_solo/state/settings.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import '../helpers.dart';
import '../overlay/overlay_support.dart';

/// The fitness overlay on Home, with the realistic week from the support
/// fixture (two runs, a gym day, a rest day, a race sim, hockey, a long run;
/// two answered days and some habit dots). The card, the strip and the tile
/// sit in Run's own theme; with the overlay off Home is untouched.
void main() {
  late OverlayRig rig;

  Future<void> pumpHome(
    WidgetTester tester, {
    required FakeOverlayServer server,
    bool on = true,
    double scroll = 0,
  }) async {
    await tester.runAsync(() async {
      rig = await overlayRig(server: server, switchedOn: on, memoryStore: true);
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
    if (scroll != 0) {
      await tester.drag(
        find.byType(SingleChildScrollView).first,
        Offset(0, -scroll),
      );
      await pumpTimes(tester, 4);
    }
  }

  Future<void> pumpTile(WidgetTester tester, FakeOverlayServer server) async {
    await tester.runAsync(() async {
      rig = await overlayRig(
        server: server,
        switchedOn: true,
        memoryStore: true,
      );
    });
    await pumpApp(
      tester,
      fakeServices(companion: rig.companion, overlay: rig.host),
      home: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [HealthAgeTile(controller: rig.host.overlay)],
            ),
          ),
        ),
      ),
    );
    tester.view.physicalSize = const Size(1080, 800 * 3);
    await pumpTimes(tester, 6);
  }

  tearDown(() async => rig.dispose());

  Future<void> check(WidgetTester tester, String name) async {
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

  testWidgets('Home with the overlay off is unchanged', (tester) async {
    // Offered by the server but not switched on: not one overlay widget.
    await pumpHome(tester, server: FakeOverlayServer(), on: false, scroll: 420);
    expect(find.byKey(const ValueKey('overlay-checkin-card')), findsNothing);
    expect(find.byKey(const ValueKey('overlay-week-strip')), findsNothing);
    expect(find.byKey(const ValueKey('overlay-health-age-tile')), findsNothing);
    expect(find.byKey(const ValueKey('home-coach-card')), findsOneWidget);
    await check(tester, 'overlay_home_off_360x800');
  });

  testWidgets('Home: check-in card unanswered, above the coach card', (
    tester,
  ) async {
    await pumpHome(tester, server: FakeOverlayServer(), scroll: 420);
    final card = find.byKey(const ValueKey('overlay-checkin-card'));
    expect(card, findsOneWidget);
    expect(find.text('YESTERDAY · WED 23 SEP'), findsOneWidget);
    expect(
      tester.getTopLeft(card).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const ValueKey('home-coach-card'))).dy,
      ),
    );
    await check(tester, 'overlay_home_card_unanswered_360x800');
  });

  testWidgets('Home: check-in card at large text keeps words whole', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpHome(tester, server: FakeOverlayServer());
    final card = find.byKey(const ValueKey('overlay-checkin-card'));
    await tester.ensureVisible(card);
    await pumpTimes(tester, 4);
    expect(tester.takeException(), isNull);
    await check(tester, 'overlay_home_card_text13_360x800');
  });

  testWidgets('Home: check-in answered, three dots on yesterday', (
    tester,
  ) async {
    final server = FakeOverlayServer(
      reply: () => overlayReply(
        yesterday: {'food': 'yes', 'sleep': 'no', 'alcohol': 'few'},
      ),
    );
    await pumpHome(tester, server: server, scroll: 420);
    expect(find.byKey(const ValueKey('overlay-checkin-card')), findsNothing);
    for (final r in ['food', 'sleep', 'alcohol']) {
      expect(
        find.byKey(ValueKey('overlay-habit-2026-09-23-$r')),
        findsOneWidget,
      );
    }
    await check(tester, 'overlay_home_card_answered_360x800');
  });

  testWidgets('Health Age tile: no number yet, what is missing', (
    tester,
  ) async {
    await pumpTile(
      tester,
      FakeOverlayServer(
        reply: () => overlayReply(why: const ['need_vo2', 'need_answers']),
      ),
    );
    await check(tester, 'overlay_health_age_missing_360x800');
  });

  testWidgets('Health Age tile: offset only', (tester) async {
    await pumpTile(
      tester,
      FakeOverlayServer(
        reply: () =>
            overlayReply(healthAge: healthAgeReply(value: null), why: const []),
      ),
    );
    await check(tester, 'overlay_health_age_offset_360x800');
  });

  testWidgets('Health Age tile: a number with the 28-day change', (
    tester,
  ) async {
    await pumpTile(
      tester,
      FakeOverlayServer(
        reply: () => overlayReply(healthAge: healthAgeReply(), why: const []),
      ),
    );
    await check(tester, 'overlay_health_age_value_360x800');
  });
}
