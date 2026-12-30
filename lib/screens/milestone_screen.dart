import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIcons;
import 'package:supreme_visuals/supreme_visuals.dart'
    show Odometer, PlayOnce, inOutCubic, motionStill, outBack, outCubic, seg;

import '../share/share_card.dart';
import '../share/share_card_sheet.dart';
import '../theme/caps_text.dart';
import '../theme/ledger_tokens.dart';
import '../theme/supreme.dart';
import '../theme/theme.dart';
import '../widgets/home_motion/last_run_card.dart' show LastRunMilestone;

const Color _paper = Ledger.bg;
const Color _ink = Ledger.text;
const Color _blue = SupremePalette.run;
const Color _dark = SupremePalette.beatGround;
const Color _darkBlue = SupremePalette.beatBlue;

/// The whole move, once: the dark beat, the dot opening into a ring, the
/// number rolling, the dark clearing.
const Duration _total = Duration(milliseconds: 1300);

const _months = [
  'JAN',
  'FEB',
  'MAR',
  'APR',
  'MAY',
  'JUN',
  'JUL',
  'AUG',
  'SEP',
  'OCT',
  'NOV',
  'DEC',
];
const _days = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];

/// 1000 -> "1,000".
String groupThousands(int n) {
  final s = n.abs().toString();
  final b = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// "SAT 5 DEC".
String milestoneDate(DateTime d) =>
    '${_days[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';

/// Shows [milestone], the lifetime mark the run on [ranOn] took past, full
/// screen. Opened from Home's last run card.
Future<void> showMilestone(
  BuildContext context,
  LastRunMilestone milestone,
  DateTime ranOn,
) => Navigator.of(context).push<void>(
  PageRouteBuilder<void>(
    opaque: true,
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (_, _, _) =>
        MilestoneScreen(milestone: milestone, ranOn: ranOn),
    transitionsBuilder: (_, a, _, child) =>
        FadeTransition(opacity: a, child: child),
  ),
);

/// A big number that reads clearly: a dot opens into a ring on a dark
/// ground, the number rolls up inside it, and the dark sweeps out to paper.
/// It rests on that last frame. With reduced motion it simply appears. The
/// figure is the real lifetime mark the run crossed
/// ([LastRunMilestone], from `milestoneOf`), nothing made up.
class MilestoneScreen extends StatelessWidget {
  const MilestoneScreen({
    super.key,
    required this.milestone,
    required this.ranOn,
    this.onShare,
  });

  final LastRunMilestone milestone;

  /// When the run that crossed it started (local).
  final DateTime ranOn;

  /// Overrides the share flow (tests).
  final void Function(MomentCardData card)? onShare;

  bool get _km => milestone.unit == 'KM';

  String get _figure => groupThousands(milestone.value);

  void _share(BuildContext context) {
    final card = MomentCardData(
      eyebrow: 'MILESTONE',
      big: '$_figure ${milestone.unit}',
      detail: milestone.line.isEmpty ? 'Lifetime' : milestone.line,
      colour: _blue,
    );
    if (onShare != null) return onShare!(card);
    showShareCardSheet(context, data: card);
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final still = motionStill(context);
    Widget stage(double t) => _Stage(
      milestone: milestone,
      figure: _figure,
      ranOn: ranOn,
      verb: _km ? 'PASSED' : 'REACHED',
      t: t,
      top: pad.top,
      bottom: pad.bottom,
      onShare: () => _share(context),
    );
    return Scaffold(
      key: const ValueKey('milestone'),
      backgroundColor: _paper,
      body: still
          ? stage(1)
          : PlayOnce(
              play: true,
              duration: _total,
              builder: (context, t) => stage(t),
            ),
    );
  }
}

class _Stage extends StatelessWidget {
  const _Stage({
    required this.milestone,
    required this.figure,
    required this.ranOn,
    required this.verb,
    required this.t,
    required this.top,
    required this.bottom,
    required this.onShare,
  });

  final LastRunMilestone milestone;
  final String figure;
  final DateTime ranOn;
  final String verb;
  final double t;
  final double top;
  final double bottom;
  final VoidCallback onShare;

  static const double _header = 64;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth, h = box.maxHeight;
        final scale = MediaQuery.textScalerOf(context).scale(1);
        // The ring: as wide as the screen allows, leaving room below for the
        // line and the buttons on a short phone.
        final r = math.max(
          60.0,
          math.min(0.46 * w, (h - top - bottom - _header - 210 * scale) / 2),
        );
        final cy = top + _header + r + 8;
        final centre = Offset(w / 2, cy);
        final detailsTop = cy + r + 12;
        final rest = seg(t, 0.85, 1.0);
        return Stack(
          children: [
            // Ring's pale disc, under the number.
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _DiscPainter(centre: centre, radius: r, t: t),
                ),
              ),
            ),
            // The number, inside the ring: its width never beyond the ring.
            Positioned(
              left: centre.dx - r * 0.86,
              width: r * 1.72,
              top: centre.dy - r,
              height: r * 2,
              child: Opacity(
                opacity: seg(t, 0.2, 0.4),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Odometer(
                        figure,
                        key: const ValueKey('milestone-big'),
                        play: t >= 0.2,
                        semanticLabel:
                            '$figure ${milestone.unit == 'KM' ? 'kilometres' : 'runs'}',
                        style: RunSoloType.display96.copyWith(
                          fontSize: 150,
                          height: 0.95,
                          color: _ink,
                        ),
                      ),
                      Text(
                        milestone.unit,
                        key: const ValueKey('milestone-unit'),
                        style: RunSoloType.display44.copyWith(color: _blue),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              left: Space.screenGutter,
              right: Space.screenGutter,
              top: detailsTop,
              bottom: bottom + Space.x16,
              child: Opacity(
                opacity: rest,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (milestone.line.isNotEmpty)
                              Text(
                                milestone.line,
                                key: const ValueKey('milestone-line'),
                                style: RunSoloType.heading26.copyWith(
                                  color: _ink,
                                ),
                              ),
                            const SizedBox(height: Space.x8),
                            Text(
                              'LIFETIME · $verb ON ${milestoneDate(ranOn)}',
                              key: const ValueKey('milestone-date'),
                              style: RunSoloType.kicker.copyWith(
                                color: Ledger.text2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: Space.x12),
                    FilledButton(
                      key: const ValueKey('milestone-share'),
                      style: FilledButton.styleFrom(
                        backgroundColor: _blue,
                        foregroundColor: SupremePalette.beatWhite,
                        minimumSize: const Size.fromHeight(56),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            Ledger.radiusButton,
                          ),
                        ),
                        textStyle: RunSoloType.title28.copyWith(fontSize: 22),
                      ),
                      onPressed: onShare,
                      child: const CapsText('Share milestone'),
                    ),
                    TextButton(
                      key: const ValueKey('milestone-done'),
                      onPressed: () => Navigator.of(context).maybePop(),
                      child: const Text('Done'),
                    ),
                  ],
                ),
              ),
            ),
            // The dark beat and the dot's ring, over everything: it clears
            // to nothing by the end.
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _DarkBeatPainter(centre: centre, radius: r, t: t),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: top,
              height: _header,
              child: _Header(rest: rest),
            ),
            Positioned(
              left: Space.screenGutter,
              top: top + _header,
              child: Opacity(
                opacity: rest,
                child: DecoratedBox(
                  key: const ValueKey('milestone-new'),
                  decoration: BoxDecoration(
                    color: _ink,
                    borderRadius: BorderRadius.circular(Radii.pill),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: Space.x12,
                      vertical: Space.x4,
                    ),
                    child: Text(
                      'NEW',
                      style: RunSoloType.micro11.copyWith(
                        color: SupremePalette.beatWhite,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.rest});
  final double rest;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: Space.screenGutter, right: Space.x4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            'MILESTONE',
            style: RunSoloType.kicker.copyWith(
              color: Color.lerp(
                SupremePalette.beatMuted,
                Ledger.text2,
                seg(rest, 0, 1),
              ),
            ),
          ),
        ),
        IconButton(
          key: const ValueKey('milestone-close'),
          tooltip: 'Close',
          icon: LaneIcon(
            LaneIcons.close,
            color: Color.lerp(SupremePalette.beatWhite, _ink, rest),
          ),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ],
    ),
  );
}

/// Where the opening is at progress [t]: the dot opens into a ring of
/// [radius] over 0.10 to 0.50, and from 0.55 the dark clears outward from
/// that ring, past the screen's far corner, by 0.85.
double _ringAt(double t, double radius) {
  const dot = 7.0;
  final open = inOutCubic(seg(t, 0.10, 0.50));
  return dot + (radius - dot) * open;
}

double _holeAt(double t, double radius, double far) {
  final clear = outCubic(seg(t, 0.55, 0.85));
  return _ringAt(t, radius) + (far - radius) * clear;
}

/// The dark ground with the opening cut out, and the ring on its edge. Gone
/// (nothing painted) from the end of the clear; the resting ring is the
/// disc's.
class _DarkBeatPainter extends CustomPainter {
  _DarkBeatPainter({
    required this.centre,
    required this.radius,
    required this.t,
  });
  final Offset centre;
  final double radius;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    if (t >= 0.85) return;
    final far = (Offset(size.width, size.height) - centre).distance + 8;
    final hole = _holeAt(t, radius, far);
    final dotGrow = outBack(seg(t, 0.0, 0.10));
    final all = Path()..addRect(Offset.zero & size);
    if (hole > 0) {
      final cut = Path()
        ..addOval(Rect.fromCircle(center: centre, radius: hole));
      canvas.drawPath(
        Path.combine(PathOperation.difference, all, cut),
        Paint()..color = _dark,
      );
    } else {
      canvas.drawRect(Offset.zero & size, Paint()..color = _dark);
    }
    // The dot, then the ring it opens into (its stroke thins as it grows).
    final open = inOutCubic(seg(t, 0.10, 0.50));
    final ringR = _ringAt(t, radius);
    final stroke = 14 + (3 - 14) * open;
    final fade = 1 - seg(t, 0.55, 0.8);
    final colour = Color.lerp(_darkBlue, _blue, open)!.withValues(alpha: fade);
    if (t < 0.10) {
      canvas.drawCircle(centre, 7 * dotGrow, Paint()..color = _darkBlue);
    } else {
      canvas.drawCircle(
        centre,
        ringR - stroke / 2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..color = colour,
      );
    }
  }

  @override
  bool shouldRepaint(_DarkBeatPainter old) =>
      old.t != t || old.centre != centre || old.radius != radius;
}

/// The resting frame's ring and the pale disc inside it.
class _DiscPainter extends CustomPainter {
  _DiscPainter({required this.centre, required this.radius, required this.t});
  final Offset centre;
  final double radius;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final a = seg(t, 0.45, 0.85);
    if (a <= 0) return;
    canvas
      ..drawCircle(
        centre,
        radius,
        Paint()..color = SupremePalette.runSoft.withValues(alpha: a),
      )
      ..drawCircle(
        centre,
        radius - 1.5,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = _blue.withValues(alpha: 0.55 * a),
      );
  }

  @override
  bool shouldRepaint(_DiscPainter old) =>
      old.t != t || old.centre != centre || old.radius != radius;
}
