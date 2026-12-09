import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/platform/transfer_gateway.dart';
import 'package:run_solo/state/companion.dart';
import 'package:run_solo/state/intervals_icu.dart';
import 'package:run_solo/state/live_context.dart';
import 'package:run_solo/state/overlay_flags.dart';
import 'package:run_solo/state/overlay_host.dart';
import 'package:run_solo/state/settings.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'overlay_support.dart';

void main() {
  test('the age and sex flag is on (B2 YES), the switch itself starts off', () {
    expect(kOverlaySendsAgeSex, isTrue);
  });

  group('availability', () {
    test('a day with no session and no coach line still offers it', () async {
      final rig = await overlayRig(
        server: FakeOverlayServer(emptyNext: true),
        switchedOn: true,
      );
      addTearDown(rig.dispose);
      expect(rig.companion.coachNext, isNull);
      expect(rig.host.available, isTrue);
      expect(rig.host.on, isTrue);
    });

    test('no "overlay" key: nothing is offered, nothing is on', () async {
      final rig = await overlayRig(server: FakeOverlayServer(offered: false));
      addTearDown(rig.dispose);
      expect(rig.host.available, isFalse);
      expect(rig.host.on, isFalse);
      expect(rig.host.overlay.visible, isFalse);
    });

    test('offered but not switched on: still off, nothing fetched', () async {
      final rig = await overlayRig();
      addTearDown(rig.dispose);
      expect(rig.host.available, isTrue);
      expect(rig.host.on, isFalse);
      expect(rig.server.to('GET', '/v1/overlay'), isEmpty);
    });

    test('CoachNext reads the key and an older reply lacks it', () {
      final j =
          jsonDecode(nextSessionBody(overlay: true)) as Map<String, Object?>;
      expect(CoachNext.parse(j)!.overlayAvailable, isTrue);
      j.remove('overlay');
      expect(CoachNext.parse(j)!.overlayAvailable, isFalse);
    });
  });

  group('the switch', () {
    test(
      'on: PUT /v1/overlay with the token, then fetch; kept across a restart',
      () async {
        final rig = await overlayRig();
        addTearDown(rig.dispose);
        expect(await rig.host.setOn(true), isTrue);
        final put = rig.server.to('PUT', '/v1/overlay').single;
        expect(put.headers['Authorization'], 'Bearer tok-123');
        expect(rig.host.on, isTrue);
        expect(rig.host.overlay.visible, isTrue);
        expect(rig.secrets.values[OverlayHost.switchName], '1');
        // Restart: a new host reads the switch.
        final again = OverlayHost(
          companion: rig.companion,
          dataDir: rig.dir,
          now: () => overlayToday,
        );
        addTearDown(again.dispose);
        await again.load();
        expect(again.on, isTrue);
      },
    );

    test('off: DELETE /v1/overlay, then the local copy and flags go', () async {
      final rig = await overlayRig(switchedOn: true);
      addTearDown(rig.dispose);
      await rig.host.overlay.setHabit(
        DateTime(2026, 9, 23),
        HabitRow.food,
        'yes',
      );
      expect(await rig.host.setOn(false), isTrue);
      expect(rig.server.to('DELETE', '/v1/overlay'), hasLength(1));
      expect(rig.host.on, isFalse);
      expect(rig.host.overlay.visible, isFalse);
      expect(rig.secrets.values.containsKey(OverlayHost.switchName), isFalse);
      expect(File('${rig.dir.path}/overlay_state.json').existsSync(), isFalse);
    });

    test(
      'off with no answer from the server deletes nothing locally',
      () async {
        final rig = await overlayRig(switchedOn: true);
        addTearDown(rig.dispose);
        rig.http.offline = true;
        expect(await rig.host.setOn(false), isFalse);
        expect(rig.host.problem, contains('Nothing was deleted'));
        expect(rig.secrets.values[OverlayHost.switchName], '1');
        expect(File('${rig.dir.path}/overlay_state.json').existsSync(), isTrue);
      },
    );

    test(
      'turning on when the server says 404 explains and stays off',
      () async {
        final srv = FakeOverlayServer()..overlayStatus = 404;
        final rig = await overlayRig(server: srv);
        addTearDown(rig.dispose);
        expect(await rig.host.setOn(true), isFalse);
        expect(rig.host.on, isFalse);
        expect(rig.host.problem, isNotNull);
      },
    );
  });

  group('start-up and unlinking', () {
    test(
      'the not-yet-loaded companion does not make the host forget',
      () async {
        final srv = FakeOverlayServer();
        final store = MemorySecretStore()
          ..values[CompanionController.tokenName] = 'tok-123'
          ..values[CompanionController.consentName] = '4'
          ..values[OverlayHost.switchName] = '1';
        final ctl = CompanionController(
          store: store,
          transfer: FakeTransferGateway(),
          client: CompanionClient(
            baseUrl: 'https://c.test',
            http: rigHttp(srv),
          ),
        );
        final dir = Directory.systemTemp.createTempSync('overlay_start_');
        addTearDown(() => dir.deleteSync(recursive: true));
        final host = OverlayHost(companion: ctl, dataDir: dir);
        addTearDown(host.dispose);
        await host.load();
        ctl.notifyListeners();
        await ctl.load();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(store.values[OverlayHost.switchName], '1');
      },
    );

    test('unlinking forgets the switch and the local copy', () async {
      final rig = await overlayRig(switchedOn: true);
      addTearDown(rig.dispose);
      expect(File('${rig.dir.path}/overlay_state.json').existsSync(), isTrue);
      await rig.companion.deleteEverything();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(rig.secrets.values.containsKey(OverlayHost.switchName), isFalse);
      expect(File('${rig.dir.path}/overlay_state.json').existsSync(), isFalse);
      expect(rig.host.on, isFalse);
    });
  });

  group('token handling (B6)', () {
    test(
      'a 401 on an overlay call takes the existing unauthorised path',
      () async {
        final rig = await overlayRig(switchedOn: true);
        addTearDown(rig.dispose);
        expect(await rig.companion.token(), 'tok-123');
        rig.server.overlayStatus = 401;
        await rig.host.overlay.refresh();
        expect(await rig.companion.token(), isNull);
        expect(rig.companion.enrolled, isFalse);
        // The host followed the companion off: nothing of the overlay is left.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(rig.host.on, isFalse);
      },
    );

    test('a 404 never wipes the token', () async {
      final rig = await overlayRig(switchedOn: true);
      addTearDown(rig.dispose);
      rig.server.overlayStatus = 404;
      await rig.host.overlay.refresh();
      expect(await rig.companion.token(), 'tok-123');
      expect(rig.host.overlay.visible, isFalse);
    });
  });

  group('week plan', () {
    engine.BlockView view() {
      final plan = engine.BlockPlanner.build(
        lane: engine.IdentityLane.speed,
        perWeek: 3,
        // Mon 14 Sep: weeks 1..4 run to Sun 11 Oct.
        start: DateTime(2026, 9, 14),
      );
      return engine.BlockResolver.resolve(plan, const [], now: overlayToday);
    }

    test('this week and next, valid slots, at most 28', () {
      final monday = DateTime(2026, 9, 21);
      final slots = OverlayHost.planSlots(view(), monday);
      expect(slots, isNotEmpty);
      expect(slots.length, lessThanOrEqualTo(28));
      final ids = <String>{};
      for (final s in slots) {
        expect(s['slot_id'], matches(RegExp(r'^[a-z0-9_]{1,16}$')));
        expect(ids.add(s['slot_id']! as String), isTrue);
        final d = DateTime.parse(s['date']! as String);
        expect(d.isBefore(monday), isFalse);
        expect(d.isAfter(DateTime(2026, 10, 4)), isFalse);
        expect((s['title']! as String).length, inInclusiveRange(1, 60));
        expect((s['size']! as String).length, lessThanOrEqualTo(24));
        expect(s['kind'], 'run');
        expect(['planned', 'done', 'skipped'], contains(s['state']));
      }
    });

    engine.PlanRun ran(String id, DateTime start, double metres) =>
        engine.PlanRun(
          id: id,
          start: start,
          movingMs: 1800000,
          distanceM: metres,
          kind: engine.PlanRunKind.other,
        );

    final monday = DateTime(2026, 9, 21);
    List<Map<String, Object?>> doneSlots(List<Map<String, Object?>> slots) => [
      for (final s in slots)
        if (s['state'] == 'done') s,
    ];

    test('runs this week that match no slot get one done slot a day', () {
      final slots = OverlayHost.planSlots(
        view(),
        monday,
        runs: [
          ran('last-week', DateTime(2026, 9, 18, 7), 5000),
          ran('am', DateTime(2026, 9, 22, 7), 8000),
          ran('pm', DateTime(2026, 9, 22, 18), 4200),
          ran('tomorrow', DateTime(2026, 9, 25, 7), 5000),
        ],
        today: overlayToday,
      );
      expect(doneSlots(slots), [
        {
          'slot_id': 'r20260922',
          'date': '2026-09-22',
          'kind': 'run',
          'title': 'Run +1',
          'size': '12 km',
          'state': 'done',
        },
      ]);
    });

    test('a run a plan slot already counts gets no second slot', () {
      final v = view();
      final matched = engine.BlockView(
        plan: v.plan,
        weeks: [
          [
            engine.BlockSessionState(
              session: v.plan.sessions.first,
              status: engine.BlockStatus.done,
              date: DateTime(2026, 9, 24),
              runId: 'm',
            ),
          ],
        ],
        currentWeek: 1,
        shifts: 0,
      );
      final slots = OverlayHost.planSlots(
        matched,
        monday,
        runs: [ran('m', DateTime(2026, 9, 22, 7), 8000)],
        today: overlayToday,
      );
      expect(doneSlots(slots).single['slot_id'], v.plan.sessions.first.id);
    });

    test('a week the plan does not cover is left to the server', () {
      final slots = OverlayHost.planSlots(
        view(),
        DateTime(2026, 9, 7),
        runs: [ran('x', DateTime(2026, 9, 8, 7), 8000)],
        today: DateTime(2026, 9, 10),
      );
      expect(doneSlots(slots), isEmpty);
    });

    test(
      'syncPlan sends the unmatched run, and again when one lands',
      () async {
        final rig = await overlayRig(switchedOn: true);
        addTearDown(rig.dispose);
        await rig.host.syncPlan(view());
        await rig.host.syncPlan(
          view(),
          runs: [ran('am', DateTime(2026, 9, 22, 7), 8000)],
        );
        final puts = rig.server.to('PUT', '/v1/overlay/week-plan');
        expect(puts, hasLength(2));
        final body = jsonDecode(utf8.decode(puts.last.body!)) as Map;
        expect([
          for (final s in body['slots'] as List) (s as Map)['slot_id'],
        ], contains('r20260922'));
      },
    );

    test('no plan sends nothing, and clears once after one was sent', () async {
      final rig = await overlayRig(switchedOn: true);
      addTearDown(rig.dispose);
      await rig.host.syncPlan(null);
      expect(rig.server.to('PUT', '/v1/overlay/week-plan'), isEmpty);
      await rig.host.syncPlan(view());
      expect(rig.server.to('PUT', '/v1/overlay/week-plan'), hasLength(1));
      final body = jsonDecode(
        utf8.decode(rig.server.to('PUT', '/v1/overlay/week-plan').single.body!),
      ) as Map;
      expect(body['monday'], '2026-09-21');
      // Same plan, same day: not sent again.
      await rig.host.syncPlan(view());
      expect(rig.server.to('PUT', '/v1/overlay/week-plan'), hasLength(1));
      // The plan was removed: one empty plan clears the server's copy.
      await rig.host.syncPlan(null);
      expect(rig.server.to('PUT', '/v1/overlay/week-plan'), hasLength(2));
      final clear = jsonDecode(
        utf8.decode(rig.server.to('PUT', '/v1/overlay/week-plan').last.body!),
      ) as Map;
      expect(clear['slots'], isEmpty);
    });

    test('nothing is sent while the overlay is off', () async {
      final rig = await overlayRig();
      addTearDown(rig.dispose);
      await rig.host.syncPlan(view());
      expect(rig.server.to('PUT', '/v1/overlay/week-plan'), isEmpty);
    });
  });

  group('profile', () {
    test('vo2 goes once per change; Cooper is cooper, a run is vdot', () async {
      final rig = await overlayRig(switchedOn: true);
      addTearDown(rig.dispose);
      await rig.host.sendVo2(
        vo2: 48.46,
        sourceLabel: '5K',
        asOf: DateTime(2026, 9, 20),
      );
      await rig.host.sendVo2(
        vo2: 48.46,
        sourceLabel: '5K',
        asOf: DateTime(2026, 9, 20),
      );
      final puts = rig.server.to('PUT', '/v1/overlay/profile');
      // No record yet: a clear, then the value.
      expect(puts, hasLength(2));
      expect(jsonDecode(utf8.decode(puts.first.body!)), {'vo2': null});
      final body = jsonDecode(utf8.decode(puts.last.body!)) as Map;
      expect(body, {
        'vo2': {'value': 48.5, 'method': 'vdot', 'as_of': '2026-09-20'},
      });
      await rig.host.sendVo2(
        vo2: 49.0,
        sourceLabel: 'Cooper test',
        asOf: DateTime(2026, 9, 22),
      );
      final last = jsonDecode(
        utf8.decode(rig.server.to('PUT', '/v1/overlay/profile').last.body!),
      ) as Map;
      expect((last['vo2'] as Map)['method'], 'cooper');
    });

    test('no figure never clears the server copy', () async {
      final rig = await overlayRig(switchedOn: true);
      addTearDown(rig.dispose);
      await rig.host.sendVo2(
        vo2: 48,
        sourceLabel: 'Cooper test',
        asOf: DateTime(2026, 9, 20),
      );
      // Nothing recent, and history not read yet, both arrive as null.
      await rig.host.syncVo2(null);
      await rig.host.syncVo2(null);
      final bodies = [
        for (final p in rig.server.to('PUT', '/v1/overlay/profile'))
          jsonDecode(utf8.decode(p.body!)) as Map,
      ];
      final value = bodies.indexWhere((b) => b['vo2'] != null);
      expect(value, isNonNegative);
      // Nothing after the value: in particular no clear.
      expect(bodies.sublist(value + 1), isEmpty);
    });

    test('a 60-day-old last effort is sent with its own date', () async {
      final rig = await overlayRig(switchedOn: true);
      addTearDown(rig.dispose);
      engine.LiveCandidate cooper(String id, DateTime date, double vo2) =>
          engine.LiveCandidate(
            engine.BoardInput(
              runId: id,
              date: date,
              mode: engine.RunMode.cooper,
              comparisonKey: engine.ComparisonKey.cooper,
              cooperVo2: vo2,
            ),
            engine.RunDerived(
              bestEfforts: engine.RunBestEfforts(
                efforts: const {},
                fromStartSplitsMs: const [],
                wholeRunM: 2800,
                wholeRunMs: 720000,
              ),
              live: const engine.LiveFigures(kmHr: []),
            ),
          );
      // 26 Jul is 60 days before 24 Sep; the better test five days before
      // it must not win over the newer one.
      final live = LiveContextSource.prepared([
        cooper('best', DateTime(2026, 7, 21, 8), 50),
        cooper('last', DateTime(2026, 7, 26, 8), 45),
      ], now: () => DateTime(2026, 9, 24, 10));
      await rig.host.syncVo2(live.vo2Hero());
      final put = rig.server.to('PUT', '/v1/overlay/profile').last;
      expect(jsonDecode(utf8.decode(put.body!)), {
        'vo2': {'value': 45.0, 'method': 'cooper', 'as_of': '2026-07-26'},
      });
    });

    test('no sent record, or an earlier day, clears first', () async {
      final rig = await overlayRig(switchedOn: true);
      addTearDown(rig.dispose);
      Future<void> send(double vo2, int day) => rig.host.sendVo2(
        vo2: vo2,
        sourceLabel: '5K',
        asOf: DateTime(2026, 9, day),
      );
      await send(48, 21);
      await send(46, 19);
      final bodies = [
        for (final p in rig.server.to('PUT', '/v1/overlay/profile'))
          jsonDecode(utf8.decode(p.body!)),
      ];
      expect(bodies, [
        {'vo2': null},
        {
          'vo2': {'value': 48.0, 'method': 'vdot', 'as_of': '2026-09-21'},
        },
        {'vo2': null},
        {
          'vo2': {'value': 46.0, 'method': 'vdot', 'as_of': '2026-09-19'},
        },
      ]);
    });

    test('a future date or an impossible value is not sent', () async {
      final rig = await overlayRig(switchedOn: true);
      addTearDown(rig.dispose);
      await rig.host.sendVo2(
        vo2: 48,
        sourceLabel: '5K',
        asOf: DateTime(2026, 9, 25),
      );
      await rig.host.sendVo2(
        vo2: 120,
        sourceLabel: '5K',
        asOf: DateTime(2026, 9, 20),
      );
      expect(rig.server.to('PUT', '/v1/overlay/profile'), isEmpty);
    });

    test(
      'birth year and sex go only while their switch is on, nulls on off',
      () async {
        final rig = await overlayRig(
          switchedOn: true,
          settingsOf: () =>
              const AppSettings(birthYear: 1982, profileSex: ProfileSex.male),
        );
        addTearDown(rig.dispose);
        await rig.host.syncProfile();
        expect(rig.server.to('PUT', '/v1/overlay/profile'), isEmpty);
        await rig.host.setAgeSex(true);
        final on = rig.server.to('PUT', '/v1/overlay/profile');
        expect(on, hasLength(1));
        expect(jsonDecode(utf8.decode(on.single.body!)), {
          'birth_year': 1982,
          'sex': 'm',
        });
        await rig.host.setAgeSex(false);
        final all = rig.server.to('PUT', '/v1/overlay/profile');
        expect(all, hasLength(2));
        expect(jsonDecode(utf8.decode(all.last.body!)), {
          'birth_year': null,
          'sex': null,
        });
        expect(rig.host.ageSexOn, isFalse);
        await rig.host.syncProfile();
        expect(rig.server.to('PUT', '/v1/overlay/profile'), hasLength(2));
      },
    );
  });

  group('age and sex: nulls are retried until the server says ok', () {
    test('a failed null PUT is sent again on the next pass', () async {
      final rig = await overlayRig(
        switchedOn: true,
        settingsOf: () =>
            const AppSettings(birthYear: 1982, profileSex: ProfileSex.male),
      );
      addTearDown(rig.dispose);
      await rig.host.setAgeSex(true);
      final plain = rig.server.handle;
      rig.http.handler = (r) =>
          r.method == 'PUT' && r.uri.path == '/v1/overlay/profile'
          ? const CompanionReply(503, '')
          : plain(r);
      await rig.host.setAgeSex(false);
      rig.http.handler = plain;
      await rig.host.syncProfile();
      final bodies = [
        for (final r in rig.server.to('PUT', '/v1/overlay/profile'))
          utf8.decode(r.body!),
      ];
      expect(bodies.last, contains('"birth_year":null'));
      await rig.host.syncProfile();
      expect(
        rig.server.to('PUT', '/v1/overlay/profile').length,
        bodies.length,
        reason: 'once the server said ok, no more sends',
      );
    });

    test('birth year or sex gone missing while on sends nulls', () async {
      var settings = const AppSettings(
        birthYear: 1982,
        profileSex: ProfileSex.male,
      );
      final rig = await overlayRig(
        switchedOn: true,
        settingsOf: () => settings,
      );
      addTearDown(rig.dispose);
      await rig.host.setAgeSex(true);
      settings = const AppSettings(profileSex: ProfileSex.male);
      await rig.host.syncProfile();
      final last = utf8.decode(
        rig.server.to('PUT', '/v1/overlay/profile').last.body!,
      );
      expect(jsonDecode(last), {'birth_year': null, 'sex': null});
    });
  });

  group('transport adapter', () {
    test(
      'joins the path to the companion base and carries headers and body',
      () async {
        final http = FakeOverlayServer();
        final fake = http;
        final ctlHttp = rigHttp(fake);
        final t = CompanionOverlayTransport(
          CompanionClient(baseUrl: 'https://c.test/api', http: ctlHttp),
        );
        final r = await t.send(
          const OverlayRequest(
            method: 'POST',
            path: '/v1/overlay/habits',
            headers: {'Authorization': 'Bearer x'},
            body: '{"edits":[]}',
          ),
        );
        expect(r.status, isNotNull);
        final seen = fake.seen.single;
        expect(seen.uri.toString(), 'https://c.test/api/v1/overlay/habits');
        expect(seen.headers['Authorization'], 'Bearer x');
        expect(utf8.decode(seen.body!), '{"edits":[]}');
      },
    );

    test('no answer becomes OverlayNetworkError', () async {
      final f = FakeOverlayServer();
      final h = rigHttp(f)..offline = true;
      final t = CompanionOverlayTransport(
        CompanionClient(baseUrl: 'https://c.test', http: h),
      );
      expect(
        () => t.send(const OverlayRequest(method: 'GET', path: '/v1/overlay')),
        throwsA(isA<OverlayNetworkError>()),
      );
    });
  });
}
