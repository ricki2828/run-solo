import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/hs_brief.dart';

class _Fake implements HsBriefTransport {
  _Fake(this.reply, {this.throws = false});
  final Map<Object?, Object?>? reply;
  final bool throws;
  @override
  Future<Map<Object?, Object?>?> fetch() async {
    if (throws) throw StateError('boom');
    return reply;
  }
}

Map<Object?, Object?> _full(Map<String, dynamic> fixture) =>
    ((fixture['cases'] as List).cast<Map<String, dynamic>>().firstWhere(
              (c) => c['name'] == 'full',
            )['reply']
            as Map)
        .cast<Object?, Object?>();

void main() {
  final fixture = jsonDecode(
    File('test/fixtures/readiness_brief_v1.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final cases = (fixture['cases'] as List).cast<Map<String, dynamic>>();
  final now = DateTime.fromMillisecondsSinceEpoch(
    (fixture['now'] as int) * 1000,
  );

  group('contract fixture', () {
    for (final c in cases) {
      final reply = (c['reply'] as Map).cast<Object?, Object?>();
      if (c['valid'] == true) {
        test('${c['name']}: accepted, stale=${c['stale']}', () {
          final b = parseHsBrief(reply);
          expect(b, isNotNull);
          expect(hsBriefStale(b!, now), c['stale']);
        });
      } else {
        test('${c['name']}: refused', () {
          expect(parseHsBrief(reply), isNull);
        });
      }
    }
  });

  test('full case keeps every field', () {
    final b = parseHsBrief(_full(fixture))!;
    expect(b.asOf, 1766096400);
    expect(b.deriveVersion, 142);
    expect(b.recoveryPct, 84);
    expect(b.hrvMs, 68.0);
    expect(b.hrvDeltaPct, 9.0);
    expect(b.sleepMin, 462);
    expect(b.sleepDebtMin, 20);
    expect(b.strainToday, 4.2);
    expect(b.strainLo, 13.0);
    expect(b.strainHi, 15.5);
    expect(b.illnessWatch, false);
    expect(b.maxHrUsed, 188);
    expect(b.restingHr, 52);
  });

  test('the score case keeps its day, number and change', () {
    final c = cases.firstWhere((c) => c['name'] == 'score_full');
    final b = parseHsBrief((c['reply'] as Map).cast<Object?, Object?>())!;
    expect((b.scoreDay, b.score, b.scoreDelta), ('2025-12-18', 71, -4));
  });

  group("only today's morning figures", () {
    final noon = DateTime(2025, 12, 18, 12);
    int at(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;
    Future<HsBrief?> read(DateTime asOf, String? day, DateTime now) =>
        HsBriefReader(
          transport: _Fake({
            'ok': true,
            'v': 1,
            'as_of': at(asOf),
            'derive_version': 142,
            'recovery_pct': 31,
            'sleep_min': 312,
            'strain_today': 4.0,
            'strain_lo': 5.0,
            'strain_hi': 8.0,
            'illness_watch': true,
            'max_hr_used': 188,
            if (day != null) 'readiness_day': day,
            'score_day': '2025-12-18',
            'score': 71,
          }),
          now: () => now,
        ).read();

    test('sent for today: all of it', () async {
      final b = (await read(noon, '2025-12-18', noon))!;
      expect((b.recoveryPct, b.strainHi, b.strainToday), (31, 8.0, 4.0));
      expect(hsBriefTakeItEasy(b), isTrue);
    });
    test("last night not settled: yesterday's advice is not given", () async {
      final b = (await read(noon, '2025-12-17', noon))!;
      expect(hsReadinessLine(b), isNull);
      expect(hsBriefTakeItEasy(b), isFalse);
      expect((b.sleepMin, b.strainLo, b.strainHi), (null, null, null));
      // What is not about that morning stays.
      expect((b.strainToday, b.maxHrUsed, b.score), (4.0, 188, 71));
    });
    test('after midnight neither the morning nor the day strain', () async {
      final late = DateTime(2025, 12, 18, 23);
      final next = DateTime(2025, 12, 19, 1);
      final b = (await read(late, '2025-12-18', next))!;
      expect((b.recoveryPct, b.strainToday), (null, null));
      expect(b.scoreDay, '2025-12-18');
    });
    test('an older Health Supreme: the day it was written', () async {
      expect((await read(noon, null, noon))!.recoveryPct, 31);
      final next = DateTime(2025, 12, 19, 1);
      final late = DateTime(2025, 12, 18, 23);
      expect((await read(late, null, next))!.recoveryPct, isNull);
    });
  });

  test('absent stays absent: never 0 or false', () {
    final b = parseHsBrief({
      'ok': true,
      'v': 1,
      'as_of': 1766096400,
      'derive_version': 142,
    })!;
    expect(b.recoveryPct, isNull);
    expect(b.illnessWatch, isNull);
    expect(b.sleepMin, isNull);
  });

  test('wrong types and non-finite numbers are refused', () {
    Map<Object?, Object?> with_(String k, Object v) => {
      'ok': true,
      'v': 1,
      'as_of': 1766096400,
      'derive_version': 142,
      k: v,
    };
    expect(parseHsBrief(with_('hrv_ms', double.nan)), isNull);
    expect(parseHsBrief(with_('hrv_ms', double.infinity)), isNull);
    expect(parseHsBrief(with_('recovery_pct', '84')), isNull);
    expect(parseHsBrief(with_('recovery_pct', 84.5)), isNull);
    expect(parseHsBrief(with_('illness_watch', 1)), isNull);
    expect(parseHsBrief(with_('sleep_min', -1)), isNull);
    expect(parseHsBrief(with_('hrv_ms', 0)), isNull);
    expect(parseHsBrief(with_('max_hr_used', 99)), isNull);
    expect(parseHsBrief(with_('resting_hr', 24)), isNull);
    expect(parseHsBrief(with_('strain_today', 21.5)), isNull);
    expect(parseHsBrief(with_('as_of', 5)), isNull);
  });

  test('resting HR must be below max HR: the boundary', () {
    Map<Object?, Object?> pair(int rest) => {
      'ok': true,
      'v': 1,
      'as_of': 1766096400,
      'derive_version': 142,
      'max_hr_used': 100,
      'resting_hr': rest,
    };
    expect(parseHsBrief(pair(99)), isNotNull);
    expect(parseHsBrief(pair(100)), isNull);
  });

  test('staleness edges: 18 h exactly is fresh, a second more is stale', () {
    HsBrief at(int asOf) =>
        parseHsBrief({'ok': true, 'v': 1, 'as_of': asOf, 'derive_version': 1})!;
    final n = now.millisecondsSinceEpoch ~/ 1000;
    expect(hsBriefStale(at(n - 64800), now), isFalse);
    expect(hsBriefStale(at(n - 64801), now), isTrue);
    expect(hsBriefStale(at(n + 300), now), isFalse);
    expect(hsBriefStale(at(n + 301), now), isTrue);
  });

  group('reader degrades silently', () {
    test('fresh brief comes back', () async {
      final r = HsBriefReader(transport: _Fake(_full(fixture)), now: () => now);
      expect((await r.read())?.recoveryPct, 84);
    });
    test('absent provider (null) -> null', () async {
      final r = HsBriefReader(transport: _Fake(null), now: () => now);
      expect(await r.read(), isNull);
    });
    test('transport throws -> null', () async {
      final r = HsBriefReader(
        transport: _Fake(null, throws: true),
        now: () => now,
      );
      expect(await r.read(), isNull);
    });
    test('rejected caller -> null', () async {
      final r = HsBriefReader(
        transport: _Fake({'ok': false, 'reason': 'caller'}),
        now: () => now,
      );
      expect(await r.read(), isNull);
    });
    test('stale -> null', () async {
      final stale = Map<Object?, Object?>.of(_full(fixture))
        ..['as_of'] = 1766031600;
      final r = HsBriefReader(transport: _Fake(stale), now: () => now);
      expect(await r.read(), isNull);
    });
  });

  group('readiness line', () {
    HsBrief b(Map<Object?, Object?> extra) => parseHsBrief({
      'ok': true,
      'v': 1,
      'as_of': 1766096400,
      'derive_version': 142,
      ...extra,
    })!;
    test('recovered: recovery, HRV up, sleep', () {
      final x = b({'recovery_pct': 84, 'hrv_delta_pct': 9.0, 'sleep_min': 462});
      expect(hsReadinessLine(x), 'Recovery 84%, HRV up 9%, slept 7h 42m');
      expect(hsBriefTakeItEasy(x), isFalse);
    });
    test('low recovery says take it easy', () {
      final x = b({'recovery_pct': 34, 'hrv_delta_pct': -12.0});
      expect(hsReadinessLine(x), 'Take it easy: recovery 34%, HRV down 12%');
      expect(hsBriefTakeItEasy(x), isTrue);
    });
    test('illness watch alone says take it easy', () {
      final x = b({'illness_watch': true});
      expect(hsReadinessLine(x), 'Take it easy: illness watch is on');
      expect(hsBriefTakeItEasy(x), isTrue);
    });
    test('illness watch keeps HRV and sleep when recovery is absent', () {
      final x = b({
        'illness_watch': true,
        'hrv_delta_pct': -8.0,
        'sleep_min': 300,
      });
      expect(
        hsReadinessLine(x),
        'Take it easy: HRV down 8%, slept 5h 00m, illness watch on',
      );
    });
    test('recovery 40 is not low; illness false is not shown', () {
      final x = b({'recovery_pct': 40, 'illness_watch': false});
      expect(hsReadinessLine(x), 'Recovery 40%');
      expect(hsBriefTakeItEasy(x), isFalse);
    });
    test('nothing to say -> null so the old line stays', () {
      expect(hsReadinessLine(b({})), isNull);
      expect(hsReadinessLine(b({'strain_today': 4.2})), isNull);
    });
  });
}
