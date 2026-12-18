import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/session_strain.dart';

/// Just after the fixture's `sent_at`, so only `future_scored_at` is skewed.
final DateTime fixtureNow = DateTime.fromMillisecondsSinceEpoch(
  1766044100 * 1000,
);

Map<String, Object?> base([Map<String, Object?> over = const {}]) => {
  'v': 1,
  'app': 'run',
  'id': 'run-0001-abcd',
  'start_ts': 1766040000,
  'end_ts': 1766043600,
  'strain': 11.4,
  'covered': 0.99,
  'avg_hr': 142,
  'final': true,
  'scored_at': 1766044000,
  'sent_at': 1766044001,
  ...over,
};

void main() {
  final fixture = jsonDecode(
    File('test/fixtures/session_strain_v1.json').readAsStringSync(),
  ) as Map<String, Object?>;
  final cases = (fixture['cases'] as List).cast<Map<String, Object?>>();

  group('contract fixture', () {
    test('has the cases', () => expect(cases.length, greaterThanOrEqualTo(12)));
    for (final c in cases) {
      final extras = (c['extras'] as Map).cast<String, Object?>();
      final valid = c['valid'] as bool;
      test('${c['name']} is ${valid ? 'accepted' : 'rejected'}', () {
        final reason = validateSessionStrainExtras(extras, now: fixtureNow);
        if (valid) {
          expect(reason, isNull);
        } else {
          expect(reason, isNotNull);
        }
      });
    }
  });

  group('receiver', () {
    test('a run payload decodes to its fields', () {
      final s = decodeSessionStrain(base(), now: fixtureNow)!;
      expect(s.id, 'run-0001-abcd');
      expect(s.strain, 11.4);
      expect(s.covered, 0.99);
      expect(s.avgHr, 142);
      expect(s.isFinal, isTrue);
      expect(s.scoredAt, 1766044000);
    });

    test('avg_hr is optional', () {
      final m = base()..remove('avg_hr');
      expect(decodeSessionStrain(m, now: fixtureNow)!.avgHr, isNull);
    });

    test('gym_final is contract-valid but not Run\'s', () {
      final m = base({'app': 'gym', 'id': 'gym-0001-abcd'});
      expect(validateSessionStrainExtras(m, now: fixtureNow), isNull);
      expect(decodeSessionStrain(m, now: fixtureNow), isNull);
    });

    test('-0.0 strain decodes to 0.0, never negative zero', () {
      final s = decodeSessionStrain(base({'strain': -0.0}), now: fixtureNow)!;
      expect(s.strain.isNegative, isFalse);
      expect(s.strain, 0.0);
    });

    test('a whole-number strain (JSON 9) is accepted', () {
      expect(
        decodeSessionStrain(base({'strain': 9}), now: fixtureNow),
        isNotNull,
      );
    });
  });

  group('bounds the fixture does not cover', () {
    final bad = <String, Map<String, Object?>>{
      'strain below 0': {'strain': -0.1},
      'strain NaN (a real double)': {'strain': double.nan},
      'strain infinity': {'strain': double.infinity},
      'covered above 1': {'covered': 1.01},
      'covered NaN': {'covered': double.nan},
      'covered as a string': {'covered': '0.9'},
      'avg_hr 29': {'avg_hr': 29},
      'avg_hr 251': {'avg_hr': 251},
      'avg_hr a double': {'avg_hr': 142.5},
      'id 7 chars': {'id': 'abcdefg'},
      'id 65 chars': {'id': 'a' * 65},
      'id with a slash': {'id': 'run-0001/abcd'},
      'app unknown': {'app': 'row'},
      'end equals start': {'end_ts': 1766040000},
      'longer than 24h': {
        'start_ts': 1766044000 - 24 * 3600 - 1,
        'end_ts': 1766044000,
      },
      'start in the future': {'start_ts': 1766044100 + 301},
      'end in the future': {'end_ts': 1766044100 + 301},
      'sent_at in the future': {'sent_at': 1766044100 + 301},
      'final as a string': {'final': 'true'},
      'v as a string': {'v': '1'},
      'v as a double 1.0': {'v': 1.0},
      'start_ts as a double': {'start_ts': 1766040000.5},
    };
    bad.forEach((name, over) {
      test('rejects $name', () {
        expect(
          validateSessionStrainExtras(base(over), now: fixtureNow),
          isNotNull,
        );
        expect(decodeSessionStrain(base(over), now: fixtureNow), isNull);
      });
    });

    final good = <String, Map<String, Object?>>{
      'covered exactly 0.8': {'covered': 0.8},
      'covered exactly 1': {'covered': 1.0},
      'strain exactly 0': {'strain': 0.0},
      'strain exactly 21': {'strain': 21.0},
      'avg_hr 30': {'avg_hr': 30},
      'avg_hr 250': {'avg_hr': 250},
      'id 8 chars': {'id': 'abcdefgh'},
      'id 64 chars': {'id': 'a-_' * 21 + 'a'},
      'exactly 24h long': {
        'start_ts': 1766044000 - 24 * 3600,
        'end_ts': 1766044000,
      },
      'sent_at at the skew edge': {'sent_at': 1766044100 + 300},
    };
    good.forEach((name, over) {
      test('accepts $name', () {
        expect(
          validateSessionStrainExtras(base(over), now: fixtureNow),
          isNull,
        );
      });
    });
  });
}
