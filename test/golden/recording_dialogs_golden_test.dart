import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/platform/fake_gateway.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/theme/ledger_tokens.dart';
import 'package:run_solo/theme/supreme.dart';

import '../helpers.dart';

/// The two dialogs on the record screen (Discard, and the treadmill distance
/// asked at STOP): only their buttons take the system's pills. The screen
/// itself is not touched.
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

Map<String, ButtonStyle> styles(WidgetTester tester) => {
  for (final b in tester.widgetList<TextButton>(
    find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextButton),
    ),
  ))
    (b.child! as Text).data!: b.style ?? const ButtonStyle(),
};

void main() {
  Future<FakeRecorderGateway> recording(WidgetTester tester) async {
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(
      recorder: fake,
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.treadmill,
      ),
    );
    await services.recording.start(RecordMode.treadmill, null, Units.km);
    await pumpApp(tester, services, pushRoute: Routes.recording);
    tester.view.physicalSize = const Size(1080, 1920);
    fake.advance(const Duration(minutes: 10));
    await pumpTimes(tester, 5);
    await tester.tap(find.byKey(const ValueKey('stop')));
    await pumpTimes(tester, 4);
    return fake;
  }

  testWidgets('record: discard this run?', (tester) async {
    await recording(tester);
    await tester.tap(find.byKey(const ValueKey('finish-discard')));
    await settleAnimations(tester);
    await golden(tester, 'record_discard_dialog_360x640');
    final s = styles(tester);
    expect(s.keys, ['KEEP', 'DISCARD']);
    for (final e in s.entries) {
      expect(e.value.shape?.resolve({}), const StadiumBorder(), reason: e.key);
    }
    expect(s['DISCARD']!.foregroundColor!.resolve({}), Ledger.error);
    // KEEP is the quiet pill: raised fill, plain text colour.
    expect(s['KEEP']!.backgroundColor!.resolve({}), Ledger.card2);
    expect(s['KEEP']!.foregroundColor!.resolve({}), Ledger.text);
  });

  testWidgets('record: treadmill distance at STOP', (tester) async {
    await recording(tester);
    await tester.tap(find.byKey(const ValueKey('finish-save')));
    await pumpTimes(tester, 4);
    await settleAnimations(tester);
    await golden(tester, 'record_distance_dialog_360x640');
    final s = styles(tester);
    expect(s.keys, ['CANCEL', 'SAVE']);
    for (final e in s.entries) {
      expect(e.value.shape?.resolve({}), const StadiumBorder(), reason: e.key);
    }
    expect(s['SAVE']!.backgroundColor!.resolve({}), SupremePalette.run);
    expect(s['CANCEL']!.backgroundColor!.resolve({}), Ledger.card2);
    expect(s['CANCEL']!.foregroundColor!.resolve({}), Ledger.text);
  });
}
