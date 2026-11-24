import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:supreme_overlay/supreme_overlay.dart';
import 'package:supreme_overlay/src/util/uuid.dart';

void main() {
  final t0 = DateTime.utc(2026, 11, 24, 8);

  test('a newer local edit replaces the queued one for the same row', () {
    final ob = OverlayOutbox();
    final a = ob.enqueue('2026-11-23', HabitRow.food, 'yes', t0);
    final b = ob.enqueue(
      '2026-11-23',
      HabitRow.food,
      'no',
      t0.add(const Duration(seconds: 5)),
    );
    ob.enqueue('2026-11-23', HabitRow.sleep, 'yes', t0);
    expect(ob.length, 2);
    expect(ob.edit('2026-11-23', HabitRow.food)!.opId, b.opId);
    expect(a.opId, isNot(b.opId));
  });

  test('applied and stale drop the edit; rejected marks not saved', () {
    final ob = OverlayOutbox();
    final a = ob.enqueue('2026-11-23', HabitRow.food, 'yes', t0);
    final b = ob.enqueue('2026-11-23', HabitRow.sleep, 'no', t0);
    final c = ob.enqueue('2026-11-12', HabitRow.alcohol, 'few', t0);
    ob.settle(a.opId, 'applied');
    ob.settle(b.opId, 'stale');
    ob.settle(c.opId, 'rejected');
    expect(ob.isEmpty, isTrue);
    expect(ob.notSaved('2026-11-12', HabitRow.alcohol), isTrue);
    expect(ob.notSaved('2026-11-23', HabitRow.food), isFalse);
    // A new edit for that row clears the "not saved" mark.
    ob.enqueue('2026-11-12', HabitRow.alcohol, 'none', t0);
    expect(ob.notSaved('2026-11-12', HabitRow.alcohol), isFalse);
  });

  test('an edit replaced mid-flight is not dropped by the old answer', () {
    final ob = OverlayOutbox();
    final old = ob.enqueue('2026-11-23', HabitRow.food, 'yes', t0);
    ob.enqueue('2026-11-23', HabitRow.food, 'no', t0);
    ob.settle(old.opId, 'applied');
    expect(ob.edit('2026-11-23', HabitRow.food)!.value, 'no');
  });

  test('a clear is a queued null', () {
    final ob = OverlayOutbox();
    final e = ob.enqueue('2026-11-23', HabitRow.food, null, t0);
    expect(e.toWire()['value'], isNull);
    expect(OverlayOutbox.fromJson({'outbox': ob.toJson()}).length, 1);
  });

  test('batch is oldest first, at most 20', () {
    final ob = OverlayOutbox();
    for (var i = 0; i < 25; i++) {
      ob.enqueue(
        '2026-11-${(i % 9) + 10}',
        HabitRow.values[i % 3],
        i % 3 == 2 ? 'few' : 'yes',
        t0.add(Duration(seconds: i)),
      );
    }
    expect(ob.batch().length, lessThanOrEqualTo(20));
    final times = ob.batch().map((e) => e.editedAt).toList();
    expect([...times]..sort(), times);
  });

  test('edits older than 7 days are dropped', () {
    final ob = OverlayOutbox();
    ob.enqueue(
      '2026-11-10',
      HabitRow.food,
      'yes',
      t0.subtract(const Duration(days: 8)),
    );
    ob.enqueue(
      '2026-11-23',
      HabitRow.food,
      'yes',
      t0.subtract(const Duration(days: 6)),
    );
    expect(ob.prune(t0), 1);
    expect(ob.length, 1);
  });

  test('json round trip keeps edits and not-saved marks', () {
    final ob = OverlayOutbox();
    ob.enqueue('2026-11-23', HabitRow.food, 'yes', t0);
    final c = ob.enqueue('2026-11-12', HabitRow.sleep, 'no', t0);
    ob.settle(c.opId, 'rejected');
    final back = OverlayOutbox.fromJson({'outbox': ob.toJson()});
    expect(back.length, 1);
    expect(back.notSaved('2026-11-12', HabitRow.sleep), isTrue);
  });

  test('backoff: 30 s doubling to a 1 h cap, reset on success', () {
    final b = OverlayBackoff();
    final waits = [for (var i = 0; i < 10; i++) b.failed()];
    expect(waits.first, const Duration(seconds: 30));
    expect(waits[1], const Duration(seconds: 60));
    expect(waits[2], const Duration(minutes: 2));
    expect(waits.last, const Duration(hours: 1));
    for (var i = 0; i < 100; i++) {
      expect(b.failed(), const Duration(hours: 1));
    }
    b.succeeded();
    expect(b.failed(), const Duration(seconds: 30));
  });

  test('uuid4 has the right shape and varies', () {
    final r = Random(7);
    final a = uuid4(r), b = uuid4(r);
    final re = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    );
    expect(a, matches(re));
    expect(a, isNot(b));
    // Fits the server's op_id rule: 8..64 of [A-Za-z0-9-].
    expect(a, matches(RegExp(r'^[A-Za-z0-9-]{8,64}$')));
  });
}
