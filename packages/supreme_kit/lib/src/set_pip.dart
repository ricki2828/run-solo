import 'package:flutter/material.dart';

import 'icon.dart';
import 'icons.g.dart';
import 'lane_line.dart';
import 'look.dart';
import 'one_shot.dart';
import 'tokens.dart';

enum SetPipState {
  /// Still to come: its number, quiet.
  todo,

  /// The set being done: its number in an outline.
  now,

  /// The set just logged: filled, a check with one lit lane.
  logged,

  /// An earlier set: a quiet check.
  done,
}

/// One set in a row of them. When it turns [SetPipState.logged] the fill and
/// the check are there whole in one frame, and the check's inner lane runs
/// one lap and stays lit.
///
/// [slim] is a [slimHeight] bar with no number or check, for a layout with no
/// room to give: the set just logged carries the lit lane along its middle.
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
    final logged = state == SetPipState.logged;
    final checked = logged || state == SetPipState.done;
    final words = switch (state) {
      SetPipState.todo => 'Set ${widget.number}',
      SetPipState.now => 'Set ${widget.number}, current',
      SetPipState.logged || SetPipState.done => 'Set ${widget.number}, done',
    };
    return Semantics(
      container: true,
      label: widget.semanticLabel ?? words,
      excludeSemantics: true,
      child: widget.slim ? _slim(look) : _full(look, logged, checked),
    );
  }

  Widget _full(KitLook look, bool logged, bool checked) => DecoratedBox(
    decoration: BoxDecoration(
      color: logged
          ? look.ink
          : widget.state == SetPipState.now
          ? null
          : look.quietFill,
      border: widget.state == SetPipState.now
          ? Border.all(color: look.ink, width: 2)
          : null,
      borderRadius: BorderRadius.circular(12),
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Center(
        heightFactor: 1,
        child: checked
            ? LaneIconLap(
                LaneIcons.check,
                key: ValueKey(logged),
                on: logged,
                lapOnMount: _fresh,
                size: 24,
                color: logged ? look.onInk : look.ink,
                accent: look.lapOuter,
              )
            : Text('${widget.number}', style: look.displayAt(22)),
      ),
    ),
  );

  Widget _slim(KitLook look) {
    final logged = widget.state == SetPipState.logged;
    return RepaintBoundary(
      child: OneShot(
        key: ValueKey(logged),
        total: lapDuration,
        onMount: _fresh,
        builder: (context, ms) => AnimatedBuilder(
          animation: ms,
          builder: (context, _) => CustomPaint(
            size: const Size(double.infinity, SetPip.slimHeight),
            painter: SlimPipPainter(
              state: widget.state,
              look: look,
              lap: ms.value / lapDuration.inMilliseconds,
            ),
          ),
        ),
      ),
    );
  }
}

/// Done is filled, the current set a heavy outline, one to come a light one.
class SlimPipPainter extends CustomPainter {
  const SlimPipPainter({
    required this.state,
    required this.look,
    required this.lap,
  });

  final SetPipState state;
  final KitLook look;

  /// 0 to 1: how far the lit lane of a logged set has run.
  final double lap;

  // The inner lap colour: the outer one is a pale ground's own, and there a
  // logged set would look like the current one's outline.
  static const double _lane = 3;

  @override
  void paint(Canvas canvas, Size size) {
    final bar = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(size.height / 2),
    );
    void outline(Color color, double width) =>
        canvas.drawRRect(bar.deflate(width / 2), lanePaint(color, width));
    switch (state) {
      case SetPipState.todo:
        outline(look.inkQuiet, 1.5);
      case SetPipState.now:
        outline(look.ink, 3);
      case SetPipState.done:
        canvas.drawRRect(bar, Paint()..color = look.ink);
      case SetPipState.logged:
        canvas.drawRRect(bar, Paint()..color = look.ink);
        final from = size.height / 2;
        final run =
            (size.width - 2 * from) * SupremeMotion.standard.transform(lap);
        if (run <= 0) return;
        final y = size.height / 2;
        canvas.drawLine(
          Offset(from, y),
          Offset(from + run, y),
          lanePaint(look.lapInner, _lane),
        );
    }
  }

  @override
  bool shouldRepaint(SlimPipPainter old) =>
      old.state != state || old.look != look || old.lap != lap;
}
