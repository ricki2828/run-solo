import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIcons;

import 'package:supreme_visuals/supreme_visuals.dart'
    show FirstVisible, PlayOnce, barRise, entranceDuration, motionStill;

import '../../state/progress_snapshot.dart';
import '../../theme/hero_colour.dart';
import '../../theme/ledger_tokens.dart';
import '../../theme/pack_look.dart';
import '../../theme/theme.dart';
import 'block_chip.dart';

/// The age-band bars with the "you" bar picked out, slowest bin first. Pure
/// paint: no text, so a share card can put its own words around it.
/// [youBin] null draws the crowd alone (day one, no pack yet).
class PackHistogram extends StatelessWidget {
  const PackHistogram({
    super.key,
    required this.bins,
    this.youBin,
    this.height = 64,
    this.crowd = PackLook.crowdBar,
    this.you = PackLook.youBar,
    this.rise = false,
  });

  final List<double> bins;
  final int? youBin;
  final double height;
  final Color crowd;
  final Color you;

  /// The bars rise once, left to right, when first shown (Home's pack
  /// card); reduced motion shows them risen. Off for a share card, which is
  /// one still.
  final bool rise;

  /// The same bell the fixtures use, for the state with no pack yet.
  static final List<double> placeholder = [
    for (var i = 0; i < 20; i++) 1 / (1 + (i - 9.5) * (i - 9.5) / 12),
  ];

  @override
  Widget build(BuildContext context) {
    if (!rise || motionStill(context)) return _bars(1);
    // Rises when first in view (the card can sit below the fold).
    return FirstVisible(
      builder: (context, seen) => PlayOnce(
        play: seen,
        duration: entranceDuration,
        builder: (context, t) => _bars(t),
      ),
    );
  }

  Widget _bars(double t) => SizedBox(
    height: height,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (var i = 0; i < bins.length; i++) ...[
          if (i > 0) const SizedBox(width: 3),
          Expanded(
            child: FractionallySizedBox(
              heightFactor:
                  bins[i].clamp(0.06, 1.0) * barRise(t, i, bins.length),
              alignment: Alignment.bottomCenter,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: i == youBin ? you : crowd,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ],
      ],
    ),
  );
}

/// "M40-49" -> ("men", "40-49"); null when it is not that shape.
({String who, String ages})? _bandWords(String band) {
  final m = RegExp(r'^([MF])(\d+-\d+)$').firstMatch(band);
  if (m == null) return null;
  return (who: m.group(1) == 'F' ? 'women' : 'men', ages: m.group(2)!);
}

/// The pack card: where you sit in your age-band pack, from published
/// norms, with the calibrating level and age grade underneath. With no pack
/// yet it invites the first run instead of showing an empty chart.
class PackHero extends StatelessWidget {
  const PackHero({
    super.key,
    required this.level,
    required this.runCount,
    this.pack,
    this.needsProfile = false,
    this.noNorms = false,
    this.needsBirthYear = false,
    this.onAddProfile,
    this.slowerLabel = 'Slower',
    this.fasterLabel = 'Faster',
    this.compact = false,
    this.loaded = true,
  });

  /// False until the runs are read: no day-one art on a guess.
  final bool loaded;

  final CalibratedLevel level;
  final PackStanding? pack;
  final int runCount;

  /// The runner has runs but no sex or birth year, so no pack can be worked
  /// out. The hero says so and [onAddProfile] opens the profile.
  final bool needsProfile;

  /// The saved sex has no published norms (prefer not to say), so no pack
  /// exists for this profile whatever else is added. Says so once, no nag.
  final bool noNorms;

  /// With [noNorms], the birth year is still missing: the one fix on offer.
  final bool needsBirthYear;
  final VoidCallback? onAddProfile;

  /// The axis words under the histogram, plain strings so a share card or a
  /// translated build can swap them.
  final String slowerLabel;
  final String fasterLabel;

  /// Short phones: smaller statement, no sub line once there is a pack, and
  /// a 56 dp strip, so the next session shows in the first screen (UI
  /// review 24-Oct #5). The full hero stays on taller screens.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = pack;
    final words = p == null ? null : _bandWords(p.band);
    final n = p?.fasterThanInTen.clamp(0, 9);
    final String eyebrow;
    final String big;
    final String sub;
    final showAdd =
        p == null && runCount > 0 && (noNorms ? needsBirthYear : needsProfile);
    if (p == null && noNorms && runCount > 0) {
      eyebrow = 'YOUR AGE-BAND PACK';
      big = 'NO PACK FOR\nTHIS PROFILE';
      sub =
          "Pack comparisons use published men's and women's norms, so "
          "there's no pack for this profile.";
    } else if (p == null && needsProfile && runCount > 0) {
      eyebrow = 'YOUR AGE-BAND PACK';
      big = 'ADD YOUR\nAGE BAND';
      sub =
          'Add your age and sex to see where your runs put you in the pack. '
          'It stays on your phone.';
    } else if (p == null && runCount > 0) {
      eyebrow = 'YOUR AGE-BAND PACK';
      big = 'ALMOST\nIN THE PACK';
      sub =
          'Easy runs do not place you. A hard effort does: a 5K, a Cooper '
          'test or hard intervals. Nothing leaves your phone.';
    } else if (p == null) {
      eyebrow = 'YOUR AGE-BAND PACK';
      big = 'FIND\nYOUR PACK';
      sub =
          'One hard run puts you in the pack for your age, worked out from '
          'published norms. Nothing leaves your phone.';
    } else if (n == 0) {
      eyebrow = '${p.band} 5K PACK THIS WEEK';
      big = 'EVERY RUN\nMOVES YOU UP';
      sub = 'You are just starting out. Same boat as most of the pack.';
    } else {
      eyebrow = '${p.band} 5K PACK THIS WEEK';
      big = 'FASTER THAN\n$n IN 10';
      final base = words == null
          ? 'of your age band, from published norms.'
          : '${words.who} aged ${words.ages}, from published norms.';
      sub = p.source == null
          ? base
          : '$base Set by your ${p.source}, not an easy run.';
    }
    final stats = <String>[
      if (level.level > 0) 'LEVEL ${level.level}',
      if (level.ageGradePct != null) 'AGE GRADE ${level.ageGradePct!.round()}%',
    ];
    final moved = level.levelMonthAgo == null || runCount == 0
        ? null
        : level.level - level.levelMonthAgo!;
    final showSub = !compact || p == null;
    return Semantics(
      container: true,
      label: '$eyebrow. ${big.replaceAll('\n', ' ')}. $sub',
      child: Container(
        key: const ValueKey('pack-hero'),
        width: double.infinity,
        padding: const EdgeInsets.all(Ledger.cardPad),
        decoration: BoxDecoration(
          color: HeroColour.violet,
          borderRadius: BorderRadius.circular(Ledger.radiusCard),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Day one: the mascot, not a card of empty chart words.
            if (loaded && p == null && runCount == 0) ...[
              Image.asset(
                'assets/art/run_mascot_ready.webp',
                key: const ValueKey('pack-mascot'),
                width: 96,
                height: 96,
                excludeFromSemantics: true,
              ),
              const SizedBox(height: Space.x8),
            ],
            Row(
              children: [
                Expanded(
                  child: Text(
                    eyebrow,
                    // Wraps rather than truncates at 1.3 text beside the chip.
                    maxLines: 2,
                    style: RunSoloType.kicker.copyWith(
                      color: PackLook.onViolet,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (level.calibrating && runCount > 0)
                  const BlockChip(
                    label: 'CALIBRATING',
                    fill: PackLook.onViolet,
                    ink: PackLook.violet,
                  ),
              ],
            ),
            const SizedBox(height: Space.x8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  // Shrinks (never wraps mid-word or runs under the ring) at
                  // large text sizes.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      big,
                      key: const ValueKey('pack-hero-big'),
                      style:
                          (compact
                                  ? RunSoloType.title28
                                  : RunSoloType.display44)
                              .copyWith(color: PackLook.onViolet),
                    ),
                  ),
                ),
                // Only a real standing gets the ring.
                if (n != null && n > 0) ...[
                  const SizedBox(width: Space.x12),
                  PackRing(tenths: n, size: compact ? 72 : 88),
                ],
              ],
            ),
            if (showSub) ...[
              const SizedBox(height: Space.x8),
              Text(
                sub,
                style: RunSoloType.body15.copyWith(
                  color: PackLook.onVioletSoft,
                ),
              ),
            ],
            if (moved != null) ...[
              const SizedBox(height: Space.x12),
              _Delta(moved: moved),
            ],
            if (showAdd) ...[
              const SizedBox(height: Space.x12),
              Align(
                alignment: Alignment.centerLeft,
                child: InkWell(
                  key: const ValueKey('pack-hero-add-profile'),
                  onTap: onAddProfile,
                  borderRadius: BorderRadius.circular(Radii.pill),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 48),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: Space.x16),
                    decoration: BoxDecoration(
                      color: PackLook.onViolet,
                      borderRadius: BorderRadius.circular(Radii.pill),
                    ),
                    child: Text(
                      noNorms ? 'Add your birth year' : 'Add your age band',
                      style: RunSoloType.body15.copyWith(
                        color: PackLook.violet,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ],
            SizedBox(height: compact ? Space.x12 : Space.x16),
            Container(
              padding: EdgeInsets.all(compact ? Space.x8 : Space.x12),
              decoration: BoxDecoration(
                color: HeroColour.panel,
                borderRadius: BorderRadius.circular(Radii.card),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PackHistogram(
                    bins: p?.histogram ?? PackHistogram.placeholder,
                    youBin: p?.youBin,
                    crowd: HeroColour.mark,
                    you: HeroColour.lime,
                    height: compact ? 56 : 64,
                    // Only real data rises; the placeholder bell just sits.
                    rise: p != null,
                  ),
                  SizedBox(height: compact ? Space.x4 : Space.x8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (final s in [slowerLabel, fasterLabel])
                        Text(
                          s,
                          style: RunSoloType.label13.copyWith(
                            color: PackLook.onViolet,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            if (stats.isNotEmpty || level.calibrating) ...[
              const SizedBox(height: Space.x12),
              Wrap(
                spacing: Space.x8,
                runSpacing: Space.x8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final s in stats)
                    BlockChip(
                      label: s,
                      fill: PackLook.onViolet,
                      ink: PackLook.violet,
                    ),
                ],
              ),
              if (level.calibrating && runCount > 0 && !compact) ...[
                const SizedBox(height: Space.x8),
                Text(
                  level.runsToSettle > 0
                      ? 'Still settling. ${level.runsToSettle} more '
                            '${level.runsToSettle == 1 ? 'run' : 'runs'} or one '
                            'hard effort locks it in.'
                      : 'Still settling. One hard effort locks it in.',
                  style: RunSoloType.label13.copyWith(
                    color: PackLook.onVioletSoft,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

/// "6/10" in a ring: [tenths] of the way round in white on a faint track,
/// the figure in the middle. Decorative: the card's semantics already say it.
class PackRing extends StatelessWidget {
  const PackRing({super.key, required this.tenths, this.size = 88});

  final int tenths;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      key: const ValueKey('pack-ring'),
      dimension: size,
      child: CustomPaint(
        painter: _RingPainter(tenths / 10),
        child: Center(
          child: Text(
            '$tenths/10',
            // Sized to the ring, not to the text setting.
            textScaler: TextScaler.noScaling,
            style: RunSoloType.title28.copyWith(
              color: PackLook.onViolet,
              fontSize: size * 0.3,
            ),
          ),
        ),
      ),
    ),
  );
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.fraction);
  final double fraction;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.1;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, 2 * math.pi, false, paint..color = HeroColour.rail);
    canvas.drawArc(
      rect,
      -math.pi / 2,
      2 * math.pi * fraction,
      false,
      paint..color = PackLook.onViolet,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.fraction != fraction;
}

/// The month's move, above the pack: up is loud in the AEROBIC lane colour
/// (the pack's lane), holding is a quiet outline, down is calm and never
/// red, with the way back in the same line.
class _Delta extends StatelessWidget {
  const _Delta({required this.moved});

  final int moved;

  @override
  Widget build(BuildContext context) {
    final up = moved > 0;
    // Lime and ink on the violet field (14.8:1); the old lane green with white
    // type was 3.38:1.
    final fill = up
        ? HeroColour.lime
        : moved == 0
        ? Colors.transparent
        : HeroColour.panel;
    final ink = up ? HeroColour.onLime : PackLook.onViolet;
    final String label;
    if (up) {
      label = 'UP $moved ${moved == 1 ? 'LEVEL' : 'LEVELS'} IN 4 WEEKS';
    } else if (moved == 0) {
      label = 'HOLDING STEADY OVER 4 WEEKS';
    } else {
      label = 'DOWN ${-moved} ${moved == -1 ? 'LEVEL' : 'LEVELS'} IN 4 WEEKS';
    }
    final pill = Container(
      key: const ValueKey('pack-hero-delta'),
      padding: const EdgeInsets.symmetric(
        horizontal: Space.x12,
        vertical: Space.x8,
      ),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(Radii.pill),
        border: moved == 0
            ? Border.all(color: HeroColour.mark, width: 2)
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (up) ...[
            LaneIcon(LaneIcons.up, size: 16, color: ink),
            const SizedBox(width: Space.x4),
          ],
          Flexible(
            child: Text(
              label,
              style: RunSoloType.label13.copyWith(
                color: ink,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.4,
              ),
            ),
          ),
        ],
      ),
    );
    if (moved >= 0) return pill;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        pill,
        const SizedBox(height: Space.x4),
        Text(
          'Faster recent runs raise it.',
          style: RunSoloType.label13.copyWith(color: PackLook.onVioletSoft),
        ),
      ],
    );
  }
}
