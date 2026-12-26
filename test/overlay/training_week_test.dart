import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/screens/home_screen.dart';
import 'package:run_solo/screens/progress_screen.dart';
import 'package:run_solo/state/companion.dart';
import 'package:run_solo/state/progress_snapshot.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/state/training_week.dart';
import 'package:run_solo/widgets/home_b/coach_week_card.dart';

import '../helpers.dart';
import 'coach_week_test.dart' show coachWeek, kWhy, movedDay;
import 'overlay_support.dart';

Finder _key(String k) => find.byKey(ValueKey(k));

/// The whole week, every sport: the model, the host's in-memory read, and Home
/// with it and without it. Today is Thursday 24 September 2026.
void main() {
  group('the model', () {
    test('sums by sport, most strain first', () {
      final w = TrainingWeek.fromJson(trainingReply())!;
      expect((w.doneCount, w.plannedCount, w.doneMinutes), (3, 3, 166));
      expect(w.doneStrain, closeTo(19.8, 1e-9));
      expect(w.plannedStrain, closeTo(19.1, 1e-9));
      expect([for (final s in w.split) s.kind], ['run', 'hockey', 'gym']);
      expect(w.split.first.done, closeTo(4, 1e-9));
      expect(w.on(DateTime(2026, 9, 23)).single.kind, 'hockey');
      expect(w.usual, isNull);
    });

    test('a strain nobody knows is not a zero', () {
      final w = TrainingWeek.fromJson(
        trainingReply(
          sessions: [sportDay('2026-09-26', 'hockey', done: false)],
        ),
      )!;
      expect(w.sessions.single.strain, isNull);
      expect(w.plannedUnknown, isTrue);
    });

    test('nonsense is no week, or a week without that session', () {
      for (final j in [
        null,
        3,
        <String, Object?>{},
        {'v': 2, 'monday': '2026-09-21', 'sessions': <Object?>[]},
        {'v': 1, 'monday': 'x', 'sessions': <Object?>[]},
        {'v': 1, 'monday': '2026-09-21'},
      ]) {
        expect(TrainingWeek.fromJson(j), isNull, reason: '$j');
      }
      final w = TrainingWeek.fromJson({
        'v': 1,
        'monday': '2026-09-21',
        'sessions': [
          4,
          {'date': '2026-09-40', 'kind': 'run', 'state': 'done'},
          {'date': '2026-09-21', 'kind': '', 'state': 'done'},
          {'date': '2026-09-21', 'kind': 'run', 'state': 'skipped'},
          {
            'date': '2026-09-21',
            'kind': 'run',
            'state': 'done',
            'strain': -1,
            'minutes': 'x',
          },
        ],
        'usual': 0,
      })!;
      expect(w.sessions, hasLength(1));
      expect(w.sessions.single.strain, isNull);
      expect(w.usual, isNull);
    });
  });

  group('the host', () {
    Future<OverlayRig> rigWith(
      Map<String, Object?>? training, {
      bool memory = true,
    }) async {
      final rig = await overlayRig(
        server: FakeOverlayServer()..training = training,
        switchedOn: true,
        memoryStore: memory,
      );
      addTearDown(rig.dispose);
      await rig.host.onHome(force: true);
      return rig;
    }

    test('read with Home, gone with the switch', () async {
      final rig = await rigWith(trainingReply());
      expect(rig.host.trainingWeek!.sessions, hasLength(6));
      expect(await rig.host.setOn(false), isTrue);
      expect(rig.host.trainingWeek, isNull);
    });

    test('an older server has none; a fault keeps what is there', () async {
      final none = await rigWith(null);
      expect(none.host.trainingWeek, isNull);
      final rig = await rigWith(trainingReply());
      rig.http.offline = true;
      await rig.host.onHome(force: true);
      expect(rig.host.trainingWeek, isNotNull);
      rig.http.offline = false;
      rig.server.training = null;
      await rig.host.onHome(force: true);
      expect(rig.host.trainingWeek, isNull);
    });

    test('a failed read says how old the week is, a good one not', () async {
      final rig = await rigWith(trainingReply());
      expect(rig.host.trainingWeekAsOf, isNull);
      rig.http.offline = true;
      await rig.host.onHome(force: true);
      expect(rig.host.trainingWeekAsOf, isNotNull);
      rig.http.offline = false;
      await rig.host.onHome(force: true);
      expect(rig.host.trainingWeekAsOf, isNull);
    });

    test('last week is not this week', () async {
      final rig = await rigWith(trainingReply(monday: '2026-09-14'));
      expect(rig.host.trainingWeek, isNull);
    });

    test('his other sports never reach the disk', () async {
      final rig = await rigWith(
        trainingReply(sessions: [sportDay('2026-09-22', 'padel', strain: 5)]),
        memory: false,
      );
      expect(rig.host.trainingWeek!.sessions.single.kind, 'padel');
      final files = rig.dir.listSync(recursive: true).whereType<File>();
      expect(files, isNotEmpty);
      for (final f in files) {
        expect(f.readAsStringSync(), isNot(contains('padel')));
      }
    });
  });

  group('the card', () {
    Future<void> pump(
      WidgetTester tester, {
      List<Map<String, Object?>> sessions = const [],
      CoachNext? next,
      bool ranHere = false,
      DateTime? asOf,
    }) => pumpApp(
      tester,
      fakeServices(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: CoachWeekBlock(
            week: TrainingWeek.fromJson(trainingReply(sessions: sessions))!,
            now: DateTime(2026, 9, 24, 9),
            next: next,
            onDetails: () {},
            ranHere: (_) => ranHere,
            asOf: asOf,
          ),
        ),
      ),
    );

    testWidgets('a run only this phone has is said, once', (tester) async {
      await pump(tester, ranHere: true);
      expect(_key('coach-week-unsent'), findsOneWidget);
      expect(find.text('No run planned.'), findsNothing);
      await pump(
        tester,
        ranHere: true,
        sessions: [sportDay('2026-09-24', 'run', strain: 4, minutes: 30)],
      );
      expect(_key('coach-week-unsent'), findsNothing);
    });

    testWidgets('an old week says since when', (tester) async {
      await pump(tester);
      expect(_key('coach-week-as-of'), findsNothing);
      await pump(tester, asOf: DateTime(2026, 9, 23, 18, 5));
      expect(find.text('As of Wed 23 Sep, 18:05'), findsOneWidget);
    });

    testWidgets('a next run the week does not have is not named', (
      tester,
    ) async {
      final next = CoachNext(
        session: CoachSession(
          type: 'easy',
          date: DateTime(2026, 9, 26),
          distanceM: 5000,
        ),
      );
      await pump(tester, next: next);
      expect(
        find.textContaining('Sat 26 Sep', findRichText: true),
        findsNothing,
      );
      await pump(
        tester,
        next: next,
        sessions: [sportDay('2026-09-26', 'run', done: false)],
      );
      expect(
        find.textContaining('Sat 26 Sep', findRichText: true),
        findsOneWidget,
      );
    });
  });

  testWidgets("a run of the app's own plan keeps the plan's name", (
    tester,
  ) async {
    Future<void> pump({required bool ownPlan}) => pumpApp(
      tester,
      fakeServices(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: CoachWeekBlock(
            week: TrainingWeek.fromJson(
              trainingReply(
                sessions: [sportDay('2026-09-24', 'run', done: false)],
              ),
            )!,
            now: DateTime(2026, 9, 24, 9),
            next: CoachNext(
              session: CoachSession(
                type: 'quality',
                name: 'Tempo',
                date: DateTime(2026, 9, 24),
                derived: true,
              ),
            ),
            ownPlan: ownPlan,
            runTitle: (_) => 'Plan long run',
            onDetails: () {},
          ),
        ),
      ),
    );

    await pump(ownPlan: false);
    expect(find.textContaining('Tempo', findRichText: true), findsWidgets);
    await pump(ownPlan: true);
    expect(find.textContaining('Tempo', findRichText: true), findsNothing);
    expect(
      find.textContaining('Plan long run', findRichText: true),
      findsWidgets,
    );
  });

  group('Home', () {
    late OverlayRig rig;

    Future<void> pumpHome(
      WidgetTester tester, {
      Map<String, Object?>? training,
      bool moved = false,
      bool derivedNext = false,
    }) async {
      await tester.runAsync(() async {
        rig = await overlayRig(
          server: FakeOverlayServer(
            reply: () => {
              ...overlayReply(),
              if (moved) 'coach_week': coachWeek([movedDay]),
            },
            derivedNext: derivedNext,
          )..training = training,
          switchedOn: true,
          memoryStore: true,
        );
        await rig.host.onHome(force: true);
      });
      addTearDown(rig.dispose);
      await pumpApp(
        tester,
        fakeServices(
          companion: rig.companion,
          overlay: rig.host,
          settings: const AppSettings(
            onboardingDone: true,
            profileSex: ProfileSex.male,
            birthYear: 1982,
          ),
        ),
        home: HomeScreen(now: now, snapshot: ProgressSnapshot.sample('week2')),
      );
      await useTallPhoneView(tester);
      await pumpTimes(tester, 10);
      expect(tester.takeException(), isNull);
    }

    Future<void> openDetails(WidgetTester tester) async {
      await tester.ensureVisible(_key('coach-week-details'));
      await pumpTimes(tester, 2);
      await tester.tap(_key('coach-week-details'));
      await settleAnimations(tester);
      expect(_key('coach-week-sheet'), findsOneWidget);
    }

    testWidgets('without the week every old card stands there', (tester) async {
      await pumpHome(tester);
      expect(_key('coach-week'), findsNothing);
      for (final k in [
        'overlay-week-strip',
        'home-coach-card',
        'pack-hero',
        'home-week',
      ]) {
        expect(_key(k), findsOneWidget, reason: k);
      }
      expect(find.text('Build a plan ›'), findsOneWidget);
    });

    testWidgets('with it the week takes their place', (tester) async {
      await pumpHome(tester, training: trainingReply());
      expect(_key('coach-week'), findsOneWidget);
      for (final k in [
        'overlay-week-strip',
        'home-coach-card',
        'pack-hero',
        'home-week',
      ]) {
        expect(_key(k), findsNothing, reason: k);
      }
      expect(find.text('Build a plan ›'), findsNothing);
      expect(find.text('19.8'), findsOneWidget);
      expect(find.text('3 done · 3 planned · 2h 46m'), findsOneWidget);
      expect(
        find.text('Your usual week shows after 3 full weeks. 1 so far.'),
        findsOneWidget,
      );
      // Not one word that says load: that is another figure in this app.
      expect(
        find.descendant(
          of: _key('coach-week'),
          matching: find.textContaining(RegExp('load', caseSensitive: false)),
        ),
        findsNothing,
      );
    });

    testWidgets('a tapped day shows its session; an open day its check-in', (
      tester,
    ) async {
      await pumpHome(tester, training: trainingReply());
      expect(find.text('Today, Thu 24 Sep'), findsOneWidget);
      expect(find.text('Easy run, planned'), findsOneWidget);
      expect(_key('coach-week-edit'), findsNothing);
      await tester.ensureVisible(_key('coach-week-day-3'));
      await tester.tap(_key('coach-week-day-3'));
      await pumpTimes(tester, 3);
      expect(find.text('Hockey, done'), findsOneWidget);
      expect(find.text('1h 30m · 12.0 strain, estimated'), findsOneWidget);
      await tester.tap(_key('coach-week-edit'));
      await pumpTimes(tester, 3);
      expect(rig.host.overlay.editingDay, DateTime(2026, 9, 23));
      expect(_key('overlay-checkin-card'), findsOneWidget);
    });

    testWidgets('a moved run says why and can go back', (tester) async {
      await pumpHome(tester, training: trainingReply(), moved: true);
      expect(_key('coach-week-arrow'), findsOneWidget);
      expect(find.text('Was'), findsOneWidget);
      expect(find.text('Moved from Fri 25 Sep'), findsOneWidget);
      expect(find.text(kWhy), findsOneWidget);
      await tester.ensureVisible(find.text('Keep Friday'));
      await tester.tap(find.text('Keep Friday'));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await pumpTimes(tester, 4);
      expect(
        rig.server.to('POST', '/v1/overlay/coach-week/undo'),
        hasLength(1),
      );
    });

    testWidgets('a moved run has one name, and it is the next one too', (
      tester,
    ) async {
      await pumpHome(tester, training: trainingReply(), moved: true);
      expect(
        find.textContaining('Sat 26 Sep, Tempo', findRichText: true),
        findsWidgets,
      );
      expect(
        find.textContaining('Quality session', findRichText: true),
        findsNothing,
      );
    });

    testWidgets("the coach's own week names no run of the app's plan", (
      tester,
    ) async {
      // The overlay reply is an `app_plan` week.
      await pumpHome(tester, training: trainingReply());
      final next = find.textContaining('Sat 26 Sep', findRichText: true);
      expect(next, findsWidgets);
      await pumpHome(tester, training: trainingReply(), derivedNext: true);
      expect(_key('coach-week-details'), findsOneWidget);
      expect(next, findsNothing);
    });

    testWidgets('Details holds the split, the note and how it is measured', (
      tester,
    ) async {
      await pumpHome(tester, training: trainingReply());
      await openDetails(tester);
      expect(find.text('STRAIN BY SPORT'), findsOneWidget);
      expect(_key('coach-week-how'), findsOneWidget);
      expect(find.text('Easy run done right'), findsOneWidget);
    });

    testWidgets('Details holds the streak, and its pause works', (
      tester,
    ) async {
      await pumpHome(tester, training: trainingReply());
      await openDetails(tester);
      final pause = _key('streak-pause');
      expect(pause, findsOneWidget);
      await tester.ensureVisible(pause);
      await pumpTimes(tester, 2);
      await tester.tap(pause);
      await settleAnimations(tester);
      await pumpTimes(tester, 6);
      await settleAnimations(tester);
      expect(_key('coach-week-sheet'), findsNothing);
      expect(
        find.textContaining('is paused. Your streak is safe.'),
        findsOneWidget,
      );
    });

    testWidgets('Details leads to building a plan', (tester) async {
      await pumpHome(tester, training: trainingReply());
      await openDetails(tester);
      expect(_key('coach-week-plan'), findsOneWidget);
      await tester.ensureVisible(_key('coach-week-plan'));
      await pumpTimes(tester, 2);
      await tester.tap(_key('coach-week-plan'));
      await settleAnimations(tester);
      await settleAnimations(tester);
      expect(_key('coach-week-sheet'), findsNothing);
      expect(find.byType(HomeScreen), findsNothing);
    });

    testWidgets('the pack, the level and the age grade are in Progress', (
      tester,
    ) async {
      await pumpApp(
        tester,
        fakeServices(),
        home: underLedger(
          ProgressScreen(snapshot: ProgressSnapshot.sample('month3')),
        ),
      );
      await useTallPhoneView(tester);
      await pumpTimes(tester, 8);
      expect(_key('pack-statement'), findsOneWidget);
      expect(
        find.textContaining(RegExp(r'^Level \d+ · Age grade \d+%$')),
        findsOneWidget,
      );
      expect(_key('progress-streak-tile'), findsOneWidget);
    });
  });
}
