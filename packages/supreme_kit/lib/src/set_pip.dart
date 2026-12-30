import 'package:flutter/material.dart';

import 'icon.dart';
import 'icons.g.dart';
import 'lane_line.dart';
import 'look.dart';
import 'one_shot.dart';
import 'tokens.dart';

enum SetPipState {
  /// Still to come: its number in an outline.
  todo,

  /// The set being done: the strongest in the row, filled in the accent.
  now,

  /// The set just logged: a short beat in the accent, then as [done].
  logged,

  /// An earlier set: a quiet check.
  done,
}

/// One set in a row of them. When it turns [SetPipState.logged] the check is
/// there whole in one frame on the current set's fill, its inner lane runs
/// one lap, and the fill settles to a done set's.
///
/// [slim] is a [slimHeight] bar with no number or check, for a layout with no
/// room to give.
class SetPip extends StatefulWidget {
  const SetPip({
    super.key,
    required this.number,
    required this.state,
    this.slim = false,
    this.look,
    this.semanticLabel,
  });

  static const double slimHeight = 10;

  final int number;
  final SetPipState state;
  final bool slim;
  final KitLook? look;

  /// Null reads "Set 3, current" and the like.
  final String? semanticLabel;

  @override
  State<SetPip> createState() => _SetPipState();
}

class _SetPipState extends State<SetPip> {
  /// Logged while on screen, not found logged when first built.
  bool _fresh = false;

  @override
  void didUpdateWidget(SetPip old) {
    super.didUpdateWidget(old);
    if (old.state != widget.state) {
      _fresh = widget.state == SetPipState.logged;
    }
  }

  @override
  Widget build(BuildContext context) {
    final look = widget.look ?? KitLook.of(context);
    final state = widget.state;
    final words = switch (state) {
      SetPipState.todo => 'Set ${widget.number}',
      SetPipState.now => 'Set ${widget.number}, current',
      SetPipState.logged || SetPipState.done => 'Set ${widget.number}, done',
    };
    return Semantics(
      container: true,
      label: widget.semanticLabel ?? words,
      excludeSemantics: true,
      child: RepaintBoundary(
        child: OneShot(
          key: ValueKey(state == SetPipState.logged),
          total: lapDuration + _fade,
          onMount: _fresh,
          builder: (context, ms) => AnimatedBuilder(
            animation: ms,
            builder: (context, _) {
              final run = lapDuration.inMilliseconds;
              final lap = (ms.value / run).clamp(0.0, 1.0);
              final settle = phase(
                ms.value,
                run.toDouble(),
                _fade.inMilliseconds.toDouble(),
                SupremeMotion.standard,
              );
              return widget.slim
                  ? _slim(look, lap, settle)
                  : _tall(look, lap, settle);
            },
          ),
        ),
      ),
    );
  }

  /// The accent goes, once the lane has run.
  static const Duration _fade = SupremeMotion.base;

  Widget _tall(KitLook look, double lap, double settle) {
    final state = widget.state;
    final now = state == SetPipState.now;
    final todo = state == SetPipState.todo;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: now
            ? look.accent
            : todo
            ? null
            : Color.lerp(look.accent, look.quietFill, settle),
        border: todo ? Border.all(color: look.inkQuiet, width: 1.5) : null,
        borderRadius: BorderRadius.circular(12),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Center(
          heightFactor: 1,
          child: now || todo
              ? Text(
                  '${widget.number}',
                  style: look.displayAt(22, now ? look.ink : look.inkMuted),
                )
              // The outer lane is ink throughout, so the check never fades
              // with the fill under it.
              : LaneIcon(
                  LaneIcons.check,
                  size: 24,
                  color: look.ink,
                  accent: Color.lerp(look.onAccent, look.ink, settle),
                  on: settle < 1,
                  lap: lap,
                ),
        ),
      ),
    );
  }

  Widget _slim(KitLook look, double lap, double settle) => CustomPaint(
    size: const Size(double.infinity, SetPip.slimHeight),
    painter: SlimPipPainter(
      state: widget.state,
      look: look,
      lap: lap,
      settle: settle,
    ),
  );
}

/// The current set is a full bar in the accent, a done one a lane of ink, one
/// to come an outline. A set just logged is the accent bar as the lane runs
/// through it; then the bar goes and the lane stays.
class SlimPipPainter extends CustomPainter {
  const SlimPipPainter({
    required this.state,
    required this.look,
    required this.lap,
    required this.settle,
  });

  final SetPipState state;
  final KitLook look;

  /// 0 to 1: how far the lane of a logged set has run, then how far its
  /// accent has gone.
  final double lap;
  final double settle;

  static const double _lane = 4;

  @override
  void paint(Canvas canvas, Size size) {
    final bar = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(size.height / 2),
    );
    void fill(double opacity) => canvas.drawRRect(
      bar,
      Paint()..color = look.accent.withValues(alpha: look.accent.a * opacity),
    );
    void lane(double run) {
      if (run <= 0) return;
      final top = (size.height - _lane) / 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0, top, size.width * run, _lane),
          const Radius.circular(_lane / 2),
        ),
        Paint()..color = look.ink,
      );
    }

    switch (state) {
      case SetPipState.todo:
        canvas.drawRRect(bar.deflate(0.75), lanePaint(look.inkQuiet, 1.5));
      case SetPipState.now:
        fill(1);
      case SetPipState.done:
        lane(1);
      case SetPipState.logged:
        if (settle < 1) fill(1 - settle);
        lane(SupremeMotion.standard.transform(lap));
    }
  }

  @override
  bool shouldRepaint(SlimPipPainter old) =>
      old.state != state ||
      old.look != look ||
      old.lap != lap ||
      old.settle != settle;
}
