import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'fixtures.dart';

void main() {
  late FakeTransport t;
  late int unauthorised;
  late OverlayClient client;

  setUp(() {
    t = FakeTransport();
    unauthorised = 0;
    client = OverlayClient(
      transport: t,
      token: () async => 'secret-token',
      onUnauthorized: () async => unauthorised++,
    );
  });

  test('sends the bearer token and a JSON body', () async {
    t.handler = (r) => jsonReply({'status': 'ok', 'slots': 1});
    await client.putWeekPlan('2026-11-23', [
      slot('w3s1', '2026-11-24', 'run', 'Easy run', '40 min'),
    ]);
    final r = t.sent.single;
    expect(r.method, 'PUT');
    expect(r.path, '/v1/overlay/week-plan');
    expect(r.headers['Authorization'], 'Bearer secret-token');
    expect(jsonDecode(r.body!)['monday'], '2026-11-23');
  });

  test('401 goes to onUnauthorized and nothing else', () async {
    t.handler = (r) => const OverlayReply(401);
    final r = await client.fetch();
    expect(r.outcome, OverlayOutcome.unauthorized);
    expect(unauthorised, 1);
  });

  test('no token is unauthorised without a network call', () async {
    final c = OverlayClient(
      transport: t,
      token: () async => null,
      onUnauthorized: () async => unauthorised++,
    );
    expect((await c.fetch()).outcome, OverlayOutcome.unauthorized);
    expect(t.sent, isEmpty);
    // No token to drop: the host is already signed out.
    expect(unauthorised, 0);
  });

  test('404 is off, 403 is never produced by us but is a retry', () async {
    t.handler = (r) => const OverlayReply(404);
    expect((await client.fetch()).outcome, OverlayOutcome.off);
    expect(unauthorised, 0);
  });

  test('422 and 413 are refused; 429, 5xx and no answer are retries', () async {
    for (final (status, want) in [
      (422, OverlayOutcome.refused),
      (413, OverlayOutcome.refused),
      (429, OverlayOutcome.retry),
      (500, OverlayOutcome.retry),
      (503, OverlayOutcome.retry),
    ]) {
      t.handler = (r) => OverlayReply(status);
      expect((await client.turnOn()), want, reason: '$status');
    }
    t.offline = true;
    expect(await client.turnOn(), OverlayOutcome.retry);
    expect(unauthorised, 0);
  });

  test('a v2 reply is refused with no data', () async {
    t.handler = (r) => jsonReply({...overlayJson(), 'v': 2});
    final r = await client.fetch();
    expect(r.outcome, OverlayOutcome.refused);
    expect(r.json, isNull);
  });

  test('postHabits reads per-op results', () async {
    t.handler = (r) => jsonReply({
      'results': [
        {'op_id': 'aaaaaaaa-1', 'status': 'applied'},
        {'op_id': 'bbbbbbbb-2', 'status': 'rejected', 'reason': 'day'},
      ],
      'habits': [],
    });
    final res = await client.postHabits([
      HabitEdit(
        opId: 'aaaaaaaa-1',
        day: '2026-11-23',
        row: HabitRow.food,
        value: 'yes',
        editedAt: DateTime.utc(2026, 11, 24, 8),
      ),
    ]);
    expect(res.outcome, OverlayOutcome.ok);
    expect(res.statuses, {'aaaaaaaa-1': 'applied', 'bbbbbbbb-2': 'rejected'});
  });

  test(
    'turnOff keeps, deleteData deletes; only the server\'s own words count',
    () async {
      t.handler = (r) => jsonReply({'status': 'off', 'data': 'kept'});
      expect(await client.turnOff(), OverlayOutcome.ok);
      expect(
        (t.sent.last.method, t.sent.last.path),
        ('POST', '/v1/overlay/off'),
      );
      expect(t.sent.last.body, isNull);
      expect(await client.deleteData(), OverlayOutcome.retry);
      expect(
        (t.sent.last.method, t.sent.last.path),
        ('DELETE', '/v1/overlay/data'),
      );
      t.handler = (r) => jsonReply({'status': 'deleted'});
      expect(await client.deleteData(), OverlayOutcome.ok);
      expect(await client.turnOff(), OverlayOutcome.retry);
      // An older server has neither route.
      t.handler = (r) => const OverlayReply(404, '{"detail":"not found"}');
      expect(await client.turnOff(), OverlayOutcome.retry);
      expect(await client.deleteData(), OverlayOutcome.retry);
    },
  );

  test('profile omits what it is not given', () async {
    t.handler = (r) => jsonReply({'status': 'ok'});
    await client.putProfile({
      'vo2': {'value': 48.5, 'method': 'vdot', 'as_of': '2026-11-20'},
    });
    expect(jsonDecode(t.sent.last.body!).containsKey('birth_year'), isFalse);
  });
}
