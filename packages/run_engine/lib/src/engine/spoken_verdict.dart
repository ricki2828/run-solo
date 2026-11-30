import '../model/verdict.dart';
import 'goal.dart';
import 'trail_verdict.dart';

/// The verdict as the voice says it at the end of a run: the result screen's
/// own headline in sentence case (FASTER becomes "Faster."), so what is said
/// always matches what is shown. Nothing here judges; a run with no verdict
/// returns null and the summary speaks its stats alone. Plain, casual, no em
/// dashes (TTS reads the text).
abstract final class SpokenVerdict {
  /// A 4x4 (or any intervals session): the headline, plus "New best ..." when
  /// the verdict itself flags a 365-day best. [sessionName] is how the voice
  /// names the session ("Norwegian 4x4").
  static String? ofSession(Verdict? v, {String? sessionName}) {
    if (v == null) return null;
    switch (v.headline) {
      case VerdictHeadline.noVerdict:
      case VerdictHeadline.indoorRun:
        return null;
      case VerdictHeadline.faster:
      case VerdictHeadline.holding:
      case VerdictHeadline.slower:
      case VerdictHeadline.noRealChange:
      case VerdictHeadline.baselineSet:
        final head = _sentence(v.headline.text);
        if (!v.bestIn365Days) return head;
        return '$head New best${sessionName == null ? '' : ' $sessionName'}.';
    }
  }

  /// A Trail run: on the same trail it names the gap ("Faster on this trail,
  /// 2 minutes 10 quicker than last time."); on true pace, or with a
  /// baseline, just the headline.
  static String? ofTrail(TrailResult r) {
    if (r.basis == TrailBasis.none) return null;
    final delta = r.deltaSec;
    if (r.basis == TrailBasis.sameTrail && delta != null) {
      final gap = gapWords(delta.abs().round());
      final diff = r.distanceDiffM;
      // Same rule as the verdict lines: a different length is said out loud
      // so a gap is never mistaken for distance.
      final note = diff != null && r.differentLength
          ? ' It was ${diff < 0 ? 'shorter' : 'longer'} than last time, so '
                'that is on pace.'
          : '';
      switch (r.tone) {
        case TrailTone.faster:
          return 'Faster on this trail, $gap quicker than last time.$note';
        case TrailTone.slower:
          return 'Slower on this trail, $gap slower than last time.$note';
        case TrailTone.same:
        case TrailTone.baseline:
        case TrailTone.none:
          return 'No real change.$note';
      }
    }
    return _sentence(r.headline);
  }

  /// A distance goal that was not reached says how far short it fell:
  /// "0.9 k short of your 8 k goal." (under 100 m: "40 metres short of your
  /// 8 k goal."; with miles, under 0.1 mile: "130 feet short of your
  /// goal."). Null for a reached goal (the in-run line already said it), a
  /// time goal (its result line is the distance it covered) or no goal.
  static String? ofGoal(GoalResult? g, {bool miles = false}) {
    if (g == null || g.reached || g.kind != GoalKind.distance) return null;
    final shortM = g.target - g.stoppedAtM;
    if (shortM <= 0) return null;
    final per = miles ? 1609.344 : 1000.0;
    String dist(double m) {
      final tenths = (m / per * 10).round();
      final n = '${tenths ~/ 10}${tenths % 10 == 0 ? '' : '.${tenths % 10}'}';
      if (!miles) return '$n k';
      return '$n ${tenths == 10 ? 'mile' : 'miles'}';
    }

    // Under a tenth of the unit it is metres, or with miles feet rounded to
    // 10 (as Kotlin `SummaryWords.distance` says it).
    final String gap;
    if (!miles && shortM < 100) {
      gap = '${((shortM / 10).round() * 10).clamp(10, 90)} metres';
    } else if (miles && shortM < per / 10) {
      final ft = ((shortM * 3.28084 / 10).round() * 10).clamp(10, 530);
      gap = '$ft feet';
    } else {
      gap = dist(shortM);
    }
    final goal = miles ? 'goal' : '${dist(g.target.toDouble())} goal';
    return '$gap short of your $goal.';
  }

  /// Whole seconds as the voice says a gap: "17 seconds", "2 minutes 17",
  /// "1 minute" (the same rule as Kotlin `CueWords.gap`).
  static String gapWords(int seconds) {
    final s = seconds.abs();
    if (s < 60) return s == 1 ? '1 second' : '$s seconds';
    final m = s ~/ 60;
    final rest = s % 60;
    final mins = m == 1 ? '1 minute' : '$m minutes';
    return rest == 0 ? mins : '$mins $rest';
  }

  static String _sentence(String caps) {
    final lower = caps.toLowerCase();
    return '${lower[0].toUpperCase()}${lower.substring(1)}.';
  }
}
