import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'click_number.dart';
import 'haptics.dart';
import 'icon.dart';
import 'icon_data.dart';
import 'icons.g.dart';
import 'lane_line.dart';
import 'look.dart';
import 'one_shot.dart';
import 'tokens.dart';

/// A real best, once: five zone lanes run round the card's edge and stop as
/// five stripes under the lift, one lime line runs above them, and [previous]
/// clicks over to [value]. [was] says the old best and stays.
///
/// Show it only for a real best. It plays when first built and never again.
class BestMoment extends StatelessWidget {
  const BestMoment({
    super.key,
    required this.title,
    required this.subject,
    required this.previous,
    required this.value,
    required this.rest,
    required this.was,
    this.icon = LaneIcons.pr,
    this.compact = false,
    this.haptic = SupremeHaptic.boundary,
    this.look,
    this.semanticLabel,
  });

  /// "NEW BEST".
  final String title;

  /// What it is a best at.
  final String subject;

  /// The figure that changes, before and after ("22", "24").
  final String previous;
  final String value;

  /// What follows it, one word to a string ("KG", "x", "10").
  final List<String> rest;

  /// "was 22 kg x 10 on 8 Dec".
  final String was;
  final LaneIconData icon;

  /// About 170 high in place of 380, for a page that has more to show: icon,
  /// [title] and [subject] on one line, a smaller figure. Same clock.
  final bool compact;

  /// Null: the host buzzes itself.
  final SupremeHaptic? haptic;
  final KitLook? look;

  /// Null reads the words on the card, the new value only.
  final String? semanticLabel;

  /// Milliseconds on the moment's clock.
  static const double _number = 300;
  static const double _title = 380;
  static const double _hit = 640;
  static const double _end = 1600;
  static const _medal = LaneDraw(
    draw: Duration(milliseconds: 480),
    gap: Duration(milliseconds: 70),
  );

  @override
  Widget build(BuildContext context) {
    final look = this.look ?? KitLook.of(context);
    return Semantics(
      container: true,
      liveRegion: true,
      label:
          semanticLabel ?? '$title. $subject. $value ${rest.join(' ')}. $was',
      excludeSemantics: true,
      child: RepaintBoundary(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: ColoredBox(
            color: look.surface,
            child: OneShot(
              total: Duration(milliseconds: _end.toInt()),
              onMount: true,
              cue: Duration(milliseconds: _hit.toInt()),
              onCue: () {
                final haptic = this.haptic;
                if (haptic != null) SupremeHaptics.play(haptic);
              },
              builder: (context, ms) => _card(look, ms),
            ),
          ),
        ),
      ),
    );
  }

  Widget _card(KitLook look, Animation<double> ms) {
    final foot = compact ? 34.0 : BestTrackPainter.tallFoot;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The track's box ends [foot] below the lift, so the stripes are
        // placed from its foot, whatever the text above measures.
        CustomPaint(
          painter: BestTrackPainter(ms, look.zones, look.glint, foot: foot),
          child: Padding(
            padding: EdgeInsets.fromLTRB(18, compact ? 26 : 22, 18, foot),
            child: Column(
              children: compact ? _short(look, ms) : _tall(look, ms),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(18, 0, 18, compact ? 14 : 20),
          child: AnimatedBuilder(
            animation: ms,
            child: Text(
              was,
              textAlign: TextAlign.center,
              style: look.bodyAt(16, 22, color: look.inkMuted),
            ),
            builder: (context, child) => Opacity(
              opacity: phase(ms.value, 120, 160, SupremeMotion.standard),
              child: child,
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _tall(KitLook look, Animation<double> ms) => [
    _drawn(look, ms, 64),
    const SizedBox(height: 8),
    _slide(ms, _line(title, look.displayAt(40))),
    const SizedBox(height: 8),
    _line(subject, look.displayAt(24, look.inkMuted)),
    const SizedBox(height: 26),
    ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 78),
      child: Center(heightFactor: 1, child: _lift(look, ms, 72)),
    ),
  ];

  // Title and subject slide as one: apart, they would cross.
  List<Widget> _short(KitLook look, Animation<double> ms) => [
    Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Outside the fitted words: a long name must not shrink the medal.
        _drawn(look, ms, 26),
        const SizedBox(width: 8),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: _slide(
              ms,
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: look.displayAt(24), softWrap: false),
                  const SizedBox(width: 10),
                  Text(
                    subject,
                    style: look.displayAt(24, look.inkMuted),
                    softWrap: false,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
    const SizedBox(height: 4),
    _lift(look, ms, 48),
  ];

  Widget _drawn(KitLook look, Animation<double> ms, double size) =>
      AnimatedBuilder(
        animation: ms,
        builder: (context, _) {
          final parts = icon.at(size).parts.length;
          final draw = _medal.total(parts).inMilliseconds;
          return LaneIcon(
            icon,
            size: size,
            color: look.ink,
            timing: _medal,
            progress: ((ms.value - _number) / draw).clamp(0.0, 1.0),
          );
        },
      );

  Widget _slide(Animation<double> ms, Widget child) => AnimatedBuilder(
    animation: ms,
    child: child,
    builder: (context, child) {
      final t = phase(ms.value, _title, 400);
      return Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(36 * (1 - t), 0),
          child: child,
        ),
      );
    },
  );

  Widget _line(String text, TextStyle style) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(text, style: style, softWrap: false),
  );

  Widget _lift(KitLook look, Animation<double> ms, double size) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        AnimatedBuilder(
          animation: ms,
          builder: (context, _) => ClickNumber(
            ms.value >= _number ? value : previous,
            style: look.displayAt(size),
          ),
        ),
        for (final word in rest)
          Padding(
            padding: EdgeInsets.only(left: compact ? 9 : 13),
            child: Text(word, style: look.displayAt(size), softWrap: false),
          ),
      ],
    ),
  );
}

/// Five lanes in from the top right, along the top, down round the left edge
/// and into the home straight. Lane 5 is outside.
class BestTrackPainter extends CustomPainter {
  BestTrackPainter(this.ms, this.zones, this.glint, {this.foot = tallFoot})
    : super(repaint: ms);

  final Animation<double> ms;
  final List<Color> zones;
  final Color glint;

  /// Space under the lift: the stripes start [_first] into it.
  final double foot;
  static const double tallFoot = 50;
  static const double _first = 9;
  static const double _pitch = 4.4;
  static const double _stroke = 3;
  static const double _side = 45;

  static const double _run = 900;
  static const double _gap = 45;
  static const double _glintAt = 1080;
  static const double _glintRun = 520;
  static const Curve _runCurve = Cubic(0.35, 0.1, 0.1, 1);
  static const Curve _glintCurve = Cubic(0.4, 0, 0.3, 1);

  @override
  void paint(Canvas canvas, Size size) {
    final now = ms.value;
    final straight = size.width - 2 * _side;
    final top = size.height - foot + _first;
    if (straight <= 0) return;
    for (var i = 0; i < zones.length; i++) {
      final outside = zones.length - 1 - i;
      final edge = 5 + outside * _pitch;
      final y = top + i * _pitch;
      final r = _side - edge;
      final down = math.max(0.0, y - edge - 2 * r);
      final track = size.width - _side + math.pi * r + down + straight;
      final t = phase(now, outside * _gap, _run, _runCurve);
      if (t <= 0) continue;
      // The stretch in view is as long as the home straight; it starts
      // off the card and ends on it.
      final head = t * track;
      final path = Path()
        ..moveTo(size.width, edge)
        ..lineTo(_side, edge)
        ..arcToPoint(
          Offset(edge, edge + r),
          radius: Radius.circular(r),
          clockwise: false,
        )
        ..lineTo(edge, y - r)
        ..arcToPoint(
          Offset(_side, y),
          radius: Radius.circular(r),
          clockwise: false,
        )
        ..lineTo(size.width - _side, y);
      canvas.drawPath(
        LaneLine(path).cut((head - straight) / track, head / track),
        lanePaint(zones[i], _stroke),
      );
    }
    final g = phase(now, _glintAt, _glintRun, _glintCurve);
    if (g > 0) {
      final y = top - _pitch;
      canvas.drawLine(
        Offset(_side, y),
        Offset(_side + straight * g, y),
        lanePaint(glint, _stroke),
      );
    }
  }

  @override
  bool shouldRepaint(BestTrackPainter old) =>
      old.ms != ms ||
      old.foot != foot ||
      old.glint != glint ||
      old.zones != zones;
}
