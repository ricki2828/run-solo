import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/app/services.dart';
import 'package:run_solo/platform/session_strain.dart';
import 'package:run_solo/platform/session_synthesis.dart';
import 'package:run_solo/screens/run_detail_screen.dart';
import 'package:run_solo/theme/hero_colour.dart';
import 'package:run_solo/theme/ledger_tokens.dart';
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

  double ratio(Color a, Color b) {
    final la = a.computeLuminance(), lb = b.computeLuminance();
    final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
    return (hi + 0.05) / (lo + 0.05);
  }

  Iterable<Color> rowColours(WidgetTester tester) => tester
      .widgetList<Text>(
        find.descendant(
          of: find.byKey(const ValueKey('verdict-synthesis')),
          matching: find.byType(Text),
        ),
      )
      .map((t) => t.style!.color!);

  testWidgets(
    'run detail: rows use the header ink on the teal, 4.5:1 or more',
    (tester) async {
      final run = fourByFourFile(n: 1, start: DateTime.utc(2026, 9, 24, 6));
      final services = fakeServices(files: [run]);
      await services.sessionSynthesis.apply(wire(run.id, isFinal: false));
      await pumpApp(tester, services, home: RunDetailScreen(runId: run.id));
      await pumpTimes(tester, 8);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('verdict-synthesis')),
        200,
      );
      final colours = rowColours(tester).toList();
      expect(colours, isNotEmpty);
      for (final c in colours) {
        expect(c, HeroColour.onField);
        expect(ratio(c, HeroColour.teal), greaterThanOrEqualTo(4.5));
      }
    },
  );

  // The verdicts put the lines on a card (4x4) or the page (goal, trail): the theme inks must read on both.
  for (final (name, bg) in [('card', Ledger.card), ('page', Ledger.bg)]) {
    testWidgets('verdict lines on the $name: every ink is 4.5:1 or more', (
      tester,
    ) async {
      final services = fakeServices();
      await services.sessionSynthesis.apply(
        wire('run-0001-abcd', isFinal: false),
      );
      await tester.pumpWidget(
        AppServicesScope(
          services: services,
          child: MaterialApp(
            theme: ledgerTheme(runSoloTheme()),
            home: const Scaffold(
              body: SynthesisVerdictLines(runId: 'run-0001-abcd'),
            ),
          ),
        ),
      );
      await tester.pump();
      final colours = rowColours(tester).toSet();
      expect(colours.length, greaterThan(1));
      for (final c in colours) {
        expect(ratio(c, bg), greaterThanOrEqualTo(4.5), reason: '$c on $bg');
      }
    });
  }
}
