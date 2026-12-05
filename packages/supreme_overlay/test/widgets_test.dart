import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'fixtures.dart';

void main() {
  late Directory dir;
  setUp(() => dir = tempDir());
  tearDown(() => dir.deleteSync(recursive: true));

  Future<OverlayController> pumpOverlay(
    WidgetTester tester, {
    Map<String, Object?>? reply,
    Widget Function(OverlayController c)? body,
  }) async {
    final t = serverLike(() => reply ?? overlayJson());
    final c = makeController(t, dir, store: MemoryOverlayStateStore());
    await tester.runAsync(c.open);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: body == null
                ? Column(
                    children: [
                      CheckinCard(controller: c),
                      WeekStrip(controller: c),
                      HealthAgeTile(controller: c),
                    ],
                  )
                : body(c),
          ),
        ),
      ),
    );
    await tester.pump();
    return c;
  }

  group('check-in card', () {
    testWidgets('asks about yesterday with three rows of chips', (t) async {
      await pumpOverlay(t);
      expect(
        find.byKey(const ValueKey('overlay-checkin-card')),
        findsOneWidget,
      );
      expect(find.text('YESTERDAY · MON 23 NOV'), findsOneWidget);
      for (final k in [
        'food-yes',
        'food-no',
        'sleep-yes',
        'sleep-no',
        'alcohol-none',
        'alcohol-few',
        'alcohol-lot',
      ]) {
        expect(
          find.byKey(ValueKey('overlay-chip-$k')),
          findsOneWidget,
          reason: k,
        );
      }
      expect(find.text('A few'), findsOneWidget);
      expect(find.text('A lot'), findsOneWidget);
      // No Save button anywhere.
      expect(find.textContaining('Save'), findsNothing);
    });

    testWidgets('narrow phone, large text: no word split across lines', (
      t,
    ) async {
      t.view.physicalSize = const Size(360, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      t.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpOverlay(t, body: (c) => CheckinCard(controller: c));
      expect(t.takeException(), isNull);
      final p = t.renderObject<RenderParagraph>(find.text('Alcohol'));
      final boxes = p.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 7),
      );
      expect(boxes.map((b) => b.top).toSet(), hasLength(1));
      // Chips hug their text; they don't stretch to the card.
      final chip = find.byKey(const ValueKey('overlay-chip-alcohol-none'));
      expect(t.getSize(chip).width, lessThan(160));
    });

    testWidgets('a tap saves that row at once and shows it chosen', (t) async {
      final c = await pumpOverlay(t);
      await t.tap(find.byKey(const ValueKey('overlay-chip-sleep-yes')));
      await t.pump();
      expect(c.valueOf(DateTime(2026, 11, 23), HabitRow.sleep), 'yes');
      expect(
        c.hasPending || c.answeredRows(DateTime(2026, 11, 23)) >= 1,
        isTrue,
      );
      // Let the send finish.
      await t.pumpAndSettle();
      await t.pump();
      expect(c.answeredRows(DateTime(2026, 11, 23)), 2);
    });

    testWidgets('tapping the chosen answer clears it', (t) async {
      final c = await pumpOverlay(t);
      await t.tap(find.byKey(const ValueKey('overlay-chip-sleep-no')));
      await t.pump();
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('overlay-chip-sleep-no')));
      await t.pump();
      expect(c.valueOf(DateTime(2026, 11, 23), HabitRow.sleep), isNull);
    });

    testWidgets('collapses when all three rows have an answer', (t) async {
      await pumpOverlay(t);
      await t.tap(find.byKey(const ValueKey('overlay-chip-sleep-yes')));
      await t.pump();
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('overlay-chip-alcohol-few')));
      await t.pump();
      await t.pumpAndSettle();
      await t.pump();
      expect(find.byKey(const ValueKey('overlay-checkin-card')), findsNothing);
      // Three dots for that day in the week strip.
      for (final r in HabitRow.values) {
        expect(
          find.byKey(ValueKey('overlay-habit-2026-11-23-${r.wire}')),
          findsOneWidget,
        );
      }
    });

    testWidgets('a cleared row counts as unanswered: the card stays', (
      t,
    ) async {
      await pumpOverlay(
        t,
        reply: overlayJson(
          habits: [
            h('2026-11-23', 'food', 'yes'),
            h('2026-11-23', 'sleep', 'yes'),
            h('2026-11-23', 'alcohol', null),
          ],
        ),
      );
      expect(
        find.byKey(const ValueKey('overlay-checkin-card')),
        findsOneWidget,
      );
    });

    testWidgets('a day opened from the strip can be edited, then closed', (
      t,
    ) async {
      final c = await pumpOverlay(
        t,
        reply: overlayJson(
          habits: [
            h('2026-11-23', 'food', 'yes'),
            h('2026-11-23', 'sleep', 'yes'),
            h('2026-11-23', 'alcohol', 'none'),
          ],
        ),
      );
      expect(find.byKey(const ValueKey('overlay-checkin-card')), findsNothing);
      await t.tap(find.byKey(const ValueKey('overlay-day-2026-11-23')));
      await t.pump();
      expect(
        find.byKey(const ValueKey('overlay-checkin-card')),
        findsOneWidget,
      );
      expect(c.editingDay, DateTime(2026, 11, 23));
      // All three rows show their stored answers.
      expect(find.text('Yes'), findsNWidgets(2));
      await t.tap(find.byKey(const ValueKey('overlay-checkin-close')));
      await t.pump();
      expect(find.byKey(const ValueKey('overlay-checkin-card')), findsNothing);
      expect(c.editingDay, isNull);
    });

    testWidgets('a day outside the window is not tappable', (t) async {
      final c = await pumpOverlay(t);
      await t.tap(find.byKey(const ValueKey('overlay-day-2026-11-29')));
      await t.pump();
      expect(c.editingDay, isNull);
    });

    testWidgets('shows "Not saved" for a refused row', (t) async {
      final c = await pumpOverlay(t);
      final tr = serverLike(() => overlayJson());
      tr.handler = (r) => r.method == 'POST'
          ? const OverlayReply(422)
          : jsonReply(overlayJson());
      final c2 = makeController(tr, dir, store: MemoryOverlayStateStore());
      await t.runAsync(c2.open);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(body: CheckinCard(controller: c2)),
        ),
      );
      await t.tap(find.byKey(const ValueKey('overlay-chip-food-no')));
      await t.pump();
      await t.pumpAndSettle();
      await t.pump();
      expect(
        find.byKey(const ValueKey('overlay-not-saved-food')),
        findsOneWidget,
      );
      c.dispose();
    });
  });

  group('week strip', () {
    testWidgets('seven days, today ringed, upcoming sessions as words', (
      t,
    ) async {
      await pumpOverlay(t);
      for (var d = 23; d <= 29; d++) {
        expect(find.byKey(ValueKey('overlay-day-2026-11-$d')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('overlay-today-ring')), findsOneWidget);
      // Sizes are readable without a tap; dates are not ISO.
      expect(find.textContaining('4 x 4 intervals, 4 reps'), findsOneWidget);
      expect(find.textContaining('Lower body, 45 min'), findsOneWidget);
      expect(find.textContaining('2026-11'), findsNothing);
      expect(find.text('Today'), findsOneWidget);
    });

    testWidgets('a session already done today is not listed as still to come', (
      t,
    ) async {
      await pumpOverlay(
        t,
        reply: overlayJson(
          week: {
            'monday': '2026-11-23',
            'source': 'default',
            'slots': [
              slot(
                'r20261124',
                '2026-11-24',
                'run',
                'Morning run',
                '8 km',
                'done',
              ),
              slot('d20261126', '2026-11-26', 'run', 'Long run', '14 km'),
            ],
          },
        ),
      );
      expect(find.textContaining('Morning run'), findsNothing);
      expect(find.text('Today'), findsNothing);
      expect(find.textContaining('Long run, 14 km'), findsOneWidget);
    });

    testWidgets('says "As of" while it shows the cache, not after a fetch', (
      t,
    ) async {
      final tr = serverLike(() => overlayJson());
      final store = MemoryOverlayStateStore();
      final c = makeController(tr, dir, store: store);
      await t.runAsync(c.open);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(body: WeekStrip(controller: c)),
        ),
      );
      expect(find.byKey(const ValueKey('overlay-as-of')), findsNothing);
      // A new run of the app starts on the cache; the server is down.
      tr.offline = true;
      final c2 = makeController(tr, dir, store: store);
      await t.runAsync(c2.open);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(body: WeekStrip(controller: c2)),
        ),
      );
      expect(find.byKey(const ValueKey('overlay-as-of')), findsOneWidget);
      expect(find.text('As of Tue 24 Nov'), findsOneWidget);
    });

    testWidgets('nothing at all when the server said 404', (t) async {
      final tr = serverLike(() => overlayJson());
      final c = makeController(tr, dir, store: MemoryOverlayStateStore());
      await t.runAsync(c.open);
      tr.handler = (r) => const OverlayReply(404);
      await t.runAsync(c.refresh);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                CheckinCard(controller: c),
                WeekStrip(controller: c),
                HealthAgeTile(controller: c),
              ],
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('overlay-week-strip')), findsNothing);
      expect(find.byKey(const ValueKey('overlay-checkin-card')), findsNothing);
      expect(
        find.byKey(const ValueKey('overlay-health-age-tile')),
        findsNothing,
      );
    });
  });

  group('Health Age tile', () {
    testWidgets(
      'a number leads with the 28-day change, then the number and band',
      (t) async {
        await pumpOverlay(t, reply: overlayJson(healthAge: healthAgeJson()));
        expect(find.text('−0.6 y'), findsOneWidget);
        expect(find.text('younger than 28 days ago'), findsOneWidget);
        expect(find.text('41.2'), findsOneWidget);
        expect(find.text('±3 y'), findsOneWidget);
        expect(find.text('you are 44'), findsOneWidget);
        // The change sits above the number.
        expect(
          t
              .getTopLeft(
                find.byKey(const ValueKey('overlay-health-age-change')),
              )
              .dy,
          lessThan(
            t
                .getTopLeft(
                  find.byKey(const ValueKey('overlay-health-age-value')),
                )
                .dy,
          ),
        );
      },
    );

    testWidgets('no age or sex on the server: the offset only', (t) async {
      await pumpOverlay(
        t,
        reply: overlayJson(healthAge: healthAgeJson(value: null)),
      );
      expect(
        find.byKey(const ValueKey('overlay-health-age-value')),
        findsNothing,
      );
      expect(find.text('−2.8 y'), findsOneWidget);
      expect(find.text('vs your age'), findsOneWidget);
    });

    testWidgets(
      'no change yet: leads with the number and says when the change comes',
      (t) async {
        await pumpOverlay(
          t,
          reply: overlayJson(healthAge: healthAgeJson(change: null)),
        );
        expect(
          find.byKey(const ValueKey('overlay-health-age-change')),
          findsNothing,
        );
        expect(
          find.text('28-day change shows after four weeks'),
          findsOneWidget,
        );
      },
    );

    testWidgets('no number yet: says what is missing in plain words', (
      t,
    ) async {
      await pumpOverlay(
        t,
        reply: overlayJson(why: const ['need_vo2', 'need_answers', 'need_run']),
      );
      expect(
        find.byKey(const ValueKey('overlay-health-age-missing')),
        findsOneWidget,
      );
      expect(find.textContaining('fitness (VO2) estimate'), findsOneWidget);
      expect(find.textContaining('4 of the last 7 days'), findsOneWidget);
      expect(find.textContaining('A run in the last 28 days'), findsOneWidget);
      expect(find.textContaining('need_'), findsNothing);
    });

    testWidgets('need_profile says where birth year and sex come from', (
      t,
    ) async {
      await pumpOverlay(t, reply: overlayJson(why: const ['need_profile']));
      expect(find.textContaining('Your birth year and sex'), findsOneWidget);
      expect(find.textContaining('need_'), findsNothing);
    });

    testWidgets('"Why this number" lists each factor with years and a tag', (
      t,
    ) async {
      await pumpOverlay(t, reply: overlayJson(healthAge: healthAgeJson()));
      await t.ensureVisible(find.byKey(const ValueKey('overlay-why-button')));
      await t.tap(find.byKey(const ValueKey('overlay-why-button')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('overlay-why-sheet')), findsOneWidget);
      expect(find.text('Fitness (VO2)'), findsOneWidget);
      expect(find.text('−2.1 y'), findsOneWidget);
      expect(find.text('Estimated'), findsOneWidget);
      expect(find.text('Missing'), findsOneWidget);
      expect(find.text('not counted'), findsOneWidget);
      expect(
        find.text('A wellness estimate. Not a medical device.'),
        findsWidgets,
      );
      expect(find.textContaining('vo2'), findsNothing);
    });

    for (final (key, label) in const [
      ('rhr', 'Resting HR'),
      ('hrv', 'HRV'),
      ('sleep_dur', 'Sleep'),
      ('sleep_reg', 'Sleep timing'),
      ('steps', 'Steps'),
      ('strength', 'Strength'),
    ]) {
      testWidgets('"Why this number" names the $key factor', (t) async {
        final health = healthAgeJson()
          ..['factors'] = [
            {'key': key, 'years': -0.4, 'status': 'ok'},
          ];
        await pumpOverlay(t, reply: overlayJson(healthAge: health));
        await t.ensureVisible(find.byKey(const ValueKey('overlay-why-button')));
        await t.tap(find.byKey(const ValueKey('overlay-why-button')));
        await t.pumpAndSettle();
        expect(find.text(label), findsOneWidget);
        expect(find.text('Other'), findsNothing);
      });
    }
  });
}
