import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/platform/fake_gateway.dart';
import 'package:run_solo/share/share_card.dart';
import 'package:run_solo/share/share_card_sheet.dart';
import 'package:run_solo/theme/theme.dart';

import '../helpers.dart';

/// Screens and sheets that had no golden before their Ledger restyle. A
/// missing PNG fails: commit it from the `goldens-pr-<N>` release.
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

void main() {
  testWidgets('strap pairing with straps found', (tester) async {
    await pumpApp(
      tester,
      fakeServices(ble: FakeBleGateway()),
      pushRoute: Routes.pairing,
    );
    tester.view.physicalSize = const Size(1080, 1920);
    await pumpTimes(tester, 4);
    await tester.tap(find.text('SCAN'));
    await pumpTimes(tester, 4);
    await settleAnimations(tester);
    expect(find.text('SCAN AGAIN'), findsOneWidget);
    await golden(tester, 'pairing_found_360x640');
  });

  testWidgets('set up: the privacy sheet', (tester) async {
    await pumpApp(tester, fakeServices(), pushRoute: Routes.permissions);
    tester.view.physicalSize = const Size(1080, 1920);
    await pumpTimes(tester, 4);
    await tapVisible(
      tester,
      find.byKey(const ValueKey('onboarding-privacy-more')),
    );
    await pumpTimes(tester, 4);
    await settleAnimations(tester);
    expect(find.byKey(const ValueKey('privacy-sheet')), findsOneWidget);
    await golden(tester, 'privacy_sheet_360x640');
  });

  testWidgets('share sheet: Ledger chrome around the full-colour card', (
    tester,
  ) async {
    await pumpApp(
      tester,
      fakeServices(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showShareCardSheet(
              context,
              data: const RunCardData(
                title: 'Morning Free',
                typeName: 'FREE',
                colour: AuroraRunType.free,
                date: 'Sat 12 Sep',
                distance: '5.00 km',
                time: '25:50',
                truePace: '5:10/km',
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    tester.view.physicalSize = const Size(1080, 1920);
    await pumpTimes(tester, 2);
    await tester.tap(find.text('open'));
    await pumpTimes(tester, 4);
    await settleAnimations(tester);
    expect(find.byKey(const ValueKey('share-card-go')), findsOneWidget);
    await golden(tester, 'share_card_sheet_360x640');
  });
}
