import 'package:flutter_test/flutter_test.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'fixtures.dart';

void main() {
  test('parses a full reply and ignores unknown keys', () {
    final s = OverlaySnapshot.parse(
      overlayJson(healthAge: healthAgeJson(), why: const []),
    )!;
    expect(s.today, DateTime(2026, 11, 24));
    expect(s.editableDays, [
      DateTime(2026, 11, 21),
      DateTime(2026, 11, 22),
      DateTime(2026, 11, 23),
    ]);
    expect(s.week!.slots, hasLength(7));
    expect(s.week!.slots.first.state, SlotState.done);
    expect(s.week!.slots[4].kind, SlotKind.raceSim);
    expect(s.valueOf('2026-11-21', HabitRow.alcohol), 'lot');
    expect(s.healthAge!.value, 41.2);
    expect(s.healthAge!.factors, hasLength(6));
    expect(s.healthAge!.factors.last.status, FactorStatus.missing);
  });

  test('progress: absent, null and a score are three different things', () {
    final old = OverlaySnapshot.parse(overlayJson())!;
    expect((old.hasProgress, old.progress), (false, null));
    final none = OverlaySnapshot.parse({...overlayJson(), 'progress': null})!;
    expect((none.hasProgress, none.progress), (true, null));
    final s = OverlaySnapshot.parse({
      ...overlayJson(),
      'progress': {'day': '2026-11-24', 'score': null, 'delta': null},
    })!;
    expect(s.progress!.day, DateTime(2026, 11, 24));
    expect((s.progress!.score, s.progress!.delta), (null, null));
    expect(ProgressScore.fromJson({'score': 70}), isNull);
    expect(
      ProgressScore.fromJson({'day': '2026-11-24', 'score': 101})!.score,
      isNull,
    );
  });

  test('v other than 1 is no data', () {
    expect(OverlaySnapshot.parse({...overlayJson(), 'v': 2}), isNull);
    expect(OverlaySnapshot.parse({...overlayJson()}..remove('v')), isNull);
    expect(OverlaySnapshot.parse('nope'), isNull);
    expect(OverlaySnapshot.parse(null), isNull);
  });

  test('cleared and null rows read as unanswered', () {
    final s = OverlaySnapshot.parse(
      overlayJson(
        habits: [
          h('2026-11-23', 'food', null),
          h('2026-11-23', 'sleep', 'cleared'),
          h('2026-11-23', 'alcohol', 'a-lot-of-wine'),
        ],
      ),
    )!;
    for (final r in HabitRow.values) {
      expect(s.valueOf('2026-11-23', r), isNull);
    }
  });

  test('an unknown row, kind or state does not break the parse', () {
    final s = OverlaySnapshot.parse(
      overlayJson(
        habits: [
          h('2026-11-23', 'mood', 'yes'),
          h('2026-11-23', 'food', 'yes'),
        ],
        week: {
          'monday': '2026-11-23',
          'source': 'default',
          'slots': [
            slot('a1', '2026-11-23', 'swim', 'Swim', '30 min', 'paused'),
            {'slot_id': 'bad'},
          ],
        },
      ),
    )!;
    expect(s.habits, hasLength(1));
    expect(s.week!.slots.single.kind, SlotKind.other);
    expect(s.week!.slots.single.state, SlotState.planned);
  });

  test('a null health_age and a null offset', () {
    final s = OverlaySnapshot.parse(
      overlayJson(why: const ['need_vo2', 'need_answers']),
    )!;
    expect(s.healthAge, isNull);
    expect(s.why, ['need_vo2', 'need_answers']);
    final h2 = HealthAge.fromJson(healthAgeJson(value: null))!;
    expect(h2.value, isNull);
    expect(h2.offsetY, -2.8);
    expect(h2.hasNumber, isTrue);
  });

  test('days: parse, words, no overflow', () {
    expect(parseDay('2026-02-30'), isNull);
    expect(parseDay('2026-11-24'), DateTime(2026, 11, 24));
    expect(dayWords(DateTime(2026, 11, 24)), 'Tue 24 Nov');
    expect(dayKey(addDays(DateTime(2026, 12, 31), 1)), '2027-01-01');
  });
}
