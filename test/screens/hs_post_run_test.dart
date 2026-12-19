import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/app/services.dart';
import 'package:run_solo/platform/session_strain.dart';
import 'package:run_solo/platform/session_synthesis.dart';
import 'package:run_solo/screens/run_detail_screen.dart';
import 'package:run_solo/theme/theme.dart';
import 'package:run_solo/widgets/synthesis_lines.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// Health Supreme's merged record shows wherever its strain shows: the 4x4 verdict and the run detail (and, through the
/// same widget, the goal and trail results).
void main() {
  final nowS = DateTime.now().millisecondsSinceEpoch ~/ 1000;

  SessionSynthesis wire(
    String id, {
    bool isFinal = true,
    double strain = 11.4,
    int? avgHr = 142,
    int scoredAt = 0,
  }) => SessionSynthesis(
    id: id,
    startTs: nowS - 4000,
    endTs: nowS - 400,
    strain: strain,
    covered: 0.99,
    avgHr: avgHr,
    maxHr: null,
    zoneS: null,
    hrr60Bpm: null,
    recoveryEtaH: null,
    isFinal: isFinal,
    scoredAt: scoredAt == 0 ? nowS - 100 : scoredAt,
    sentAt: nowS - 99,
  );

  testWidgets('the run detail shows the post-run lines', (tester) async {
    final run = fourByFourFile(n: 1, start: DateTime.utc(2026, 9, 24, 6));
    final services = fakeServices(files: [run]);
    await services.sessionSynthesis.apply(wire(run.id, isFinal: false));
    await pumpApp(tester, services, home: RunDetailScreen(runId: run.id));
    await pumpTimes(tester, 8);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('verdict-synthesis')),
      200,
    );
    expect(find.text('avg 142'), findsOneWidget);
    expect(find.text(kSettling), findsWidgets);
  });

  testWidgets('the 4x4 verdict shows them too', (tester) async {
    final run = fourByFourFile(n: 1, start: DateTime.utc(2026, 9, 24, 6));
    final services = fakeServices(files: [run]);
    await services.sessionSynthesis.apply(wire(run.id));
    await pumpApp(
      tester,
      services,
      pushRoute: Routes.verdict,
      pushArguments: run.id,
    );
    await pumpTimes(tester, 6);
    await tester.pump(const Duration(milliseconds: 2000));
    expect(find.byKey(const ValueKey('verdict-synthesis')), findsOneWidget);
  });

  testWidgets('a final synthesis strain is not downgraded by a later partial', (
    tester,
  ) async {
    final run = fourByFourFile(n: 1, start: DateTime.utc(2026, 9, 24, 6));
    final services = fakeServices(files: [run]);
    await services.sessionSynthesis.apply(wire(run.id, strain: 11.4));
    await services.sessionStrain.apply(
      SessionStrain(
        app: 'run',
        id: run.id,
        startTs: nowS - 4000,
        endTs: nowS - 400,
        strain: 9.0,
        covered: 0.85,
        avgHr: null,
        isFinal: false,
        scoredAt: nowS - 50,
        sentAt: nowS - 49,
      ),
    );
    expect(services.sessionStrain.of(run.id)!.strain, 11.4);
    expect(services.sessionStrain.of(run.id)!.isFinal, isTrue);
  });

  testWidgets('rows stay on screen at a 2.0 text scale', (tester) async {
    final services = fakeServices();
    await services.sessionSynthesis.apply(
      wire('run-0001-abcd', isFinal: false),
    );
    await tester.pumpWidget(
      AppServicesScope(
        services: services,
        child: MaterialApp(
          theme: runSoloTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2.0)),
            child: child!,
          ),
          home: const Scaffold(
            body: SizedBox(
              width: 288,
              child: SynthesisVerdictLines(runId: 'run-0001-abcd'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('synthesis-zones')), findsOneWidget);
  });
}
