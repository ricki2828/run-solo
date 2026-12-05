import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/screens/companion_screen.dart';
import 'package:run_solo/theme/ledger_tokens.dart';
import 'package:run_solo/topo/pack_models.dart';

import '../helpers.dart';
import '../overlay/overlay_support.dart';
import '../topo/scripted_pack_manager.dart';

/// The offline-maps and companion dialogs: filled Ledger buttons, same words,
/// order and actions. A missing PNG fails: commit it from `goldens-pr-<N>`.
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

/// Every button in the open dialog is the filled Ledger step.
void expectFilled(WidgetTester tester) {
  final buttons = tester.widgetList<TextButton>(
    find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextButton),
    ),
  );
  expect(buttons, isNotEmpty);
  for (final b in buttons) {
    expect(b.style!.backgroundColor!.resolve({}), Ledger.card2);
  }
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
    tester.view.physicalSize = const Size(1080, 1920);
    await pumpTimes(tester, 3);
  }

  testWidgets('offline maps: delete dialog', (tester) async {
    await openMaps(tester);
    await tapVisible(tester, find.byKey(const ValueKey('delete-milos')));
    await pumpTimes(tester, 3);
    await settleAnimations(tester);
    expectFilled(tester);
    await golden(tester, 'offline_maps_delete_dialog_360x640');
  });

  testWidgets('offline maps: map data dialog', (tester) async {
    await openMaps(tester);
    await tapVisible(tester, find.text('MAP DATA'));
    await pumpTimes(tester, 3);
    await settleAnimations(tester);
    expectFilled(tester);
    await golden(tester, 'offline_maps_credits_dialog_360x640');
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
    tester.view.physicalSize = const Size(1080, 1920);
    await pumpTimes(tester, 6);
    await tester.runAsync(() => rig.host.setOn(true));
    await pumpTimes(tester, 4);
    const key = ValueKey('companion-overlay-switch');
    await scrollTo(tester, find.byKey(key));
    await tester.tap(find.byKey(key));
    await pumpTimes(tester, 4);
    await settleAnimations(tester);
    expectFilled(tester);
    await golden(tester, 'companion_overlay_off_dialog_360x640');
  });
}
