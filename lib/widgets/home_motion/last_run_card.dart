/// Home's "Last run" card: the companion's run loop played once in the app's
/// light system. A GPS run draws its route on in its zone colours behind a
/// head dot; intervals raise their reps and a run without a map its splits;
/// the zone strip sweeps, the distance rises out of it and the figures lift
/// in. A best or a milestone the run earned lands last. Tap opens the run.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;

import '../../state/history_store.dart' show RunSummary;
import '../../theme/hero_colour.dart';
import '../../theme/ledger_tokens.dart';
import '../../theme/supreme.dart';
import '../../theme/theme.dart';
import '../../theme/zones.dart';
import '../run_type_color.dart';
import 'motion_kit.dart';

/// The picture beside the figures; null when the run has nothing honest to
/// draw (no GPS, no splits, no reps). Worked out in a background isolate,
/// so it holds plain numbers: a zone is 1..5, 0 when unknown (drawn in the
/// run type's colour); the card picks the colours.
sealed class LastRunVisual {
  const LastRunVisual();
}

/// The route, unit-free (x east, y south), each segment in the zone it was
/// run in.
class RouteVisual extends LastRunVisual {
  RouteVisual({
    required this.points,
    required this.zones,
    required this.byZone,
  });
  final List<Offset> points;

  /// One per segment (`points[i]` to `points[i + 1]`).
  final List<int> zones;
  final bool byZone;

  RouteReplay? _replay;
  List<Color>? _colors;

  /// The replay in [colors] (one per segment); its fitted paths are kept
  /// while the colours stay the same.
  RouteReplay replayIn(List<Color> colors) {
    if (_replay == null || !listEquals(colors, _colors)) {
      _colors = colors;
      _replay = RouteReplay(points, colors);
    }
    return _replay!;
  }
}

/// One bar per rep or per km/mile, taller = faster, in its zone colour.
class PaceBarsVisual extends LastRunVisual {
  const PaceBarsVisual({
    required this.paces,
    required this.zones,
    required this.reps,
    this.avg,
  });
  final List<double?> paces;
  final List<int> zones;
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
    required this.from,
    required this.unit,
    required this.line,
  });
  final int value;

  /// Where the count starts climbing: the total before this run.
  final int from;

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
    required this.kickerShort,
    required this.figure,
    required this.stats,
    required this.semantics,
    required this.run,
    this.slot = false,
    this.visual,
    this.loading = false,
    this.zoneSeconds,
    this.best,
    this.milestone,
  });

  final String runId;

  /// The run (its type's colour draws a picture without zones).
  final RunSummary run;

  /// "LAST RUN · THU 24 SEP".
  final String kicker;

  /// "LAST RUN · 24 SEP", when [kicker] would wrap.
  final String kickerShort;

  /// The card keeps a place for a picture (decided from the index row, so
  /// reading the file never changes the card's shape).
  final bool slot;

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
  final LastRunBest? best;
  final LastRunMilestone? milestone;
}

class LastRunCard extends StatelessWidget {
  const LastRunCard({
    super.key,
    required this.story,
    required this.onTap,
    this.onMilestone,
  });

  final LastRunStory story;
  final VoidCallback onTap;

  /// Tapping the milestone line opens it full screen; null leaves it plain
  /// (a tap then opens the run).
  final VoidCallback? onMilestone;

  static const double visualSize = 92;

  /// The figures, the strip, a best or a milestone.
  static const Duration duration = Duration(milliseconds: 1600);

  /// The route or the bars, from when the run file is read.
  static const Duration drawDuration = Duration(milliseconds: 1400);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final s = story;
    final showVisual = s.slot;
    final zoneColors = [
      for (var z = 1; z <= 5; z++)
        HrZones.distribution(z, Theme.of(context).brightness),
    ];
    final radius = BorderRadius.circular(
      SupremeTheme.maybeOf(context) == null ? 14 : SupremeShapes.rMd,
    );
    return Semantics(
      button: true,
      label: s.semantics,
      excludeSemantics: true,
      onTap: onTap,
      customSemanticsActions: {
        if (onMilestone != null && s.milestone != null)
          const CustomSemanticsAction(label: 'Open milestone'): onMilestone!,
      },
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
              child: _CalmCard(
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
                        Container(
                          key: const ValueKey('last-run-zones'),
                          height: 8,
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: CustomPaint(
                            painter: ZoneSweepPainter(
                              seconds: zs,
                              colors: zoneColors,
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
                        _Milestone(
                          milestone: m,
                          p: p,
                          t: t,
                          onOpen: onMilestone,
                        ),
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
    final plain = runTypeColor(story.run, t);
    final brightness = Theme.of(context).brightness;
    List<Color> colorsOf(List<int> zones) => [
      for (final z in zones)
        z == 0 ? plain : HrZones.distribution(z, brightness),
    ];
    return ClipRRect(
      borderRadius: BorderRadius.circular(SupremeShapes.rSm),
      child: Container(
        key: const ValueKey('last-run-visual'),
        width: LastRunCard.visualSize,
        height: LastRunCard.visualSize,
        // White, so the zone and run-type colours read as designed; the
        // hairline is the picture's edge on the white card.
        decoration: BoxDecoration(
          color: t.bgRaised,
          borderRadius: BorderRadius.circular(SupremeShapes.rSm),
          border: Border.all(color: t.lineHair),
        ),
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
                    final RouteVisual route => RouteReplayPainter(
                      route: route.replayIn(colorsOf(route.zones)),
                      t: p,
                      ground: t.lineHair,
                      head: t.inkPrimary,
                      headRing: t.bgRaised,
                    ),
                    PaceBarsVisual(:final paces, :final zones, :final avg) =>
                      PaceBarsPainter(
                        paces: paces,
                        colors: colorsOf(zones),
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
        _FitKicker([
          s.kicker,
          s.kickerShort,
        ], style: RunSoloType.kicker.copyWith(color: t.inkSecondary)),
        const SizedBox(height: Space.x4),
        RiseReveal(
          p: seg(p, 0.25, 0.6),
          child: _FitFigure(
            s.figure,
            style: RunSoloType.display44.copyWith(color: HeroColour.teal),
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

/// The first of [texts] that fits on one line; the last one ellipsised
/// when none does (large text on a narrow phone).
class _FitKicker extends StatelessWidget {
  const _FitKicker(this.texts, {required this.style});
  final List<String> texts;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scaler = MediaQuery.textScalerOf(context);
      var pick = texts.last;
      for (final text in texts) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
          maxLines: 1,
        )..layout();
        final fits = painter.width <= box.maxWidth;
        painter.dispose();
        if (fits) {
          pick = text;
          break;
        }
      }
      // The shortest at large text beside a picture: a touch smaller, so the
      // date is never cut.
      return FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          pick,
          key: const ValueKey('last-run-kicker'),
          maxLines: 1,
          softWrap: false,
          style: style,
        ),
      );
    },
  );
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
              color: t.inkPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: Space.x4),
          _bar(best.oldText, best.oldFraction, t.inkMuted, seg(p, 0.2, 0.55)),
          const SizedBox(height: Space.x4),
          _bar(
            best.newText,
            best.newFraction,
            HeroColour.teal,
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
  const _Milestone({
    required this.milestone,
    required this.p,
    required this.t,
    this.onOpen,
  });
  final LastRunMilestone milestone;
  final VoidCallback? onOpen;
  final double p;
  final RunSoloTokens t;

  @override
  Widget build(BuildContext context) {
    final q = seg(p, 0.2, 0.85);
    // From the total before this run, never from 0.
    final from = milestone.from;
    final count = q >= 1
        ? milestone.value
        : (from + (milestone.value - from) * (1 - math.pow(1 - q, 4))).round();
    const colour = HeroColour.teal;
    final body = Column(
      key: const ValueKey('last-run-milestone'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '$count ${milestone.unit}',
                style: RunSoloType.heading19.copyWith(color: colour),
              ),
              if (milestone.line.isNotEmpty)
                TextSpan(
                  text: '  ${milestone.line}',
                  style: RunSoloType.body15.copyWith(color: t.inkPrimary),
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
    final open = onOpen;
    return open == null
        ? body
        : Semantics(
            button: true,
            label: 'Open milestone',
            child: InkWell(
              key: const ValueKey('last-run-milestone-open'),
              onTap: open,
              child: body,
            ),
          );
  }
}

/// A calm white card, as every card under the hero (29-Dec design review: one
/// full colour field a screen, the next session's). What is done keeps its
/// teal in the run's figure.
class _CalmCard extends StatelessWidget {
  const _CalmCard({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Container(
      key: const ValueKey('last-run-card'),
      width: double.infinity,
      padding: const EdgeInsets.all(Ledger.cardPad),
      decoration: BoxDecoration(
        color: t.bgRaised,
        border:
            SupremeTheme.cardBorder(context) ?? Border.all(color: t.lineHair),
        borderRadius: BorderRadius.circular(SupremeShapes.rMd),
      ),
      child: child,
    );
  }
}
