import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/platform/health_gateway.dart';
import 'package:run_solo/screens/companion_screen.dart';
import 'package:run_solo/screens/home_screen.dart';
import 'package:run_solo/screens/plan_screen.dart';
import 'package:run_solo/screens/run_detail_screen.dart';
import 'package:run_solo/screens/settings_screen.dart';
import 'package:run_solo/screens/weekly_load_page.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/sessions.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/theme/ledger_tokens.dart';
import 'package:run_solo/theme/theme.dart';
import 'package:run_solo/topo/pack_models.dart';
import 'package:run_solo/widgets/identity_score_cards.dart';
import 'package:run_solo/widgets/ledger_dialog.dart';

import '../helpers.dart';
import '../overlay/overlay_support.dart';
import '../route_fixtures.dart';
import '../run_fixtures.dart';
import '../screens/follow_route_test.dart' show openStart;
import '../screens/intervals_test.dart' as intervals;
import '../screens/load_warning_test.dart' show hotWeek;
import '../screens/plan_test.dart' show planAt;
import '../screens/readiness_test.dart' show runWithRest;
import '../screens/settings_support.dart' show switchOf;
import '../topo/scripted_pack_manager.dart';
import '../widgets/pace_nudge_line_test.dart' show easyRuns, host;

/// Every non-live dialog: display-face title, filled Ledger buttons, same
/// words, order and actions. A missing PNG fails: commit it from
/// `goldens-pr-<N>`.
Future<void> golden(WidgetTester tester, String name) async {
  expect(
    File('test/golden/goldens/$name.png').existsSync() || autoUpdateGoldenFiles,
    isTrue,
    reason: 'golden $name.png missing: commit it from the CI goldens release',
  );
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$name.png'),
  );
}

/// Settle the open dialog, check it is the shared one, and shoot it.
Future<void> shoot(WidgetTester tester, String name, {String? destroys}) async {
  await pumpTimes(tester, 4);
  await settleAnimations(tester);
  expect(find.byType(LedgerDialog), findsOneWidget);
  expect(tester.widget<AlertDialog>(find.byType(AlertDialog)).scrollable, true);
  final buttons = tester.widgetList<TextButton>(
    find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextButton),
    ),
  );
  expect(buttons, isNotEmpty);
  final danger = Theme.of(tester.element(find.byType(TextButton).last))
      .extension<RunSoloTokens>()!
      .semDanger;
  final inDanger = <String>[];
  for (final b in buttons) {
    expect(b.style!.backgroundColor!.resolve({}), Ledger.card2);
    final word = (b.child! as Text).data!;
    expect(word, word.toUpperCase());
    if (b.style!.foregroundColor!.resolve({}) == danger) inDanger.add(word);
  }
  // The destructive choice, and only it, takes the danger colour.
  expect(inDanger, [?destroys]);
  final dialog = tester.widget<LedgerDialog>(find.byType(LedgerDialog));
  // Within the dialog: a screen button may carry the same words.
  expect(
    find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text(ledgerDialogTitle(dialog.title)),
    ),
    findsOneWidget,
  );
  await golden(tester, '${name}_360x640');
}

/// A 360x640 phone. Call after [pumpApp], which resets the view.
Future<void> phone(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 1920);
  await pumpTimes(tester, 6);
}

Future<void> press(WidgetTester tester, Finder f) async {
  await tapVisible(tester, f);
  await pumpTimes(tester, 4);
}

void main() {
  final milos = fixtureRegion('milos', 'Milos, Greece', 3122553);

  Future<void> openMaps(WidgetTester tester) async {
    await pumpApp(
      tester,
      fakeServices(
        topo: ScriptedPackManager(
          scriptedRegions: [milos],
          used: 3122553,
          statuses: {'milos': const PackStatus(PackStatusKind.installed)},
        ),
      ),
      pushRoute: Routes.offlineMaps,
    );
    await phone(tester);
  }

  testWidgets('offline maps: delete dialog', (tester) async {
    await openMaps(tester);
    await press(tester, find.byKey(const ValueKey('delete-milos')));
    await shoot(tester, 'offline_maps_delete_dialog', destroys: 'DELETE');
  });

  testWidgets('offline maps: map data dialog', (tester) async {
    await openMaps(tester);
    await press(tester, find.text('MAP DATA'));
    await shoot(tester, 'offline_maps_credits_dialog');
  });

  testWidgets('companion: switch off daily check-in dialog', (tester) async {
    late final OverlayRig rig;
    await tester.runAsync(() async {
      rig = await overlayRig(memoryStore: true);
    });
    addTearDown(rig.dispose);
    await pumpApp(
      tester,
      fakeServices(companion: rig.companion, overlay: rig.host),
      home: const CompanionScreen(),
    );
    await phone(tester);
    await tester.runAsync(() => rig.host.setOn(true));
    await pumpTimes(tester, 4);
    const key = ValueKey('companion-overlay-switch');
    await scrollTo(tester, find.byKey(key));
    await press(tester, find.byKey(key));
    await shoot(
      tester,
      'companion_overlay_off_dialog',
      destroys: 'DELETE AND SWITCH OFF',
    );
  });

  testWidgets('plan: end this plan', (tester) async {
    await pumpApp(
      tester,
      fakeServices(plan: planAt(testNow)),
      home: PlanScreen(now: now),
    );
    await phone(tester);
    final end = find.byKey(const ValueKey('plan-end'));
    await tester.scrollUntilVisible(end, 300);
    await press(tester, end);
    await shoot(tester, 'plan_end_dialog', destroys: 'END PLAN');
  });

  testWidgets('follow route: delete a route', (tester) async {
    await openStart(tester, routes: [testRoute()]);
    await press(tester, find.byKey(const ValueKey('follow-route-row')));
    await settleAnimations(tester);
    await press(tester, find.byKey(const ValueKey('route-delete-route-1')));
    await shoot(tester, 'route_delete_dialog', destroys: 'DELETE');
  });

  testWidgets('intervals: rename a session', (tester) async {
    await pumpApp(
      tester,
      fakeServices(
        customSessions: [
          CustomSession(
            id: 'aa',
            name: 'Hills',
            createdAt: DateTime.utc(2026, 9, 20),
          ),
        ],
      ),
      pushRoute: Routes.start,
    );
    await pumpTimes(tester, 4);
    await press(tester, find.text('INTERVALS'));
    await settleAnimations(tester);
    final row = find.byKey(const ValueKey('sheet-custom:aa'));
    await intervals.scrollTo(tester, row);
    await tester.longPress(row);
    await settleAnimations(tester);
    await press(tester, find.byKey(const ValueKey('custom-rename')));
    await shoot(tester, 'session_rename_dialog');
  });

  testWidgets('settings: send all past runs', (tester) async {
    await pumpApp(
      tester,
      fakeServices(
        health: FakeHealthGateway(),
        files: [freeRunFile(n: 90, start: DateTime.utc(2026, 9, 1, 6))],
      ),
      home: SettingsScreen(now: now),
    );
    await phone(tester);
    await scrollTo(tester, switchOf('Health Connect'));
    await press(tester, switchOf('Health Connect'));
    await scrollTo(tester, find.text('Send all past runs'));
    await press(tester, find.text('Send all past runs'));
    await shoot(tester, 'settings_backfill_dialog');
  });

  testWidgets('run detail: name this run', (tester) async {
    final r = freeRunFile(n: 3, start: DateTime.utc(2026, 9, 20, 6));
    await pumpApp(
      tester,
      fakeServices(files: [r]),
      home: RunDetailScreen(runId: r.id),
    );
    await phone(tester);
    await press(tester, find.byKey(const ValueKey('rename-run')));
    await shoot(tester, 'run_rename_dialog');
  });

  testWidgets('weekly load: why this number', (tester) async {
    await pumpApp(
      tester,
      fakeServices(),
      home: WeeklyLoadPage(
        weeks: engine.WeekLoad.sample(engine.LoadSample.nohr),
      ),
    );
    await phone(tester);
    await press(tester, find.byKey(const ValueKey('load-why')));
    await shoot(tester, 'weekly_load_why_dialog');
  });

  Future<void> home(WidgetTester tester, List<RunSummary> runs) async {
    await pumpApp(
      tester,
      fakeServices(runs: runs),
      home: underLedger(HomeScreen(now: now)),
    );
    await phone(tester);
  }

  testWidgets('home: why this load warning', (tester) async {
    await home(tester, hotWeek());
    await press(tester, find.byKey(const ValueKey('load-why')));
    await shoot(tester, 'load_warning_dialog');
  });

  testWidgets('start: why this load warning', (tester) async {
    await pumpApp(
      tester,
      fakeServices(runs: hotWeek()),
      pushRoute: Routes.start,
    );
    await phone(tester);
    await press(tester, find.byKey(const ValueKey('load-warning')));
    await shoot(tester, 'start_load_dialog');
  });

  testWidgets('home: resting heart rate', (tester) async {
    await home(tester, [
      runWithRest('a', 0, 62),
      runWithRest('b', 2, 54),
      runWithRest('c', 4, 56),
      runWithRest('d', 6, 55),
    ]);
    await press(tester, find.byKey(const ValueKey('readiness-info')));
    await shoot(tester, 'readiness_dialog');
  });

  testWidgets('home: why this pace change', (tester) async {
    await pumpApp(
      tester,
      fakeServices(runs: easyRuns()),
      home: host(easyRuns()),
    );
    await phone(tester);
    await press(tester, find.byKey(const ValueKey('pace-nudge-why')));
    await shoot(tester, 'pace_nudge_dialog');
  });

  testWidgets('scores: what a score means', (tester) async {
    await pumpApp(
      tester,
      fakeServices(),
      home: Builder(
        builder: (context) => Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(Space.x16),
            child: const IdentityScoreCards(
              scores: {},
              hero: null,
              profileSex: ProfileSex.notSet,
              age: null,
            ),
          ),
        ),
      ),
    );
    await phone(tester);
    await press(tester, find.byIcon(Icons.info_outline).first);
    await shoot(tester, 'score_info_dialog');
  });

  testWidgets('home: what a 12-minute test is', (tester) async {
    await home(tester, [
      summary(id: 'cooper', start: testNow, mode: RecordMode.cooper),
    ]);
    await press(tester, find.byTooltip('12-minute test info'));
    await shoot(tester, 'cooper_info_dialog');
  });
}
