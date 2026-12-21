import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/deep_links.dart';

void main() {
  group('runsupreme://start', () {
    test('plain start opens with nothing pre-filled', () {
      final l = parseRunLink('runsupreme://start')!;
      expect(l.workout, isNull);
      expect(l.hrCap, isNull);
      expect(l.strainCap, isNull);
      expect(l.fromHs, isFalse);
    });

    test('every valid param is kept', () {
      final l = parseRunLink(
        'runsupreme://start?workout=easy&hr_cap=145&strain_cap=12.5&source=hs',
      )!;
      expect(l.workout, RunWorkout.easy);
      expect(l.hrCap, 145);
      expect(l.strainCap, 12.5);
      expect(l.fromHs, isTrue);
    });

    test('each workout name', () {
      for (final w in RunWorkout.values) {
        expect(
          parseRunLink('runsupreme://start?workout=${w.name}')!.workout,
          w,
        );
      }
    });

    test('hr_cap clamps by ignoring out-of-range values', () {
      int? cap(String v) => parseRunLink('runsupreme://start?hr_cap=$v')!.hrCap;
      expect(cap('90'), 90);
      expect(cap('220'), 220);
      expect(cap('89'), isNull);
      expect(cap('221'), isNull);
      expect(cap('-5'), isNull);
      expect(cap('1e2'), isNull);
      expect(cap('145.5'), isNull);
      expect(cap('abc'), isNull);
      expect(cap(''), isNull);
      expect(cap('99999999999999999999'), isNull);
    });

    test('strain_cap clamps by ignoring out-of-range values', () {
      double? cap(String v) =>
          parseRunLink('runsupreme://start?strain_cap=$v')!.strainCap;
      expect(cap('0'), 0);
      expect(cap('21'), 21);
      expect(cap('21.1'), isNull);
      expect(cap('-1'), isNull);
      expect(cap('NaN'), isNull);
      expect(cap('Infinity'), isNull);
      expect(cap('1e1'), isNull);
      expect(cap('x'), isNull);
    });

    test('unknown workout and source are ignored, rest still used', () {
      final l = parseRunLink(
        'runsupreme://start?workout=marathon&source=evil&hr_cap=150',
      )!;
      expect(l.workout, isNull);
      expect(l.fromHs, isFalse);
      expect(l.hrCap, 150);
    });

    test('case matters for values; repeated params are ignored', () {
      expect(parseRunLink('runsupreme://start?workout=EASY')!.workout, isNull);
      final l = parseRunLink('runsupreme://start?hr_cap=100&hr_cap=200')!;
      expect(l.hrCap, isNull);
    });

    test('unknown extra params are ignored', () {
      final l = parseRunLink('runsupreme://start?go=1&autostart=true')!;
      expect(l.workout, isNull);
    });
  });

  group('hostile links are ignored', () {
    for (final raw in <String?>[
      null,
      '',
      'not a url',
      'https://start',
      'http://runsupreme/start',
      'runsupreme://record',
      'runsupreme://startx',
      'runsupreme://start/extra',
      'runsupreme://evil@start',
      'runsupreme://start:8080',
      'runsupreme:start',
      'runsupreme:///start',
      'healthsupreme://start',
      'javascript:alert(1)',
      'runsupreme://start?workout=easy#frag',
    ]) {
      test('$raw', () {
        expect(parseRunLink(raw), isNull);
      });
    }

    test('malformed percent-encoding is ignored and never throws', () {
      for (final q in ['x=%', 'x=%ZZ', 'workout=%E0%A4%A', '%=1', 'hr_cap=%']) {
        expect(() => parseRunLink('runsupreme://start?$q'), returnsNormally);
        expect(parseRunLink('runsupreme://start?$q'), isNull);
      }
      // Valid hex but not UTF-8: may decode or be refused; must not throw.
      expect(() => parseRunLink('runsupreme://start?x=%FF'), returnsNormally);
    });

    test('very long link', () {
      expect(parseRunLink('runsupreme://start?x=${'a' * 5000}'), isNull);
    });
  });

  group('healthsupreme:// builders', () {
    test('session id is validated', () {
      expect(healthSessionLink('abcd1234'), 'healthsupreme://session/abcd1234');
      expect(
        healthSessionLink('A1b2_C3-d4'),
        'healthsupreme://session/A1b2_C3-d4',
      );
      expect(healthSessionLink('short'), isNull);
      expect(healthSessionLink('a' * 65), isNull);
      expect(healthSessionLink('abcd 1234'), isNull);
      expect(healthSessionLink('abcd/1234'), isNull);
      expect(healthSessionLink('abcd1234?x=1'), isNull);
      expect(healthSessionLink(''), isNull);
    });

    test('today and trajectory', () {
      expect(healthTodayLink(), 'healthsupreme://today');
      expect(healthTrajectoryLink(), 'healthsupreme://trajectory');
      expect(
        healthTrajectoryLink(pillar: 'faster'),
        'healthsupreme://trajectory?pillar=faster',
      );
      expect(
        healthTrajectoryLink(pillar: 'fitter'),
        'healthsupreme://trajectory?pillar=fitter',
      );
      expect(
        healthTrajectoryLink(pillar: 'healthier'),
        'healthsupreme://trajectory?pillar=healthier',
      );
      expect(
        healthTrajectoryLink(pillar: 'evil&x=1'),
        'healthsupreme://trajectory',
      );
    });
  });

  group('start note', () {
    test('says what the link asked for, nothing about starting', () {
      final l = parseRunLink(
        'runsupreme://start?workout=easy&hr_cap=145&strain_cap=12.5&source=hs',
      )!;
      expect(
        runLinkNote(l),
        'Link: easy run, keep HR under 145, strain under 12.5.',
      );
      expect(
        runLinkNote(parseRunLink('runsupreme://start?strain_cap=12')!),
        'Link: strain under 12.',
      );
    });

    test('no note when the link carries nothing valid', () {
      expect(runLinkNote(parseRunLink('runsupreme://start?hr_cap=5')!), isNull);
    });
  });
}
