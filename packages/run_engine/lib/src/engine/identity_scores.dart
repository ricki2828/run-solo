import '../model/session_spec.dart';
import 'run_identity.dart';
import '../run_mode.dart';
import 'best_efforts.dart';
import 'effort_gate.dart';
import 'fitness_hero.dart';
import 'leaderboards.dart';
import 'live_plan.dart';
import 'predictor.dart' show PredictionSourceKind;
import 'trail_verdict.dart';

/// Stable identity readings built from verified run evidence, never a verdict.
/// A score is only shown when its lane has an eligible observation. We use
/// the strongest effort in a rolling six-week window, not the latest run;
/// ordinary easy days cannot abruptly lower an identity score. With nothing
/// in the window the last reading is kept and marked [IdentityScore.stale]:
/// a lane is empty only when it has never had qualifying evidence.
enum IdentityLane { aerobic, speed, mid, long }

class IdentityScore {
  const IdentityScore({
    required this.lane,
    required this.score,
    required this.vdot,
    required this.runId,
    required this.date,
    required this.source,
    required this.boardKey,
    this.changeVs6Weeks,
    this.priorVdot,
    this.priorSource,
    this.stale = false,
    this.uncertaintyPct = 0,
    double? paceVdot,
  }) : paceVdot = paceVdot ?? vdot;

  /// How far the true figure may now sit from a [stale] reading, plus or
  /// minus: [pctPerWeek] for each week (or part) past the six-week window, up
  /// to [maxPct]. 0 for a fresh reading.
  final int uncertaintyPct;
  static const int pctPerWeek = 2;
  static const int maxPct = 20;

  static int uncertaintyAt(DateTime measured, DateTime now) {
    final past = now.difference(measured).inDays - IdentityScores.window.inDays;
    final weeks = past <= 0 ? 1 : (past + 6) ~/ 7;
    return (weeks * pctPerWeek).clamp(pctPerWeek, maxPct);
  }

  /// Nothing qualified in the last six weeks: this is an older reading, to be
  /// shown as rough.
  final bool stale;

  final IdentityLane lane;
  final int score;

  /// Run-derived VDOT estimate underlying the app-specific 0-99 display.
  final double vdot;

  /// [vdot] on the race-table scale, for paces and plans: differs only when
  /// a Cooper test set the aerobic lane (its figure is on Cooper's scale,
  /// which reads the same effort several points higher).
  final double paceVdot;
  final int? changeVs6Weeks;

  /// The same lane's reading six weeks ago (VDOT and what set it), so a
  /// screen can compare in its own units; null when that window was empty.
  final double? priorVdot;
  final String? priorSource;
  final String runId;
  final DateTime date;
  final String source;
  final String? boardKey;
}

abstract final class IdentityScores {
  static const window = Duration(days: 42);

  /// VDOT is a capacity estimate, not a score. A bounded, deliberately broad
  /// display scale maps 20..80 VDOT to 20..99 with rounded integers; it is
  /// not a new VO2 estimate. Use the same mapping for all four lanes.
  static int displayScore(double vdot) =>
      (20 + (vdot - 20) * 79 / 60).round().clamp(0, 99);

  static Map<IdentityLane, IdentityScore> of(
    Iterable<LiveCandidate> runs, {
    required DateTime now,
    FitnessHero? hero,
    required EffortHr hr,
  }) {
    final out = <IdentityLane, IdentityScore>{};
    final all = runs.toList();
    final fresh = hero ?? FitnessHero.of(all, now: now, hr: hr);
    final aerobic = fresh ?? FitnessHero.latest(all, now: now, hr: hr);
    if (aerobic != null) {
      out[IdentityLane.aerobic] = IdentityScore(
        lane: IdentityLane.aerobic,
        score: displayScore(aerobic.vo2),
        vdot: aerobic.vo2,
        paceVdot: aerobic.raceVdot,
        changeVs6Weeks: aerobic.deltaVs6wks == null
            ? null
            : displayScore(aerobic.vo2) -
                  displayScore(aerobic.vo2 - aerobic.deltaVs6wks!),
        priorVdot: aerobic.deltaVs6wks == null
            ? null
            : aerobic.vo2 - aerobic.deltaVs6wks!,
        priorSource: aerobic.deltaVs6wks == null ? null : aerobic.sourceLabel,
        runId: aerobic.runId,
        date: aerobic.asOf,
        source: aerobic.sourceLabel,
        boardKey: aerobic.sourceLabel == 'Cooper test' ? 'cooper' : null,
        stale: fresh == null,
        uncertaintyPct: fresh == null
            ? IdentityScore.uncertaintyAt(aerobic.asOf, now)
            : 0,
      );
    }
    // MID: a Free, Laps, goal or event window is out when the VO2 effort gate
    // rules the run easy (an easy 5K jog is not a 5K standing). No HR and no
    // hard reading to compare with is no evidence either way: it stays.
    final midEasy = FitnessHero.easyByEvidenceWindows(all, hr: hr);
    for (final lane in [
      IdentityLane.speed,
      IdentityLane.mid,
      IdentityLane.long,
    ]) {
      final obs = <_Evidence>[];
      for (final c in all) {
        final input = c.input;
        // [now] is wall clock, so the run's date must be too.
        if (RunIdentity.localStart(
          input.date,
          input.utcOffsetMin,
        ).isAfter(now)) {
          continue;
        }
        void add(
          double metres,
          int milliseconds,
          String source,
          String? board, [
          double? grade,
        ]) {
          if (milliseconds <= 0) return;
          final adjusted = input
              .factorsFor(grade)
              .applyForScore(milliseconds.toDouble())
              .round();
          obs.add(
            _Evidence(
              input.runId,
              RunIdentity.localStart(input.date, input.utcOffsetMin),
              FitnessHero.vdot(metres, adjusted),
              source,
              board,
            ),
          );
        }

        final efforts = c.derived.bestEfforts;
        if (lane == IdentityLane.speed) {
          // SPEED unlocks only on a clean, verdict-grade interval session;
          // isolated GPS spikes in a Free run cannot unlock it.
          if (input.mode != RunMode.intervals || !input.verdictGrade) continue;
          for (final d in [BestEffortDistance.km1, BestEffortDistance.mile]) {
            if (efforts.efforts[d] case final e?) {
              add(
                d.metres,
                e.elapsedMs,
                d == BestEffortDistance.km1 ? '1K' : 'mile',
                d.key,
                e.gradeFactor,
              );
            }
          }
          if (input.headlineSecPerKm case final pace?) {
            if (pace > 0 && input.comparisonKey == ComparisonKey.norwegian4x4) {
              add(
                1000,
                (pace * 1000).round(),
                '4x4 work pace',
                input.comparisonKey,
                input.headlineGradeFactor,
              );
            }
          }
        } else if (lane == IdentityLane.mid) {
          // A real clean 5K/10K GPS window counts despite an INT mode pick.
          // The finder still rejects indoor/noisy tracks and cuts pauses,
          // recording gaps and GPS jumps (a 5K/10K goal run is bridged over
          // a short pause, and any 5K/10K over a GPS dropout of up to a
          // minute: see `BestEffortFinder.maxBridgedGpsGapMs`). Cooper is a 12-minute test. A Trail run counts
          // like it does for LONG: only with barometer elevation
          // ([BoardInput.trailMovingMs]), at the window's own hills factor
          // (True Pace), never at its hilly pace.
          if (input.mode == RunMode.cooper) continue;
          if (input.mode == RunMode.trail && input.trailMovingMs == null) {
            continue;
          }
          if (input.goalEased) continue;
          final gated =
              input.mode == RunMode.free ||
              input.mode == RunMode.laps ||
              (input.mode == RunMode.intervals &&
                  input.comparisonKey != null &&
                  (ComparisonKey.isGoal(input.comparisonKey!) ||
                      ComparisonKey.isParkrun(input.comparisonKey!)));
          final parkrunRun =
              input.mode == RunMode.intervals &&
              input.comparisonKey != null &&
              ComparisonKey.isParkrun(input.comparisonKey!);
          for (final d in [BestEffortDistance.k5, BestEffortDistance.k10]) {
            // An event run offers no 10K reading (its cool-down is open), so
            // the gate has nothing to say about that window either.
            if (parkrunRun && d == BestEffortDistance.k10) continue;
            if (gated &&
                midEasy.any(
                  (q) =>
                      q.$1 == input.runId &&
                      (d == BestEffortDistance.k5
                          ? q.$2 == PredictionSourceKind.bestEffort5k ||
                                q.$2 == PredictionSourceKind.parkrun
                          : q.$2 == PredictionSourceKind.bestEffort10k),
                )) {
              continue;
            }
            if (efforts.efforts[d] case final e?) {
              add(
                d.metres,
                e.elapsedMs,
                d == BestEffortDistance.k5 ? '5K' : '10K',
                d.key,
                e.gradeFactor,
              );
            }
          }
          // An event run with no GPS 5K window but 4.90 km or more on a clean
          // GPS run counts at its elapsed time, as on the 5K board.
          if (input.isEvent && efforts.efforts[BestEffortDistance.k5] == null) {
            final watch = Leaderboards.eventWatchS(input);
            if (watch != null) {
              add(
                5000,
                (watch * 1000).round(),
                '5K',
                BestEffortDistance.k5.key,
              );
            }
          }
        } else {
          // LONG: a Trail run of 15 km or more counts at its true pace (see
          // TrailScore), never at its hilly pace.
          if (input.mode == RunMode.trail) {
            final d = input.trailDistanceM, ms = input.trailMovingMs;
            if (d != null && ms != null && d >= 15000) {
              add(d, ms, TrailScore.longSource, null);
            }
            continue;
          }
          if (input.mode != RunMode.free &&
              input.mode != RunMode.laps &&
              !(input.mode == RunMode.intervals &&
                  ComparisonKey.isGoal(input.comparisonKey ?? ''))) {
            continue;
          }
          for (final d in [
            BestEffortDistance.half,
            BestEffortDistance.marathon,
          ]) {
            if (efforts.efforts[d] case final e?) {
              add(
                d.metres,
                e.elapsedMs,
                d == BestEffortDistance.half ? 'Half marathon' : 'Marathon',
                d.key,
                e.gradeFactor,
              );
            }
          }
          if ((input.mode == RunMode.free || input.mode == RunMode.laps) &&
              (efforts.wholeRunM ?? 0) >= 15000 &&
              efforts.wholeRunMs != null) {
            add(efforts.wholeRunM!, efforts.wholeRunMs!, '15K+ run', null);
          }
        }
      }
      _Evidence? best(DateTime from, DateTime to) {
        _Evidence? winner;
        for (final e in obs) {
          if (e.date.isBefore(from) || !e.date.isBefore(to)) continue;
          if (winner == null || e.vdot > winner.vdot) winner = e;
        }
        return winner;
      }

      var current = best(now.subtract(window), now);
      final stale = current == null;
      if (current == null) {
        DateTime? last;
        for (final e in obs) {
          if (!e.date.isBefore(now)) continue;
          if (last == null || e.date.isAfter(last)) last = e.date;
        }
        if (last != null) current = best(last.subtract(window), now);
      }
      if (current == null) continue;
      final prior = stale
          ? null
          : best(now.subtract(window * 2), now.subtract(window));
      out[lane] = IdentityScore(
        lane: lane,
        score: displayScore(current.vdot),
        vdot: current.vdot,
        changeVs6Weeks: prior == null
            ? null
            : displayScore(current.vdot) - displayScore(prior.vdot),
        priorVdot: prior?.vdot,
        priorSource: prior?.source,
        runId: current.runId,
        date: current.date,
        source: current.source,
        boardKey: current.boardKey,
        stale: stale,
        uncertaintyPct: stale
            ? IdentityScore.uncertaintyAt(current.date, now)
            : 0,
      );
    }
    return out;
  }
}

class _Evidence {
  const _Evidence(this.runId, this.date, this.vdot, this.source, this.boardKey);
  final String runId;
  final DateTime date;
  final double vdot;
  final String source;
  final String? boardKey;
}
