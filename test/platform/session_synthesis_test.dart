import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/session_synthesis.dart';

/// After the fixture's last `sent_at`, so only skew cases below are skewed.
final DateTime fixtureNow = DateTime.fromMillisecondsSinceEpoch(
  1766044400 * 1000,
);

Map<String, Object?> base([Map<String, Object?> over = const {}]) => {
  'v': 1,
  'app': 'run',
  'id': 'run-0001-abcd',
  'start_ts': 1766040000,
  'end_ts': 1766043600,
  'strain': 11.4,
  'covered': 0.99,
  'final': true,
  'scored_at': 1766044200,
  'sent_at': 1766044201,
  ...over,
};

void main() {
  final fixture = jsonDecode(
    File('test/fixtures/session_synthesis_v1.json').readAsStringSync(),
  ) as Map<String, Object?>;
  final cases = (fixture['cases'] as List).cast<Map<String, Object?>>();
  final merges = (fixture['merge_cases'] as List).cast<Map<String, Object?>>();

  group('contract fixture', () {
    test('has the cases', () {
      expect(cases.length, greaterThanOrEqualTo(16));
      expect(merges.length, 5);
    });
    for (final c in cases) {
      final extras = (c['extras'] as Map).cast<String, Object?>();
      final valid = c['valid'] as bool;
      test('${c['name']} is ${valid ? 'accepted' : 'rejected'}', () {
        final reason = validateSessionSynthesisExtras(extras, now: fixtureNow);
        final decoded = decodeSessionSynthesis(extras, now: fixtureNow);
        if (valid) {
          expect(reason, isNull);
          expect(decoded, isNotNull);
        } else {
          expect(reason, isNotNull);
          expect(decoded, isNull);
        }
      });
    }

    for (final m in merges) {
      test('merge: ${m['name']}', () {
        final stored = (m['stored'] as Map).cast<String, Object?>();
        final incoming = (m['incoming'] as Map).cast<String, Object?>();
        final takes = synthesisReplaces(
          storedFinal: stored['final']! as bool,
          storedScoredAt: stored['scored_at']! as int,
          incomingFinal: incoming['final']! as bool,
          incomingScoredAt: incoming['scored_at']! as int,
        );
        expect(takes ? 'take_incoming' : 'keep_stored', m['result']);
      });
    }
  });

  group('decode', () {
    test('the full fixture case keeps every field', () {
      final full = (cases.first['extras'] as Map).cast<String, Object?>();
      final s = decodeSessionSynthesis(full, now: fixtureNow)!;
      expect(s.avgHr, 142);
      expect(s.maxHr, 171);
      expect(s.zoneS, [120, 900, 1800, 700, 80]);
      expect(s.hrr60Bpm, 28);
      expect(s.recoveryEtaH, 18);
      expect(s.isFinal, isTrue);
    });

    test('absent optionals stay null, never 0', () {
      final s = decodeSessionSynthesis(base(), now: fixtureNow)!;
      expect(s.avgHr, isNull);
      expect(s.maxHr, isNull);
      expect(s.zoneS, isNull);
      expect(s.hrr60Bpm, isNull);
      expect(s.recoveryEtaH, isNull);
    });

    test('-0.0 strain decodes to 0.0', () {
      final s = decodeSessionSynthesis(
        base({'strain': -0.0}),
        now: fixtureNow,
      )!;
      expect(s.strain.isNegative, isFalse);
    });
  });

  group('bounds the fixture does not cover', () {
    final bad = <String, Map<String, Object?>>{
      'avg_hr 29': {'avg_hr': 29},
      'avg_hr 251': {'avg_hr': 251},
      'avg_hr a double': {'avg_hr': 142.5},
      'max_hr 251': {'max_hr': 251},
      'hrr a string': {'hrr60_bpm': '28'},
      'hrr negative': {'hrr60_bpm': -1},
      'eta a double': {'recovery_eta_h': 18.5},
      'eta negative': {'recovery_eta_h': -1},
      'zones a string': {'zone_s': 'x'},
      'zones with a double': {
        'zone_s': [1, 2, 3, 4, 5.5],
      },
      'zones 6 long': {
        'zone_s': [1, 2, 3, 4, 5, 6],
      },
      'zone over a day': {
        'zone_s': [86401, 0, 0, 0, 0],
      },
      'v a string': {'v': '1'},
      'v a double': {'v': 1.0},
      'covered NaN': {'covered': double.nan},
      'strain NaN': {'strain': double.nan},
      'scored_at in the future': {'scored_at': 1766044400 + 301},
      'sent_at in the future': {'sent_at': 1766044400 + 301},
      'start in the future': {'start_ts': 1766044400 + 301},
      'longer than 24h': {
        'start_ts': 1766043600 - 24 * 3600 - 1,
        'end_ts': 1766043600,
      },
      'final a string': {'final': 'true'},
    };
    bad.forEach((name, over) {
      test('rejects $name', () {
        expect(
          validateSessionSynthesisExtras(base(over), now: fixtureNow),
          isNotNull,
        );
      });
    });

    final good = <String, Map<String, Object?>>{
      'zone sum exactly duration + 60': {
        'zone_s': [1000, 1000, 1000, 600, 60],
      },
      'hrr 0 and 120': {'hrr60_bpm': 0},
      'hrr 120': {'hrr60_bpm': 120},
      'eta 96': {'recovery_eta_h': 96},
      'max equals avg': {'avg_hr': 150, 'max_hr': 150},
      'sent_at at the skew edge': {'sent_at': 1766044400 + 300},
      'explicit null optional is absent': {'avg_hr': null},
    };
    good.forEach((name, over) {
      test('accepts $name', () {
        expect(
          validateSessionSynthesisExtras(base(over), now: fixtureNow),
          isNull,
        );
      });
    });

    test('zone sum one over duration + 60 is refused', () {
      expect(
        validateSessionSynthesisExtras(
          base({
            'zone_s': [1000, 1000, 1000, 600, 61],
          }),
          now: fixtureNow,
        ),
        isNotNull,
      );
    });
  });
}
