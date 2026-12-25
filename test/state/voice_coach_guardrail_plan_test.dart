import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/platform/hs_brief.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/state/voice_coach_plan.dart';

final DateTime now = DateTime.utc(2026, 12, 18, 9);
final int nowS = now.millisecondsSinceEpoch ~/ 1000;

HsBrief brief({
  int? recovery,
  bool? illness,
  int? maxHr,
  int? restingHr,
  double? strainHi,
  int ageS = 3600,
  String? day = '2026-12-18',
}) => HsBrief(
  asOf: nowS - ageS,
  deriveVersion: 1,
  recoveryPct: recovery,
  illnessWatch: illness,
  maxHrUsed: maxHr,
  restingHr: restingHr,
  strainLo: strainHi == null ? null : strainHi - 3,
  strainHi: strainHi,
  readinessDay: day,
);

engine.BlockSession session(engine.BlockKind kind) => engine.BlockSession(
  id: 'w1s1',
  week: 1,
  dayOffset: 0,
  role: engine.BlockRole.values.first,
  kind: kind,
  reason: 'test',
);

VoiceCoachConfig build({
  AppSettings settings = const AppSettings(),
  HsBrief? b,
  DateTime? at,
  engine.BlockSession? planned,
  bool warnedEasy = false,
  bool coachDayEasy = false,
  engine.HrZones? zones,
}) => VoiceCoachPlan.build(
  settings: settings,
  zones: zones ?? engine.HrZones.percentMax(190),
  planned: planned,
  warnedEasy: warnedEasy,
  brief: b,
  now: at ?? now,
  coachDayEasy: coachDayEasy,
);

void main() {
  group('recoveryGuardrail truth table', () {
    test('fires: recovery under 40', () {
      expect(build(b: brief(recovery: 39)).recoveryGuardrail, isTrue);
      expect(build(b: brief(recovery: 0)).recoveryGuardrail, isTrue);
    });
    test('does not fire at 40 or above', () {
      expect(build(b: brief(recovery: 40)).recoveryGuardrail, isNull);
      expect(build(b: brief(recovery: 80)).recoveryGuardrail, isNull);
    });
    test('fires on the illness watch whatever the recovery', () {
      expect(build(b: brief(illness: true)).recoveryGuardrail, isTrue);
      expect(
        build(b: brief(recovery: 90, illness: true)).recoveryGuardrail,
        isTrue,
      );
    });
    test('unknown is never yes: no recovery, illness false or absent', () {
      expect(build(b: brief()).recoveryGuardrail, isNull);
      expect(build(b: brief(illness: false)).recoveryGuardrail, isNull);
    });
    test('not on a plan easy run, a warned easy run, or a coach easy day', () {
      expect(
        build(
          b: brief(recovery: 10),
          planned: session(engine.BlockKind.easy),
        ).recoveryGuardrail,
        isNull,
      );
      expect(
        build(b: brief(recovery: 10), warnedEasy: true).recoveryGuardrail,
        isNull,
      );
      expect(
        build(b: brief(recovery: 10), coachDayEasy: true).recoveryGuardrail,
        isNull,
      );
    });
    test('does on a long run, a goal run or a free run', () {
      expect(
        build(
          b: brief(recovery: 10),
          planned: session(engine.BlockKind.long),
        ).recoveryGuardrail,
        isTrue,
      );
      expect(build(b: brief(recovery: 10)).recoveryGuardrail, isTrue);
    });
    test('agrees with Home: the same rule as hsBriefTakeItEasy', () {
      for (final r in [0, 33, 34, 39, 40, 80]) {
        for (final i in [null, true, false]) {
          final b = brief(recovery: r, illness: i);
          expect(
            build(b: b).recoveryGuardrail == true,
            hsBriefTakeItEasy(b),
            reason: 'recovery $r illness $i',
          );
        }
      }
    });
  });

  group('stale or absent brief is silent', () {
    test('no brief', () {
      final c = build(b: null);
      expect(c.recoveryGuardrail, isNull);
      expect(c.strainTargetHi, isNull);
    });
    test('older than 18 h', () {
      final c = build(b: brief(recovery: 10, ageS: 64800 + 1));
      expect(c.recoveryGuardrail, isNull);
    });
    test('exactly 18 h is still fresh, as the brief reader says', () {
      expect(
        build(b: brief(recovery: 10, ageS: 64800)).recoveryGuardrail,
        isTrue,
      );
    });
    test("yesterday's morning, freshly sent: no guardrail, no ceiling", () {
      HsBrief b(String day) =>
          brief(recovery: 10, illness: true, strainHi: 12, day: day);
      final today = build(b: b('2026-12-18'));
      expect(today.recoveryGuardrail, isTrue);
      expect(today.strainTargetHi, isNotNull);
      final old = build(b: b('2026-12-17'));
      expect(old.recoveryGuardrail, isNull);
      expect(old.strainTargetHi, isNull);
    });
    test('stamped in the future beyond the slack', () {
      expect(
        build(b: brief(recovery: 10, ageS: -301)).recoveryGuardrail,
        isNull,
      );
    });
    test('an unknown clock is no brief', () {
      final c = VoiceCoachPlan.build(
        settings: const AppSettings(),
        zones: engine.HrZones.percentMax(190),
        brief: brief(recovery: 10),
      );
      expect(c.recoveryGuardrail, isNull);
    });
    test('a brief that was fresh at read but is stale at Start is silent', () {
      final b = brief(recovery: 10, ageS: 64000);
      expect(build(b: b).recoveryGuardrail, isTrue);
      expect(
        build(b: b, at: now.add(const Duration(hours: 1))).recoveryGuardrail,
        isNull,
      );
    });
  });

  group('voice coaching off or minimal: nothing carried', () {
    for (final s in [
      const AppSettings(cues: false),
      const AppSettings(voiceCoaching: false),
      const AppSettings(coachingDetail: CoachingDetail.minimal),
    ]) {
      test('settings $s', () {
        final c = build(
          settings: s,
          b: brief(recovery: 5, illness: true, strainHi: 12, maxHr: 200),
        );
        expect(c.recoveryGuardrail, isNull);
        expect(c.strainTargetHi, isNull);
        expect(c.zoneBottomsBpm, isNull);
      });
    }
  });

  group('config absent: identical to today', () {
    test('no brief = the config it was before', () {
      final withNull = build(b: null);
      final before = VoiceCoachPlan.build(
        settings: const AppSettings(),
        zones: engine.HrZones.percentMax(190),
      );
      expect(withNull.encode(), before.encode());
    });
    test(
      'a brief with nothing to say changes nothing but the carried field',
      () {
        final base = build(b: null);
        final c = build(b: brief(recovery: 80));
        expect(c.recoveryGuardrail, isNull);
        expect(c.zoneBottomsBpm, base.zoneBottomsBpm);
        expect(c.plannedMaxZone, base.plannedMaxZone);
      },
    );
  });

  group('strain target', () {
    test('carried from the fresh brief', () {
      expect(build(b: brief(strainHi: 14.5)).strainTargetHi, 14.5);
    });
    test('absent when the brief has none', () {
      expect(build(b: brief(recovery: 70)).strainTargetHi, isNull);
    });
  });

  group('zones and HR caps stay exactly as today', () {
    test('a brief with max_hr_used and resting_hr changes no zone', () {
      final today = engine.HrZones.percentMax(190);
      final c = build(b: brief(maxHr: 200, restingHr: 50, recovery: 10));
      expect(c.zoneBottomsBpm, [
        for (var z = 2; z <= 5; z++) today.bottom(z).toDouble(),
      ]);
    });
  });
}
