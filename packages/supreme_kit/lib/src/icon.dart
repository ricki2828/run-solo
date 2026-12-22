import 'package:flutter/material.dart';

import 'icon_data.dart';
import 'lane_line.dart';
import 'one_shot.dart';
import 'tokens.dart';

/// When one part of a drawing starts and how long it takes, in milliseconds.
@immutable
class LaneStep {
  const LaneStep(this.delay, this.draw);
  final int delay;
  final int draw;
}

/// How a drawing draws on: every part starts [gap] after the one before it
/// and takes [draw]. A drawing with a rhythm of its own gives [steps].
@immutable
class LaneDraw {
  const LaneDraw({
    this.draw = SupremeMotion.drawOn,
    this.gap = SupremeMotion.laneGap,
  }) : steps = const [];

  const LaneDraw.steps(this.steps) : draw = Duration.zero, gap = Duration.zero;

  final Duration draw;
  final Duration gap;
  final List<LaneStep> steps;

  LaneStep _step(int i) => i < steps.length
      ? steps[i]
      : LaneStep(gap.inMilliseconds * i, draw.inMilliseconds);

  /// How long a drawing of [parts] parts takes from first to last.
  Duration total(int parts) {
    var end = 0;
    for (var i = 0; i < parts; i++) {
      final s = _step(i);
      if (s.delay + s.draw > end) end = s.delay + s.draw;
    }
    return Duration(milliseconds: end);
  }

  /// How much of part [i] of [parts] is drawn when the whole drawing is at
  /// [progress] (0 to 1, linear in time; each lane has its own ease).
  double part(int i, int parts, double progress) {
    if (progress >= 1) return 1;
    final s = _step(i);
    if (s.draw <= 0) return progress > 0 ? 1 : 0;
    return phase(
      progress * total(parts).inMilliseconds,
      s.delay.toDouble(),
      s.draw.toDouble(),
    );
  }
}

/// The lap a select runs, in milliseconds: a short segment goes round the
/// inner lane, and the colour follows [_trailDelay] behind it and stays.
const double _lapRun = 420;
const double _trailDelay = 200;
const double _segment = 0.2;
const Duration lapDuration = Duration(milliseconds: 620);

/// The size an icon is drawn at: its own, the icon theme's, or 24.
double _sizeOf(BuildContext context, double? size) =>
    size ?? IconTheme.of(context).size ?? 24;

/// A Lanes icon, a drop-in for `Icon`: size and colour default to the icon
/// theme's. [size] is its height (an icon is square; a spot drawing is
/// as wide as its view box says). [on] paints the inner lane in [accent], or
/// all of a one-lane sign. At 48 and up a sign uses its large form if it has
/// one; [form] overrides that.
///
/// [stroke] is the line's weight on the 24-unit grid, for a sign that is a
/// big control: [bold] is a little heavier than a Material icon's. Null is
/// the drawing's own.
///
/// [progress] draws it on from 0 to 1 and [lap] runs the select lap from 0
/// to 1; both are for a caller with a clock. [LaneIconDraw] and
/// [LaneIconLap] have their own.
class LaneIcon extends StatelessWidget {
  const LaneIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.accent,
    this.stroke,
    this.form = LaneIconForm.auto,
    this.on = false,
    this.progress = 1,
    this.lap = 1,
    this.timing = const LaneDraw(),
    this.zoneColors = const [],
    this.semanticLabel,
  });

  final LaneIconData icon;

  /// Null: the icon theme's size and colour.
  final double? size;
  final Color? color;

  static const double bold = 2.5;

  /// Null: the colour scheme's primary.
  final Color? accent;
  final double? stroke;
  final LaneIconForm form;
  final bool on;
  final double progress;
  final double lap;
  final LaneDraw timing;

  /// Zones 1 to 5, for a spot drawing's zone lanes; empty draws them in
  /// [color].
  final List<Color> zoneColors;

  /// Null keeps the icon silent: the words beside it say it.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final height = _sizeOf(context, size);
    final box = Size(height * icon.width / icon.height, height);
    var line = color ?? theme.color ?? const Color(0xFF000000);
    final opacity = theme.opacity ?? 1;
    if (opacity < 1) line = line.withValues(alpha: line.a * opacity);
    // As Icon does: inside a box that is forced larger, it stays its size.
    final art = SizedBox.fromSize(
      size: box,
      child: Center(
        child: CustomPaint(
          size: box,
          painter: LaneIconPainter(
            icon: icon.at(height, form),
            color: line,
            accent: accent ?? Theme.of(context).colorScheme.primary,
            on: on,
            progress: progress,
            lap: lap,
            timing: timing,
            stroke: stroke,
            zoneColors: zoneColors,
          ),
        ),
      ),
    );
    final label = semanticLabel;
    return label == null
        ? ExcludeSemantics(child: art)
        : Semantics(container: true, image: true, label: label, child: art);
  }
}

class LaneIconPainter extends CustomPainter {
  const LaneIconPainter({
    required this.icon,
    required this.color,
    required this.accent,
    required this.on,
    required this.progress,
    required this.lap,
    required this.timing,
    required this.zoneColors,
    this.stroke,
  });

  final LaneIconData icon;
  final Color color;
  final Color accent;
  final bool on;
  final double progress;
  final double lap;
  final LaneDraw timing;
  final List<Color> zoneColors;
  final double? stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.height / icon.height;
    canvas.save();
    canvas.scale(scale);
    canvas.translate(-icon.left, -icon.top);
    final lines = icon.lines;
    for (var i = 0; i < lines.length; i++) {
      final part = icon.parts[i];
      final drawn = timing.part(i, lines.length, progress);
      if (drawn <= 0) continue;
      final live = on && icon.isLive(part);
      final base = part.zone > 0 && part.zone <= zoneColors.length
          ? zoneColors[part.zone - 1]
          : live && lap >= 1
          ? accent
          : color;
      if (part.kind == IconPartKind.fill) {
        _paintFill(canvas, lines[i].path, base, drawn, live);
        continue;
      }
      canvas.drawPath(
        lines[i].cut(0, drawn),
        lanePaint(base, stroke ?? icon.stroke),
      );
      if (live && lap < 1) _paintLap(canvas, lines[i]);
    }
    canvas.restore();
  }

  /// A solid has no line to run along: it fades in, and on a select the
  /// accent fades over it.
  void _paintFill(Canvas canvas, Path path, Color base, double a, bool live) {
    final ms = lap * lapDuration.inMilliseconds;
    final color = live && lap < 1
        ? Color.lerp(base, accent, phase(ms, 0, _lapRun))!
        : base;
    canvas.drawPath(
      path,
      Paint()..color = color.withValues(alpha: color.a * a),
    );
  }

  void _paintLap(Canvas canvas, LaneLine line) {
    final ms = lap * lapDuration.inMilliseconds;
    final paint = lanePaint(accent, stroke ?? icon.stroke);
    final head = phase(ms, 0, _lapRun, SupremeMotion.standard);
    final start = head * (1 + _segment) - _segment;
    canvas.drawPath(line.cut(start, start + _segment), paint);
    final trail = phase(ms, _trailDelay, _lapRun, SupremeMotion.standard);
    canvas.drawPath(line.cut(0, trail), paint);
  }

  @override
  bool shouldRepaint(LaneIconPainter old) =>
      old.icon != icon ||
      old.color != color ||
      old.accent != accent ||
      old.on != on ||
      old.progress != progress ||
      old.lap != lap ||
      old.timing != timing ||
      old.stroke != stroke ||
      !_same(old.zoneColors, zoneColors);

  static bool _same(List<Color> a, List<Color> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// An icon that draws on once, when first built. With [play] false it was
/// already there: it is whole from the first frame.
class LaneIconDraw extends StatelessWidget {
  const LaneIconDraw(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.accent,
    this.form = LaneIconForm.auto,
    this.on = false,
    this.play = true,
    this.delay = Duration.zero,
    this.timing = const LaneDraw(),
    this.zoneColors = const [],
    this.semanticLabel,
  });

  final LaneIconData icon;
  final double? size;
  final Color? color;
  final Color? accent;
  final LaneIconForm form;
  final bool on;
  final bool play;
  final Duration delay;
  final LaneDraw timing;
  final List<Color> zoneColors;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final drawing = icon.at(_sizeOf(context, size), form);
    final draw = timing.total(drawing.parts.length).inMilliseconds;
    final wait = delay.inMilliseconds;
    return RepaintBoundary(
      child: OneShot(
        total: Duration(milliseconds: wait + draw),
        onMount: play,
        builder: (context, ms) => AnimatedBuilder(
          animation: ms,
          builder: (context, _) => LaneIcon(
            icon,
            size: size,
            color: color,
            accent: accent,
            form: form,
            on: on,
            progress: ((ms.value - wait) / draw).clamp(0.0, 1.0),
            timing: timing,
            zoneColors: zoneColors,
            semanticLabel: semanticLabel,
          ),
        ),
      ),
    );
  }
}

/// An icon whose inner lane runs one lap when [on] turns true, and stays in
/// the accent. [lapOnMount] runs it when first built.
class LaneIconLap extends StatelessWidget {
  const LaneIconLap(
    this.icon, {
    super.key,
    required this.on,
    this.size,
    this.color,
    this.accent,
    this.form = LaneIconForm.auto,
    this.lapOnMount = false,
    this.semanticLabel,
  });

  final LaneIconData icon;
  final bool on;
  final double? size;
  final Color? color;
  final Color? accent;
  final LaneIconForm form;
  final bool lapOnMount;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: OneShot(
      total: lapDuration,
      trigger: on ? icon : null,
      onMount: lapOnMount && on,
      builder: (context, ms) => AnimatedBuilder(
        animation: ms,
        builder: (context, _) => LaneIcon(
          icon,
          size: size,
          color: color,
          accent: accent,
          form: form,
          on: on,
          lap: ms.value / lapDuration.inMilliseconds,
          semanticLabel: semanticLabel,
        ),
      ),
    ),
  );
}
