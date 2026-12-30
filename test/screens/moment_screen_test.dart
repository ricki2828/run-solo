import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/screens/moment_screen.dart';
import 'package:run_solo/state/progress_snapshot.dart';
import 'package:run_solo/theme/lanes.dart';
import 'package:run_solo/theme/theme.dart';
import 'package:supreme_kit/supreme_kit.dart';

import '../helpers.dart';

const _moment = Moment(
  id: 'first-5k',
  kind: MomentKind.first,
  eyebrow: 'Your first',
  big: '5K',
  detail: '28:12 on Sunday.',
);

void main() {
  momentLegibilityTests();
  testWidgets('moment shows its figure; Nice closes, Share is offered', (
    tester,
  ) async {
    var shared = 0;
    await pumpApp(
      tester,
      fakeServices(),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    MomentScreen(moment: _moment, onShare: () => shared++),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settleAnimations(tester);
    await tester.pump(const Duration(milliseconds: 1600));
    expect(find.byKey(const ValueKey('moment-big')), findsOneWidget);
    expect(find.text('5K'), findsOneWidget);
    expect(find.text('Nice'), findsOneWidget);
    // Dismiss is as tall as Share (ui review #19).
    final nice = tester.getSize(find.byKey(const ValueKey('moment-nice')));
    final share = tester.getSize(find.byKey(const ValueKey('moment-share')));
    expect(nice.height, share.height);
    expect(nice.height, greaterThanOrEqualTo(56));
    await tester.tap(find.byKey(const ValueKey('moment-share')));
    expect(shared, 1);
    await tester.tap(find.byKey(const ValueKey('moment-nice')));
    await settleAnimations(tester);
    expect(find.byKey(const ValueKey('moment-big')), findsNothing);
  });

  testWidgets('a best over a known time: the old figure clicks to the new', (
    tester,
  ) async {
    var shared = 0;
    await pumpApp(
      tester,
      fakeServices(),
      home: MomentScreen(
        moment: const Moment(
          id: 'pb-5k',
          kind: MomentKind.pb,
          eyebrow: 'NEW PB',
          big: '5K',
          detail: 'Your fastest 5K yet, 26:30.',
          best: BestFigures(
            previous: '27:30',
            value: '26:30',
            was: 'was 27:30 on Thu 1 Oct',
          ),
        ),
        onShare: () => shared++,
      ),
    );
    await tester.pump();
    expect(find.byType(BestMoment), findsOneWidget);
    expect(find.text('27:30'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1000));
    await tester.pump(const Duration(milliseconds: 1000));
    expect(find.text('26:30'), findsOneWidget);
    expect(find.text('27:30'), findsNothing);
    expect(find.text('was 27:30 on Thu 1 Oct'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('moment-share')));
    expect(shared, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the weekly story route opens the recap; with no runs on the '
      'phone it says so and closes', (tester) async {
    final story = ProgressSnapshot.sample('month3').story!;
    await pumpApp(
      tester,
      fakeServices(),
      pushRoute: Routes.weeklyStory,
      pushArguments: story,
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('weekly-recap')), findsOneWidget);
    expect(find.byKey(const ValueKey('recap-empty')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('recap-close')));
    await settleAnimations(tester);
    expect(find.byKey(const ValueKey('weekly-recap')), findsNothing);
  });
}

void momentLegibilityTests() {
  test('count-up keeps digit width and ends on the figure', () {
    expect(countUpFigure('26:41', 0), '00:00');
    expect(countUpFigure('26:41', 0.5), '13:20');
    expect(countUpFigure('LEVEL 14', 0.5), 'LEVEL 07');
    expect(countUpFigure('26:41', 1), '26:41');
  });

  test('every moment kind has 4.5:1 ink and the PB is cyan', () {
    for (final tokens in [RunSoloTokens.dark, RunSoloTokens.light]) {
      for (final k in MomentKind.values) {
        final m = Moment(id: 'x', kind: k, eyebrow: 'e', big: '1', detail: 'd');
        final fill = momentColour(tokens, m);
        expect(
          contrastRatio(readableOn(fill), fill),
          greaterThanOrEqualTo(4.5),
        );
      }
      const pb = Moment(
        id: 'p',
        kind: MomentKind.pb,
        eyebrow: 'e',
        big: '1',
        detail: 'd',
        lane: engine.IdentityLane.speed,
      );
      expect(momentColour(tokens, pb), tokens.accentArc);
    }
  });
}
