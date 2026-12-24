import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/state/coach_week.dart';
import 'package:run_solo/state/companion.dart';
import 'package:run_solo/state/overlay_host.dart';
import 'package:run_solo/widgets/home_b/coach_next_card.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import '../helpers.dart';
import '../state/companion_test.dart' show FakeCompanionHttp;
import 'overlay_support.dart';

Map<String, Object?> coachDay(
  String date, {
  String type = 'quality',
  String title = 'Tempo',
  String state = 'planned',
  String? from,
  String? why,
  List<String> undo = const [],
}) => {
  'date': date,
  'type': type,
  'title': title,
  'size': '6 km',
  'state': state,
  'from': from,
  'why': why,
  'undo': undo,
};

/// Today is Thursday 24 September 2026.
Map<String, Object?> coachWeek(
  List<Map<String, Object?>> days, {
  List<Map<String, Object?>> next = const [],
}) => {
  'weeks': [
    {'monday': '2026-09-21', 'days': days},
    if (next.isNotEmpty) {'monday': '2026-09-28', 'days': next},
  ],
};

const kWhy = 'Friday is the day after hockey.';
final movedDay = coachDay(
  '2026-09-26',
  from: '2026-09-25',
  why: kWhy,
  undo: ['quality'],
);

class _HeldHttp extends FakeCompanionHttp {
  _HeldHttp(this.out);
  final List<Completer<CompanionReply>> out;

  @override
  Future<CompanionReply> send(CompanionRequest req) {
    out.add(Completer());
    return out.last.future;
  }
}

void main() {
  group('reading the week', () {
    test('only changed days still to come, soonest first', () {
      final out = coachChanges({
        'coach_week': coachWeek(
          [
            coachDay('2026-09-22', from: '2026-09-23', state: 'done'),
            coachDay('2026-09-24', type: 'easy', title: 'Easy run'),
            movedDay,
          ],
          next: [
            coachDay('2026-09-30', type: 'easy', why: 'x', undo: ['quality']),
            coachDay('2026-09-29', type: 'long', from: '2026-10-01'),
          ],
        ),
      });
      expect([for (final d in out) d.date.day], [26, 29, 30]);
      expect(out.first.monday, DateTime(2026, 9, 21));
      expect(out.last.monday, DateTime(2026, 9, 28));
      expect(out.first.why, kWhy);
    });

    test('nothing there, or nonsense, is no change', () {
      for (final j in [
        null,
        <String, Object?>{},
        {'coach_week': null},
        {'coach_week': 3},
        {
          'coach_week': {
            'weeks': [
              4,
              {'monday': 'x', 'days': <Object?>[]},
              {
                'monday': '2026-09-21',
                'days': [
                  1,
                  {'date': '2026-09-40', 'title': 'x'},
                ],
              },
            ],
          },
        },
      ]) {
        expect(coachChanges(j), isEmpty, reason: '$j');
      }
    });

    test('an undo this app does not know is not offered', () {
      final d = coachChanges({
        'coach_week': coachWeek([
          coachDay('2026-09-26', why: 'x', undo: ['swim', 'long']),
        ]),
      }).single;
      expect(d.undo, ['long']);
    });
  });

  test('the button says what comes back', () {
    CoachDay day(String type, {bool moved = false, List<String>? undo}) =>
        CoachDay(
          date: DateTime(2026, 9, 26),
          monday: DateTime(2026, 9, 21),
          title: 'x',
          type: type,
          from: moved ? DateTime(2026, 9, 24) : null,
          undo: undo ?? [type],
        );
    expect(
      CoachChange.label(day('quality', moved: true), 'quality'),
      'Keep Thursday',
    );
    expect(
      CoachChange.label(day('quality', moved: true), 'long'),
      'Keep the long run',
    );
    expect(CoachChange.label(day('easy'), 'quality'), 'Keep the hard run');
  });

  group('the host', () {
    Future<OverlayRig> rigWith(
      List<Map<String, Object?>> Function() days,
    ) async {
      final rig = await overlayRig(
        server: FakeOverlayServer(
          reply: () => {...overlayReply(), 'coach_week': coachWeek(days())},
        ),
        switchedOn: true,
        memoryStore: true,
      );
      addTearDown(rig.dispose);
      return rig;
    }

    test('undo asks for that week and reads both again', () async {
      var days = [movedDay];
      final rig = await rigWith(() => days);
      expect(rig.host.coachChanges, hasLength(1));
      final reads = rig.server.to('GET', '/v1/me/next-session').length;
      days = [];
      final r = await rig.host.undoCoach(
        rig.host.coachChanges.single,
        'quality',
      );
      expect(r, CoachUndo.done);
      final sent = rig.server.to('POST', '/v1/overlay/coach-week/undo').single;
      expect(rig.http.bodyOf(sent), {
        'monday': '2026-09-21',
        'type': 'quality',
      });
      expect(rig.host.coachChanges, isEmpty);
      expect(rig.server.to('GET', '/v1/me/next-session').length, reads + 1);
    });

    test('too late, busy, offline', () async {
      final rig = await rigWith(() => [movedDay]);
      final day = rig.host.coachChanges.single;
      rig.server.undo = 'rejected';
      expect(await rig.host.undoCoach(day, 'quality'), CoachUndo.over);
      rig.server.undo = null;
      expect(await rig.host.undoCoach(day, 'quality'), CoachUndo.failed);
      rig.http.offline = true;
      expect(await rig.host.undoCoach(day, 'quality'), CoachUndo.failed);
      expect(rig.host.coachChanges, hasLength(1));
    });

    test('switched off, the reasons are gone from the phone', () async {
      final rig = await rigWith(() => [movedDay]);
      expect(await rig.host.setOn(false), isTrue);
      expect(rig.host.coachChanges, isEmpty);
    });

    test('the reasons never reach the disk', () async {
      final rig = await overlayRig(
        server: FakeOverlayServer(
          reply: () => {
            ...overlayReply(),
            'coach_week': coachWeek([movedDay]),
          },
        ),
        switchedOn: true,
      );
      addTearDown(rig.dispose);
      expect(rig.host.coachChanges.single.why, kWhy);
      final files = rig.dir.listSync(recursive: true).whereType<File>();
      expect(files, isNotEmpty);
      for (final f in files) {
        expect(f.readAsStringSync(), isNot(contains('hockey.')));
        expect(f.readAsStringSync(), isNot(contains('coach_week')));
      }
    });

    test('there at once when the daily check-in is turned on', () async {
      final rig = await overlayRig(
        server: FakeOverlayServer(
          reply: () => {
            ...overlayReply(),
            'coach_week': coachWeek([movedDay]),
          },
        ),
        memoryStore: true,
      );
      addTearDown(rig.dispose);
      expect(rig.host.coachChanges, isEmpty);
      expect(await rig.host.setOn(true), isTrue);
      expect(rig.host.coachChanges, hasLength(1));
    });

    test('an older read that ends last does not bring it back', () async {
      final out = <Completer<CompanionReply>>[];
      final seen = <int>[];
      final tap = CompanionOverlayTransport(
        CompanionClient(baseUrl: 'https://c.test', http: _HeldHttp(out)),
        onOverlay: (r) => seen.add(coachChanges(r).length),
      );
      const get = OverlayRequest(method: 'GET', path: '/v1/overlay');
      CompanionReply reply(List<Map<String, Object?>> days) =>
          CompanionReply(200, jsonEncode({'coach_week': coachWeek(days)}));
      final a = tap.send(get), b = tap.send(get);
      await pumpEventQueue();
      out[1].complete(reply([]));
      await b;
      out[0].complete(reply([movedDay]));
      await a;
      expect(seen, [0]);
      final c = tap.send(get);
      await pumpEventQueue();
      tap.dropEarlier();
      out[2].complete(reply([movedDay]));
      await c;
      expect(seen, [0]);
    });

    test('a server without it changes nothing', () async {
      final rig = await overlayRig(switchedOn: true, memoryStore: true);
      addTearDown(rig.dispose);
      expect(rig.host.coachChanges, isEmpty);
    });
  });

  group('the card', () {
    CoachNext next({String date = '2026-09-26'}) => CoachNext.parse({
      'v': 1,
      'generated_at': '2026-09-24T09:00:00Z',
      'next_session': {
        'date': date,
        'type': 'quality',
        'minutes': null,
        'distance_m': 6000,
        'week': 3,
        'weeks': 4,
        'moved': false,
        'original_date': null,
        'label': 'Quality session, 6 km',
      },
      'coach_line': null,
    })!;

    Future<void> show(
      WidgetTester tester,
      List<Map<String, Object?>> days, {
      Future<CoachUndo> Function(CoachDay, String)? onUndo,
    }) => pumpApp(
      tester,
      fakeServices(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: CoachNextCard(
            next: next(),
            now: DateTime(2026, 9, 24, 12),
            changes: coachChanges({'coach_week': coachWeek(days)}),
            onUndo: onUndo ?? (_, _) async => CoachUndo.done,
          ),
        ),
      ),
    );

    testWidgets('a moved run says so, why, and can be put back', (
      tester,
    ) async {
      final asked = <String>[];
      await show(
        tester,
        [movedDay],
        onUndo: (d, type) async {
          asked.add('${d.date.day} $type');
          return CoachUndo.failed;
        },
      );
      expect(find.text('MOVED BY YOUR COACH'), findsOneWidget);
      expect(find.text('Was Fri 25 Sep'), findsOneWidget);
      expect(find.text(kWhy), findsOneWidget);
      expect(find.text('ALSO CHANGED'), findsNothing);
      await tester.tap(find.text('Keep Friday'));
      await pumpTimes(tester, 3);
      expect(asked, ['26 quality']);
      expect(
        find.text('Not changed. Try again when you are online.'),
        findsOneWidget,
      );
    });

    testWidgets('a change on a later day is listed too', (tester) async {
      await show(tester, [
        coachDay(
          '2026-09-27',
          type: 'easy',
          title: 'Easy run',
          why: 'No room for the long run.',
          undo: ['long'],
        ),
      ]);
      expect(find.text('MOVED BY YOUR COACH'), findsNothing);
      expect(find.text('ALSO CHANGED'), findsOneWidget);
      expect(find.text('Sun 27 Sep: Easy run'), findsOneWidget);
      expect(find.text('Keep the long run'), findsOneWidget);
    });

    testWidgets('nothing changed: the card is as it was', (tester) async {
      await show(tester, []);
      expect(find.byType(CoachChange), findsNothing);
      expect(find.byType(OutlinedButton), findsNothing);
    });
  });
}
