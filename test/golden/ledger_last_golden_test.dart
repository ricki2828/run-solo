import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/fake_gateway.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/intervals_connect_sheet.dart';
import 'package:run_solo/screens/recording_screen.dart';
import 'package:run_solo/screens/recovery_dialog.dart';
import 'package:run_solo/state/intervals_icu.dart';
import 'package:run_solo/theme/ledger_tokens.dart';
import 'package:run_solo/theme/theme.dart';

import '../helpers.dart';
import '../screens/recovery_dialog_test.dart' show orphan;

/// The recovery dialog and the Intervals.icu sheet had no golden before their
/// Ledger restyle. A missing PNG fails: commit it from `goldens-pr-<N>`.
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

bool onLedgerAt(WidgetTester tester, Finder f) =>
    onLedger(Theme.of(tester.element(f)).extension<RunSoloTokens>()!);

void main() {
  testWidgets('recovery dialog: on Ledger, same buttons, still resumes', (
    tester,
  ) async {
    final fake = FakeRecorderGateway(now: now, orphans: [orphan()]);
    await pumpApp(
      tester,
      fakeServices(recorder: fake),
      checkRecoveryOnOpen: true,
    );
    tester.view.physicalSize = const Size(1080, 1920);
    await pumpTimes(tester, 6);
    await settleAnimations(tester);
    expect(find.byType(RecoveryDialog), findsOneWidget);
    expect(onLedgerAt(tester, find.byType(AlertDialog)), isTrue);
    // Order unchanged: FINISH (text) then RESUME (filled).
    final finish = find.widgetWithText(TextButton, 'FINISH');
    final resume = find.widgetWithText(FilledButton, 'RESUME');
    expect(tester.getCenter(finish).dx, lessThan(tester.getCenter(resume).dx));
    await tester.tap(resume);
    await pumpTimes(tester, 8);
    expect(fake.state, RecorderState.recording);
    expect(fake.orphans, isEmpty);
    expect(find.byType(RecordingScreen), findsOneWidget);
  });

  // The dialog opened from the check prints the wall clock, so the picture is
  // of the same dialog with a fixed time.
  testWidgets('recovery dialog golden', (tester) async {
    await pumpApp(
      tester,
      fakeServices(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<RecoveryChoice>(
              context: context,
              builder: (_) => RecoveryDialog(
                orphan: orphan(),
                now: DateTime(2026, 9, 24, 12),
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
    expect(find.textContaining('11:47'), findsOneWidget);
    await golden(tester, 'recovery_dialog_360x640');
  });

  testWidgets('Intervals.icu sheet', (tester) async {
    // Nothing is sent while the sheet is only open.
    final target = IntervalsIcuTarget(store: MemorySecretStore());
    await pumpApp(
      tester,
      fakeServices(exportTargets: [target]),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showIntervalsConnectSheet(context, target: target),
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
    expect(find.byType(IntervalsConnectSheet), findsOneWidget);
    expect(onLedgerAt(tester, find.byType(IntervalsConnectSheet)), isTrue);
    await golden(tester, 'intervals_connect_sheet_360x640');
  });
}
