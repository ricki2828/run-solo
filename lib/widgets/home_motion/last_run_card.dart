/// Home's "Last run" card: the companion's run loop played once in the app's
/// light system. A GPS run draws its route on in its zone colours behind a
/// head dot; intervals raise their reps and a run without a map its splits;
/// the zone strip sweeps, the distance rises out of it and the figures lift
/// in. A best or a milestone the run earned lands last. Tap opens the run.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../../theme/lanes.dart';
import '../../theme/supreme.dart';
import '../../theme/theme.dart';
import '../section_card.dart';
import 'motion_kit.dart';

/// The picture beside the figures; null when the run has nothing honest to
/// draw (no GPS, no splits, no reps).
sealed class LastRunVisual {
  const LastRunVisual();
}

/// The route, each segment in the zone it was run in (or the run type's
/// colour without a heart rate).
class RouteVisual extends LastRunVisual {
  const RouteVisual(this.route, {required this.byZone});
  final RouteReplay route;
  final bool byZone;
}

/// One bar per rep or per km/mile, taller = faster, in its zone colour.
class PaceBarsVisual extends LastRunVisual {
  const PaceBarsVisual({
    required this.paces,
    required this.colors,
    required this.reps,
    this.avg,
  });
  final List<double?> paces;
  final List<Color> colors;
  final double? avg;

  /// Reps (an interval session) rather than splits.
  final bool reps;
}

/// The run's best on a board it now tops, against the one it beat.
class LastRunBest {
  const LastRunBest({
    required this.label,
    required this.oldText,
    required this.newText,
    required this.oldFraction,
    required this.newFraction,
  });

  /// "NEW BEST · 5K".
  final String label;
  final String oldText;
  final String newText;

  /// Bar lengths, the longer one 1: a quicker time is the shorter bar.
  final double oldFraction;
  final double newFraction;
}

/// A lifetime count the run crossed (the companion's milestone touch).
class LastRunMilestone {
  const LastRunMilestone({
    required this.value,
    required this.unit,
    required this.line,
  });
  final int value;

  /// "RUNS" or "KM".
  final String unit;
  final String line;
}

/// Everything the card shows, worked out before it is built (see
/// `buildLastRunStory`).
class LastRunStory {
  const LastRunStory({
    required this.runId,
    required this.kicker,
    required this.figure,
    required this.stats,
    required this.semantics,
    this.visual,
    this.loading = false,
    this.zoneSeconds,
    this.zoneColors = const [],
    this.best,
    this.milestone,
  });

  final String runId;

  /// "LAST RUN · THU 24 SEP".
  final String kicker;

  /// "6.00 km", or the time for a run with no distance.
  final String figure;

  /// "Free run", "40:00", "6:40/km".
  final List<String> stats;
  final String semantics;
  final LastRunVisual? visual;

  /// The run file is still being read: the picture's place is kept.
  final bool loading;

  /// Z1..Z5 seconds; null without a heart rate (or zones from a made-up max).
  final List<double>? zoneSeconds;
  final List<Color> zoneColors;
  final LastRunBest? best;
  final LastRunMilestone? milestone;
}

class LastRunCard extends StatelessWidget {
  const LastRunCard({super.key, required this.story, required this.onTap});

  final LastRunStory story;
  final VoidCallback onTap;

  static const double visualSize = 92;

  /// The figures, the strip, a best or a milestone.
  static const Duration duration = Duration(milliseconds: 1600);

  /// The route or the bars, from when the run file is read.
  static const Duration drawDuration = Duration(milliseconds: 1400);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final s = story;
    final showVisual = s.visual != null || s.loading;
    final radius = BorderRadius.circular(
      SupremeTheme.maybeOf(context) == null ? 14 : SupremeShapes.rMd,
    );
    return Semantics(
      button: true,
      label: s.semantics,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const ValueKey('home-last-run'),
          borderRadius: radius,
          onTap: onTap,
          child: RepaintBoundary(
            key: const ValueKey('last-run-frame'),
            child: ClipRRect(
              borderRadius: radius,
              child: SectionCard(
                child: PlayOnce(
                  // A new last run plays again; a rebuild never does.
                  key: ValueKey('last-run-${s.runId}'),
                  play: true,
                  duration: duration,
                  builder: (context, p) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          if (showVisual) ...[
                            _Visual(story: s, t: t),
                            const SizedBox(width: Space.x12),
                          ],
                          Expanded(
                            child: _Figures(story: s, p: p, t: t),
                          ),
                        ],
                      ),
                      if (s.zoneSeconds case final zs?) ...[
                        const SizedBox(height: Space.x12),
                        SizedBox(
                          key: const ValueKey('last-run-zones'),
                          height: 8,
                          child: CustomPaint(
                            painter: ZoneSweepPainter(
                              seconds: zs,
                              colors: s.zoneColors,
                              track: t.bgSunken,
                              t: seg(p, 0.1, 0.45),
                            ),
                          ),
                        ),
                      ],
                      if (s.best case final best?) ...[
                        const SizedBox(height: Space.x12),
                        _Best(best: best, p: p, t: t),
                      ],
                      if (s.milestone case final m?) ...[
                        const SizedBox(height: Space.x12),
                        _Milestone(milestone: m, p: p, t: t),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Visual extends StatelessWidget {
  const _Visual({required this.story, required this.t});
  final LastRunStory story;
  final RunSoloTokens t;

  @override
  Widget build(BuildContext context) {
    final visual = story.visual;
    return ClipRRect(
      borderRadius: BorderRadius.circular(SupremeShapes.rSm),
      child: Container(
        key: const ValueKey('last-run-visual'),
        width: LastRunCard.visualSize,
        height: LastRunCard.visualSize,
        color: t.bgSunken,
        padding: visual is PaceBarsVisual
            ? const EdgeInsets.fromLTRB(10, 14, 10, 10)
            : EdgeInsets.zero,
        child: visual == null
            ? null
            : PlayOnce(
                key: ValueKey('last-run-draw-${story.runId}'),
                play: true,
                duration: LastRunCard.drawDuration,
                builder: (context, p) => CustomPaint(
                  painter: switch (visual) {
                    RouteVisual(:final route) => RouteReplayPainter(
                      route: route,
                      t: p,
                      ground: t.lineHair,
                      head: t.inkPrimary,
                      headRing: t.bgRaised,
                    ),
                    PaceBarsVisual(:final paces, :final colors, :final avg) =>
                      PaceBarsPainter(
                        paces: paces,
                        colors: colors,
                        avg: avg,
                        avgColor: t.inkPrimary,
                        t: p,
                      ),
                  },
                ),
              ),
      ),
    );
  }
}

class _Figures extends StatelessWidget {
  const _Figures({required this.story, required this.p, required this.t});
  final LastRunStory story;
  final double p;
  final RunSoloTokens t;

  @override
  Widget build(BuildContext context) {
    final s = story;
    final stat = RunSoloType.body15.copyWith(color: t.inkSecondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          s.kicker,
          key: const ValueKey('last-run-kicker'),
          style: RunSoloType.kicker.copyWith(color: t.inkSecondary),
        ),
        const SizedBox(height: Space.x4),
        RiseReveal(
          p: seg(p, 0.25, 0.6),
          child: _FitFigure(
            s.figure,
            style: RunSoloType.display44.copyWith(color: t.inkPrimary),
          ),
        ),
        const SizedBox(height: Space.x4),
        Wrap(
          spacing: Space.x8,
          runSpacing: 2,
          children: [
            for (final (i, line) in s.stats.indexed)
              LiftIn(
                p: seg(p, 0.45 + i * 0.06, 0.75 + i * 0.06),
                child: Text(line, style: stat),
              ),
          ],
        ),
      ],
    );
  }
}

/// One line that shrinks to fit rather than wrap or clip.
class _FitFigure extends StatelessWidget {
  const _FitFigure(this.text, {required this.style});
  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final w = painter.width;
      painter.dispose();
      final fit = w <= box.maxWidth ? 1.0 : box.maxWidth / w;
      return Text(
        text,
        key: const ValueKey('last-run-figure'),
        maxLines: 1,
        softWrap: false,
        style: style.copyWith(fontSize: style.fontSize! * fit * 0.98),
      );
    },
  );
}

/// OLD BEST against TODAY as two bars, today's in the best colour, then the
/// burst behind it (loop.py `_pb`).
class _Best extends StatelessWidget {
  const _Best({required this.best, required this.p, required this.t});
  final LastRunBest best;
  final double p;
  final RunSoloTokens t;

  Widget _bar(
    String text,
    double fraction,
    Color color,
    double q, {
    bool burst = false,
  }) => Row(
    children: [
      Expanded(
        child: LayoutBuilder(
          builder: (context, box) => Align(
            alignment: Alignment.centerLeft,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: math.max(4.0, box.maxWidth * fraction * outCubic(q)),
                  height: 8,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                // The rings open from the end of today's bar.
                if (burst)
                  Positioned(
                    right: 0,
                    top: 4,
                    child: IgnorePointer(
                      child: CustomPaint(
                        size: Size.zero,
                        painter: BurstPainter(
                          t: p,
                          color: color,
                          centre: Alignment.center,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(width: Space.x8),
      Text(text, style: RunSoloType.label13.copyWith(color: t.inkPrimary)),
    ],
  );

  @override
  Widget build(BuildContext context) => Column(
    key: const ValueKey('last-run-best'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            best.label,
            style: RunSoloType.kicker.copyWith(
              color: t.accentArc,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: Space.x4),
          _bar(best.oldText, best.oldFraction, t.inkMuted, seg(p, 0.2, 0.55)),
          const SizedBox(height: Space.x4),
          _bar(
            best.newText,
            best.newFraction,
            t.accentArc,
            seg(p, 0.35, 0.7),
            burst: true,
          ),
        ],
      ),
    ],
  );
}

/// The count climbing as its ticks land (loop.py milestone), then its line.
class _Milestone extends StatelessWidget {
  const _Milestone({required this.milestone, required this.p, required this.t});
  final LastRunMilestone milestone;
  final double p;
  final RunSoloTokens t;

  @override
  Widget build(BuildContext context) {
    final q = seg(p, 0.2, 0.85);
    final count = q >= 1
        ? milestone.value
        : (milestone.value * (1 - math.pow(1 - q, 4))).round();
    final colour = t.laneFill(engine.IdentityLane.mid);
    return Column(
      key: const ValueKey('last-run-milestone'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '$count ${milestone.unit}',
                style: RunSoloType.heading19.copyWith(
                  color: t.laneText(engine.IdentityLane.mid),
                ),
              ),
              if (milestone.line.isNotEmpty)
                TextSpan(
                  text: '  ${milestone.line}',
                  style: RunSoloType.body15.copyWith(color: t.inkSecondary),
                ),
            ],
          ),
          semanticsLabel:
              '${milestone.value} ${milestone.unit}. '
              '${milestone.line}',
        ),
        const SizedBox(height: Space.x4),
        SizedBox(
          height: 8,
          child: CustomPaint(
            painter: TicksPainter(t: q, from: t.lineHair, to: colour),
          ),
        ),
      ],
    );
  }
}
