import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/services.dart';
import 'package:run_solo/platform/session_synthesis.dart';
import 'package:run_solo/state/session_synthesis_store.dart';
import 'package:run_solo/theme/theme.dart';
import 'package:run_solo/widgets/strain_chip.dart';
import 'package:run_solo/widgets/synthesis_lines.dart';

import '../helpers.dart';

/// The store prunes on the real clock here (fakeServices does not inject one),
/// so these stamps are relative to now, not the fixture's.
final int nowS = DateTime.now().millisecondsSinceEpoch ~/ 1000;

SynthesisRecord rec({
  bool isFinal = true,
  int? avgHr,
  int? maxHr,
  List<int>? zoneS,
  int? hrr,
  int? eta,
  double covered = 0.99,
}) => SynthesisRecord(
  strain: 11.4,
  covered: covered,
  avgHr: avgHr,
  maxHr: maxHr,
  zoneS: zoneS,
  hrr60Bpm: hrr,
  recoveryEtaH: eta,
  isFinal: isFinal,
  scoredAt: nowS - 100,
);

SessionSynthesis wire(SynthesisRecord r) => SessionSynthesis(
  id: 'run-0001-abcd',
  startTs: nowS - 4000,
  endTs: nowS - 400,
  strain: r.strain,
  covered: r.covered,
  avgHr: r.avgHr,
  maxHr: r.maxHr,
  zoneS: r.zoneS,
  hrr60Bpm: r.hrr60Bpm,
  recoveryEtaH: r.recoveryEtaH,
  isFinal: r.isFinal,
  scoredAt: r.scoredAt,
  sentAt: r.scoredAt + 1,
);

void main() {
  group('synthesisRows', () {
    test('final and full: every figure, none settling', () {
      final rows = synthesisRows(
        rec(
          avgHr: 142,
          maxHr: 171,
          zoneS: [120, 900, 1800, 700, 80],
          hrr: 28,
          eta: 18,
        ),
      );
      expect(rows.map((r) => r.key), ['hr', 'zones', 'hrr', 'eta']);
      expect(rows.any((r) => r.settling), isFalse);
      expect(rows[0].value, 'avg 142 · max 171');
      expect(rows[1].value, 'Z1 2 · Z2 15 · Z3 30 · Z4 12 · Z5 1');
      expect(rows[2].value, '28 bpm');
      expect(rows[3].value, 'about 18 h');
    });

    test('partial: absent figures are settling, present ones shown', () {
      final rows = synthesisRows(rec(isFinal: false, avgHr: 142));
      expect(rows.map((r) => r.key), ['hr', 'zones', 'hrr', 'eta']);
      expect(rows[0].settling, isFalse);
      expect(rows[0].value, 'avg 142');
      expect(
        rows.skip(1).every((r) => r.settling && r.value == kSettling),
        isTrue,
      );
    });

    test('final with absent figures: omitted, never 0', () {
      final rows = synthesisRows(rec(avgHr: 142));
      expect(rows.map((r) => r.key), ['hr']);
      expect(synthesisRows(rec()), isEmpty);
    });

    test('a zero reading is shown as 0, an absent one is not', () {
      final rows = synthesisRows(rec(hrr: 0, eta: 0));
      expect(rows.map((r) => r.value), ['0 bpm', 'about 0 h']);
    });
  });

  group('SynthesisVerdictLines', () {
    Future<AppServices> pump(WidgetTester tester, SynthesisRecord? r) async {
      final services = fakeServices();
      if (r != null) await services.sessionSynthesis.apply(wire(r));
      await tester.pumpWidget(
        AppServicesScope(
          services: services,
          child: MaterialApp(
            theme: runSoloTheme(),
            home: const Scaffold(
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  StrainVerdictLine(runId: 'run-0001-abcd'),
                  SynthesisVerdictLines(runId: 'run-0001-abcd'),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return services;
    }

    testWidgets('partial: strain chip plus calm settling rows', (tester) async {
      await pump(tester, rec(isFinal: false, covered: 0.86));
      expect(find.byKey(const ValueKey('verdict-strain')), findsOneWidget);
      expect(find.text('~11.4'), findsOneWidget);
      expect(find.text(kSettling), findsNWidgets(4));
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('final: figures shown, nothing settling', (tester) async {
      await pump(
        tester,
        rec(avgHr: 142, maxHr: 171, zoneS: [120, 900, 1800, 700, 80], hrr: 28),
      );
      expect(find.text('11.4'), findsOneWidget);
      expect(find.text('avg 142 · max 171'), findsOneWidget);
      expect(find.text('28 bpm'), findsOneWidget);
      expect(find.text(kSettling), findsNothing);
      expect(find.text('back to baseline'), findsNothing);
    });

    testWidgets('final with strain only: the chip and no extra rows', (
      tester,
    ) async {
      await pump(tester, rec());
      expect(find.text('11.4'), findsOneWidget);
      expect(find.byKey(const ValueKey('verdict-synthesis')), findsNothing);
    });

    testWidgets('nothing received: nothing at all', (tester) async {
      await pump(tester, null);
      expect(find.byKey(const ValueKey('verdict-synthesis')), findsNothing);
      expect(find.byKey(const ValueKey('verdict-strain')), findsNothing);
    });

    testWidgets('a final landing later replaces the placeholders', (
      tester,
    ) async {
      final services = await pump(tester, rec(isFinal: false));
      expect(find.text(kSettling), findsNWidgets(4));
      await services.sessionSynthesis.apply(wire(rec(avgHr: 140, hrr: 30)));
      await tester.pump();
      expect(find.text(kSettling), findsNothing);
      expect(find.text('avg 140'), findsOneWidget);
    });
  });
}
