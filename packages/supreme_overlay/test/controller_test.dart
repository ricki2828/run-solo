import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'fixtures.dart';

void main() {
  late Directory dir;
  setUp(() => dir = tempDir());
  tearDown(() => dir.deleteSync(recursive: true));

  final yesterday = DateTime(2026, 11, 23);

  test('open fetches and caches; the file is atomic and versioned', () async {
    final t = serverLike(() => overlayJson(healthAge: healthAgeJson()));
    final c = makeController(t, dir);
    await c.open();
    expect(c.visible, isTrue);
    expect(c.isCached, isFalse);
    final f = File('${dir.path}/overlay_state.json');
    expect(f.existsSync(), isTrue);
    final doc = jsonDecode(f.readAsStringSync()) as Map;
    expect(doc['v'], 1);
    expect(doc['cache'], isA<Map>());
    // No temp file is left behind.
    expect(dir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
  });

  test('a tap saves its row at once and sends it', () async {
    final t = serverLike(() => overlayJson());
    final c = makeController(t, dir);
    await c.open();
    expect(c.valueOf(yesterday, HabitRow.sleep), isNull);
    final done = c.setHabit(yesterday, HabitRow.sleep, 'yes');
    // Before any network answer the screen already shows it.
    expect(c.valueOf(yesterday, HabitRow.sleep), 'yes');
    await done;
    await c.flush();
    final posts = t.to('POST', '/v1/overlay/habits');
    expect(posts, hasLength(1));
    final edit =
        (jsonDecode(posts.single.body!)['edits'] as List).single as Map;
    expect(edit['row'], 'sleep');
    expect(edit['value'], 'yes');
    expect(edit['op_id'], matches(RegExp(r'^[A-Za-z0-9-]{8,64}$')));
    expect(c.hasPending, isFalse);
  });

  test('each tap is a separate row save; two taps keep two answers', () async {
    final t = serverLike(() => overlayJson());
    final c = makeController(t, dir);
    await c.open();
    await c.setHabit(yesterday, HabitRow.food, 'no');
    await c.setHabit(yesterday, HabitRow.alcohol, 'few');
    await c.flush();
    expect(c.answeredRows(yesterday), 2);
    expect(c.dayComplete(yesterday), isFalse);
  });

  test(
    'offline: the edit is kept on disk, retried at 30 s, then 60 s',
    () async {
      final t = serverLike(() => overlayJson());
      final waits = <Duration>[];
      void Function()? fire;
      final c = makeController(
        t,
        dir,
        timer: (d, run) {
          waits.add(d);
          fire = run;
          return Timer(const Duration(days: 1), () {});
        },
      );
      await c.open();
      t.offline = true;
      await c.setHabit(yesterday, HabitRow.food, 'yes');
      await c.flush();
      expect(c.hasPending, isTrue);
      expect(waits.first, const Duration(seconds: 30));
      fire!();
      await Future<void>.delayed(Duration.zero);
      await c.flush();
      expect(waits.length, greaterThanOrEqualTo(2));
      expect(waits[1], const Duration(seconds: 60));
      // It survives a restart.
      final c2 = makeController(t, dir);
      await c2.open();
      expect(c2.valueOf(yesterday, HabitRow.food), 'yes');
      expect(c2.hasPending, isTrue);
      // Back online: it goes through.
      t.offline = false;
      await c2.onConnectivityRestored();
      expect(c2.hasPending, isFalse);
    },
  );

  test('401 calls the host and keeps the queue', () async {
    final t = serverLike(() => overlayJson());
    var calls = 0;
    final c = makeController(t, dir, onUnauthorized: () async => calls++);
    await c.open();
    t.handler = (r) => const OverlayReply(401);
    await c.setHabit(yesterday, HabitRow.food, 'yes');
    await c.flush();
    expect(calls, greaterThanOrEqualTo(1));
    expect(c.hasPending, isTrue);
    expect(c.nextRetryAt, isNull);
  });

  test('404 hides the UI and keeps the queue', () async {
    final t = serverLike(() => overlayJson());
    final c = makeController(t, dir);
    await c.open();
    expect(c.visible, isTrue);
    await c.setHabit(yesterday, HabitRow.food, 'yes');
    await c.flush();
    t.handler = (r) => const OverlayReply(404);
    await c.setHabit(yesterday, HabitRow.sleep, 'no');
    await c.flush();
    await c.refresh();
    expect(c.serverOff, isTrue);
    expect(c.visible, isFalse);
    expect(c.hasPending, isTrue);
  });

  test('a rejected op drops the edit and shows not saved', () async {
    final t = serverLike(() => overlayJson());
    final c = makeController(t, dir);
    await c.open();
    t.handler = (r) {
      if (r.method == 'POST') {
        final e = (jsonDecode(r.body!)['edits'] as List).single as Map;
        return jsonReply({
          'results': [
            {'op_id': e['op_id'], 'status': 'rejected', 'reason': 'day'},
          ],
          'habits': [],
        });
      }
      return jsonReply(overlayJson());
    };
    await c.setHabit(yesterday, HabitRow.food, 'yes');
    await c.flush();
    expect(c.hasPending, isFalse);
    expect(c.notSaved(yesterday, HabitRow.food), isTrue);
    expect(c.valueOf(yesterday, HabitRow.food), isNull);
  });

  test('a whole-body 422 drops the batch as not saved', () async {
    final t = serverLike(() => overlayJson());
    final c = makeController(t, dir);
    await c.open();
    t.handler = (r) =>
        r.method == 'POST' ? const OverlayReply(422) : jsonReply(overlayJson());
    await c.setHabit(yesterday, HabitRow.food, 'yes');
    await c.flush();
    expect(c.hasPending, isFalse);
    expect(c.notSaved(yesterday, HabitRow.food), isTrue);
  });

  test('stale drops the edit quietly', () async {
    final t = serverLike(() => overlayJson());
    final c = makeController(t, dir);
    await c.open();
    t.handler = (r) {
      if (r.method == 'POST') {
        final e = (jsonDecode(r.body!)['edits'] as List).single as Map;
        return jsonReply({
          'results': [
            {'op_id': e['op_id'], 'status': 'stale'},
          ],
          'habits': overlayJson()['habits'],
        });
      }
      return jsonReply(overlayJson());
    };
    await c.setHabit(yesterday, HabitRow.food, 'no');
    await c.flush();
    expect(c.hasPending, isFalse);
    expect(c.notSaved(yesterday, HabitRow.food), isFalse);
    // The server's own row shows again.
    expect(c.valueOf(yesterday, HabitRow.food), 'yes');
  });

  test('clearing a row makes it unanswered', () async {
    final t = serverLike(() => overlayJson());
    final c = makeController(t, dir);
    await c.open();
    expect(c.valueOf(yesterday, HabitRow.food), 'yes');
    await c.setHabit(yesterday, HabitRow.food, null);
    expect(c.valueOf(yesterday, HabitRow.food), isNull);
    expect(c.dayComplete(yesterday), isFalse);
  });

  test('days outside the editable window are refused locally', () async {
    final t = serverLike(() => overlayJson());
    final c = makeController(t, dir);
    await c.open();
    expect(
      await c.setHabit(DateTime(2026, 11, 12), HabitRow.food, 'yes'),
      isFalse,
    );
    expect(
      await c.setHabit(DateTime(2026, 11, 24), HabitRow.food, 'yes'),
      isFalse,
    );
    expect(c.hasPending, isFalse);
    expect(await c.setHabit(yesterday, HabitRow.alcohol, 'yes'), isFalse);
  });

  test('a v2 reply is no data and the UI stays hidden', () async {
    final t = serverLike(() => {...overlayJson(), 'v': 2});
    final c = makeController(t, dir);
    await c.open();
    expect(c.visible, isFalse);
  });

  test('switched off in the host: nothing is fetched or sent', () async {
    final t = serverLike(() => overlayJson());
    final c = makeController(t, dir)..enabled = false;
    await c.open();
    expect(t.sent, isEmpty);
    expect(c.visible, isFalse);
  });

  test('turnOff deletes the local file once the server said yes', () async {
    final t = serverLike(() => overlayJson());
    final c = makeController(t, dir);
    await c.open();
    await c.setHabit(yesterday, HabitRow.food, 'no');
    expect(await c.turnOff(), OverlayOutcome.ok);
    expect(t.to('POST', '/v1/overlay/habits'), hasLength(1)); // sent first
    expect(File('${dir.path}/overlay_state.json').existsSync(), isFalse);
    expect(c.visible, isFalse);
    expect(c.hasPending, isFalse);
  });

  test('turnOff stays on while an answer cannot be sent', () async {
    final t = serverLike(() => overlayJson());
    final c = makeController(t, dir);
    await c.open();
    final answer = t.handler!;
    t.handler = (r) =>
        r.path == '/v1/overlay/habits' ? const OverlayReply(503) : answer(r);
    await c.setHabit(yesterday, HabitRow.food, 'no');
    expect(await c.turnOff(), OverlayOutcome.retry);
    expect(t.to('POST', '/v1/overlay/off'), isEmpty);
    expect(c.enabled, isTrue);
    expect(c.valueOf(yesterday, HabitRow.food), 'no');
    // Deleting does not wait for it: the answer is to go anyway.
    expect(await c.deleteData(), OverlayOutcome.ok);
    expect(c.hasPending, isFalse);
    expect(c.enabled, isFalse);
  });

  test(
    'turnOff before the file was read still sends what waits in it',
    () async {
      final t = serverLike(() => overlayJson());
      final first = makeController(t, dir);
      await first.open();
      final answer = t.handler!;
      t.handler = (r) =>
          r.path == '/v1/overlay/habits' ? const OverlayReply(503) : answer(r);
      await first.setHabit(yesterday, HabitRow.food, 'no');
      first.dispose();

      final c = makeController(t, dir); // started again, not opened yet
      expect(c.loaded, isFalse);
      expect(await c.turnOff(), OverlayOutcome.retry);
      expect(File('${dir.path}/overlay_state.json').existsSync(), isTrue);
      t.handler = answer;
      t.sent.clear();
      expect(await c.turnOff(), OverlayOutcome.ok);
      expect(
        [for (final r in t.sent) r.path],
        ['/v1/overlay/habits', '/v1/overlay/off'],
      );
    },
  );

  test('turnOff keeps everything if the server did not answer', () async {
    final t = serverLike(() => overlayJson());
    final c = makeController(t, dir);
    await c.open();
    t.offline = true;
    expect(await c.turnOff(), OverlayOutcome.retry);
    expect(File('${dir.path}/overlay_state.json').existsSync(), isTrue);
    expect(c.enabled, isTrue);
  });

  test(
    'a cache from an earlier day derives the editable days from the phone',
    () async {
      final t = serverLike(() => overlayJson());
      final c = makeController(t, dir);
      await c.open();
      final later = makeController(t, dir, now: DateTime(2026, 11, 26, 9));
      await later.open();
      // Fetch again returns the old canned day, but the phone is on the 26th.
      expect(later.editableDays, [
        DateTime(2026, 11, 23),
        DateTime(2026, 11, 24),
        DateTime(2026, 11, 25),
      ]);
    },
  );

  test('a damaged file reads as empty', () async {
    File('${dir.path}/overlay_state.json').writeAsStringSync('{not json');
    final t = serverLike(() => overlayJson());
    final c = makeController(t, dir);
    await c.open();
    expect(c.visible, isTrue);
  });

  test(
    'a read still out when the switch goes off does not bring it back',
    () async {
      final gate = Completer<void>();
      final t = _GatedTransport(gate);
      t.handler = (r) => r.method == 'GET'
          ? jsonReply(overlayJson())
          : jsonReply({'status': 'off', 'data': 'kept'});
      final c = makeController(t, dir);
      await c.open(); // first GET passes (gate not armed)
      t.armed = true;
      final slowRead = c.refresh(); // blocked on the gate
      await Future<void>.delayed(Duration.zero);
      expect(await c.turnOff(), OverlayOutcome.ok);
      gate.complete();
      await slowRead;
      expect(c.visible, isFalse);
      expect(File('${dir.path}/overlay_state.json').existsSync(), isFalse);
    },
  );

  test('an unknown status backs off instead of spinning', () async {
    final t = serverLike(() => overlayJson());
    final waits = <Duration>[];
    final c = makeController(
      t,
      dir,
      timer: (d, run) {
        waits.add(d);
        return Timer(const Duration(days: 1), () {});
      },
    );
    await c.open();
    t.handler = (r) => r.method == 'POST'
        ? jsonReply({
            'results': [
              {
                'op_id': (jsonDecode(r.body!)['edits'] as List).first['op_id'],
                'status': 'weird',
              },
            ],
          })
        : jsonReply(overlayJson());
    await c.setHabit(yesterday, HabitRow.food, 'no');
    await c.flush();
    expect(t.to('POST', '/v1/overlay/habits'), hasLength(1));
    expect(waits, hasLength(1));
    expect(c.hasPending, isTrue);
  });
}

class _GatedTransport extends FakeTransport {
  _GatedTransport(this.gate);
  final Completer<void> gate;
  bool armed = false;

  @override
  Future<OverlayReply> send(OverlayRequest request) async {
    if (armed && request.method == 'GET') await gate.future;
    return super.send(request);
  }
}
