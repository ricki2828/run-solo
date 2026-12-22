import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/health_app.dart';
import 'package:run_solo/state/session_strain_store.dart';
import 'package:run_solo/theme/theme.dart';
import 'package:run_solo/widgets/strain_chip.dart';

StrainRecord rec({double strain = 11.4, double covered = 0.99}) => StrainRecord(
  strain: strain,
  covered: covered,
  avgHr: 142,
  isFinal: true,
  scoredAt: 1766044000,
);

Widget host(Widget child) => MaterialApp(
  theme: runSoloTheme(),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  group('strainText', () {
    test('plain at 95 % cover and above', () {
      expect(strainText(rec(covered: 0.95)), '11.4');
      expect(strainText(rec(covered: 1.0)), '11.4');
    });
    test('~ under 95 % cover', () {
      expect(strainText(rec(covered: 0.949)), '~11.4');
      expect(strainText(rec(covered: 0.8)), '~11.4');
    });
    test('negative zero reads 0.0', () {
      expect(strainText(rec(strain: -0.0)), '0.0');
    });
    test('one decimal', () {
      expect(strainText(rec(strain: 9)), '9.0');
      expect(strainText(rec(strain: 11.449)), '11.4');
      expect(strainText(rec(strain: 21)), '21.0');
    });
  });

  for (final installed in [true, false]) {
    testWidgets(
      installed
          ? 'a tap opens that run in Health Supreme'
          : 'without Health Supreme the strain is only a number',
      (tester) async {
        final handle = tester.ensureSemantics();
        final links = <Object?>[];
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(HealthApp.channel, (call) async {
          if (call.method == 'openLink') links.add(call.arguments);
          return installed;
        });
        addTearDown(
          () => messenger.setMockMethodCallHandler(HealthApp.channel, null),
        );
        await tester.pumpWidget(
          host(
            OpenRunInHealth(
              runId: 'run-0001-abcd',
              record: rec(),
              child: StrainChip(record: rec()),
            ),
          ),
        );
        await tester.pump();
        expect(
          find.bySemanticsLabel(
            installed ? 'Strain 11.4. Opens Health Supreme' : 'Strain 11.4',
          ),
          findsOneWidget,
        );
        expect(
          tester.getSize(find.byType(OpenRunInHealth)).height,
          greaterThanOrEqualTo(48),
        );
        await tester.tap(find.byType(OpenRunInHealth));
        await tester.pump();
        expect(links, [if (installed) 'healthsupreme://session/run-0001-abcd']);
        handle.dispose();
      },
    );
  }

  group('StrainChip', () {
    testWidgets('shows the value and the label', (tester) async {
      await tester.pumpWidget(host(StrainChip(record: rec())));
      expect(find.text('11.4'), findsOneWidget);
      expect(find.text('strain'), findsOneWidget);
    });

    testWidgets('~ when partly covered, and says so to a screen reader', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(host(StrainChip(record: rec(covered: 0.85))));
      expect(find.text('~11.4'), findsOneWidget);
      expect(find.bySemanticsLabel('Strain about 11.4'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('a full-cover value reads plainly', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(host(StrainChip(record: rec())));
      expect(find.bySemanticsLabel('Strain 11.4'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('absent: nothing at all', (tester) async {
      await tester.pumpWidget(host(const StrainChip(record: null)));
      expect(find.text('strain'), findsNothing);
      expect(tester.getSize(find.byType(StrainChip)), Size.zero);
    });
  });

  group('strainWaiting', () {
    final end = DateTime(2026, 12, 18, 8);
    bool w({
      StrainRecord? record,
      bool installed = true,
      Duration age = const Duration(hours: 2),
    }) => strainWaiting(
      record: record,
      hsInstalled: installed,
      runEnd: end,
      now: end.add(age),
    );

    test('yes: no value, Health installed, ended under 24 h ago', () {
      expect(w(), isTrue);
      expect(w(age: const Duration(hours: 23, minutes: 59)), isTrue);
    });
    test('no once there is a value', () => expect(w(record: rec()), isFalse));
    test('no without Health', () => expect(w(installed: false), isFalse));
    test('no after 24 h', () {
      expect(w(age: const Duration(hours: 24)), isFalse);
      expect(w(age: const Duration(days: 3)), isFalse);
    });
    test('no for a run that ends in the future', () {
      expect(w(age: const Duration(hours: -1)), isFalse);
    });
  });

  group('StrainWaitingNote', () {
    final end = DateTime(2026, 12, 18, 8);
    Widget note({
      bool installed = true,
      Duration age = const Duration(hours: 1),
    }) => host(
      StrainWaitingNote(
        runEnd: end,
        now: end.add(age),
        installed: () async => installed,
      ),
    );

    testWidgets('shown for a fresh run with Health installed', (tester) async {
      await tester.pumpWidget(note());
      await tester.pump();
      expect(find.text('strain: waiting for band'), findsOneWidget);
    });
    testWidgets('hidden without Health', (tester) async {
      await tester.pumpWidget(note(installed: false));
      await tester.pump();
      expect(find.textContaining('waiting'), findsNothing);
    });
    testWidgets('hidden for an old run', (tester) async {
      await tester.pumpWidget(note(age: const Duration(hours: 30)));
      await tester.pump();
      expect(find.textContaining('waiting'), findsNothing);
    });
  });
}
