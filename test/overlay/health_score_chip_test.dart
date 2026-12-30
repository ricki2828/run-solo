import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/health_app.dart';
import 'package:run_solo/platform/hs_brief.dart';
import 'package:run_solo/widgets/home_b/home_b.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import '../helpers.dart';
import 'overlay_support.dart';

/// The Health score chip: today's score (by the phone's date) or a dash, never
/// an older one; nothing at all without Health, the overlay or the field.
/// The test clock is Thu 24 Sep 2026.
void main() {
  late OverlayRig rig;
  late List<String> calls;
  var installed = true;

  setUp(() {
    calls = [];
    installed = true;
  });
  tearDown(() async => rig.dispose());

  Map<String, Object?> progress({
    String day = '2026-09-24',
    int? score = 73,
    int? delta,
  }) => {
    'day': day,
    'score': score,
    'parts': 3,
    'of': 3,
    'computed_at': '${day}T09:55:00Z',
    'delta': delta,
  };

  Future<void> pump(
    WidgetTester tester,
    Map<String, Object?> Function() reply,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      HealthApp.channel,
      (MethodCall call) async {
        calls.add(call.method);
        return call.method == 'installed' ? installed : null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        HealthApp.channel,
        null,
      ),
    );
    await tester.runAsync(() async {
      rig = await overlayRig(
        server: FakeOverlayServer(reply: reply),
        switchedOn: true,
        memoryStore: true,
      );
    });
    await pumpApp(
      tester,
      fakeServices(companion: rig.companion, overlay: rig.host),
      home: Scaffold(
        body: HealthScoreChip(host: rig.host, now: now),
      ),
    );
    await pumpTimes(tester, 4);
  }

  Map<String, Object?> with_(Map<String, Object?>? p) => {
    ...overlayReply(),
    'progress': p,
  };

  final chip = find.byKey(const ValueKey('health-score-chip'));
  final dash = find.byKey(const ValueKey('health-score-dash'));
  final delta = find.byKey(const ValueKey('health-score-delta'));

  testWidgets("today's score, with the week's change", (tester) async {
    await pump(tester, () => with_(progress(delta: 12)));
    expect(chip, findsOneWidget);
    expect(find.text('73'), findsOneWidget);
    expect(find.text('+12 vs last week'), findsOneWidget);
    expect(dash, findsNothing);
  });

  testWidgets('no change sent, no change shown', (tester) async {
    await pump(tester, () => with_(progress()));
    expect(find.text('73'), findsOneWidget);
    expect(delta, findsNothing);
  });

  testWidgets('a fall reads with a minus sign', (tester) async {
    await pump(tester, () => with_(progress(delta: -4)));
    expect(find.text('−4 vs last week'), findsOneWidget);
  });

  testWidgets("yesterday's cached reply is a dash, by the phone's date", (
    tester,
  ) async {
    // The reply agrees with itself (its today is its progress day), but the
    // phone has moved on.
    await pump(
      tester,
      () => {
        ...with_(progress(day: '2026-09-23', delta: 5)),
        'today': '2026-09-23',
      },
    );
    expect(chip, findsOneWidget);
    expect(dash, findsOneWidget);
    expect(find.text('73'), findsNothing);
    expect(delta, findsNothing);
  });

  testWidgets('too little data today is a dash', (tester) async {
    await pump(tester, () => with_(progress(score: null)));
    expect(dash, findsOneWidget);
    expect(find.text('null'), findsNothing);
  });

  testWidgets('nothing sent today is a dash', (tester) async {
    await pump(tester, () => with_(null));
    expect(chip, findsOneWidget);
    expect(dash, findsOneWidget);
  });

  testWidgets('a server without the field: no chip', (tester) async {
    await pump(tester, overlayReply);
    expect(chip, findsNothing);
  });

  testWidgets('Health Supreme not installed: no chip', (tester) async {
    installed = false;
    await pump(tester, () => with_(progress()));
    expect(chip, findsNothing);
  });

  testWidgets('404 hides the chip', (tester) async {
    await pump(tester, () => with_(progress()));
    expect(chip, findsOneWidget);
    rig.server.overlayStatus = 404;
    await tester.runAsync(rig.host.overlay.refresh);
    await pumpTimes(tester, 2);
    expect(chip, findsNothing);
  });

  testWidgets('a tap opens Health', (tester) async {
    await pump(tester, () => with_(progress()));
    expect(calls, isNot(contains('open')));
    await tester.tap(chip);
    await tester.pump();
    expect(calls, contains('open'));
  });

  group("from Health on this phone", () {
    HsBrief local({String? day = '2026-09-24', int? score = 71, int? delta}) =>
        HsBrief(
          asOf: now().millisecondsSinceEpoch ~/ 1000,
          deriveVersion: 142,
          scoreDay: day,
          score: score,
          scoreDelta: delta,
        );

    Future<void> pumpLocal(WidgetTester tester, HsBrief? brief) async {
      await pump(tester, () => with_(progress(score: 60, delta: 1)));
      await pumpApp(
        tester,
        fakeServices(companion: rig.companion, overlay: rig.host),
        home: Scaffold(
          body: HealthScoreChip(host: rig.host, now: now, brief: brief),
        ),
      );
      await pumpTimes(tester, 4);
    }

    testWidgets('wins over the server copy', (tester) async {
      await pumpLocal(tester, local(delta: 3));
      expect(find.text('71'), findsOneWidget);
      expect(find.text('+3 vs last week'), findsOneWidget);
      expect(find.text('60'), findsNothing);
    });

    testWidgets("none today is a dash, not the server's number", (
      tester,
    ) async {
      await pumpLocal(tester, local(score: null));
      expect(dash, findsOneWidget);
      expect(find.text('60'), findsNothing);
    });

    testWidgets("yesterday's gives way to the server's today", (tester) async {
      await pumpLocal(tester, local(day: '2026-09-23'));
      expect(find.text('60'), findsOneWidget);
      expect(find.text('71'), findsNothing);
    });

    testWidgets(
      "a stale local brief (>18h) is ignored and falls back to server",
      (tester) async {
        final stale = HsBrief(
          asOf:
              now().millisecondsSinceEpoch ~/ 1000 - kHsBriefStaleSeconds - 60,
          deriveVersion: 142,
          scoreDay: '2026-09-24',
          score: 71,
          scoreDelta: 3,
        );
        await pumpLocal(tester, stale);
        expect(find.text('60'), findsOneWidget);
        expect(find.text('71'), findsNothing);
      },
    );

    testWidgets('works with no server at all', (tester) async {
      await pump(tester, () => with_(progress()));
      Future<void> alone(HsBrief? brief) async {
        await pumpApp(
          tester,
          fakeServices(),
          home: Scaffold(
            body: HealthScoreChip(host: null, now: now, brief: brief),
          ),
        );
        await pumpTimes(tester, 4);
      }

      await alone(local());
      expect(find.text('71'), findsOneWidget);
      await alone(local(day: '2026-09-23'));
      expect(dash, findsOneWidget);
      expect(find.text('71'), findsNothing);
      await alone(local(day: null, score: null));
      expect(chip, findsNothing);
      await alone(null);
      expect(chip, findsNothing);
    });
  });

  testWidgets("the server's own reply shape parses", (tester) async {
    final fixture = jsonDecode(
      File('companion-server/tests/fixtures/overlay_progress_reply.json')
          .readAsStringSync(),
    ) as Map<String, Object?>;
    final s = OverlaySnapshot.parse(fixture)!;
    expect(s.hasProgress, isTrue);
    expect(dayKey(s.progress!.day), '2026-11-24');
    expect((s.progress!.score, s.progress!.delta), (73, 12));
    // Keeps the tearDown's rig defined.
    await tester.runAsync(() async {
      rig = await overlayRig(memoryStore: true);
    });
  });
}
