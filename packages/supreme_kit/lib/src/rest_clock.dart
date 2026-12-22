import 'package:flutter/material.dart';

import 'click_number.dart';
import 'haptics.dart';
import 'icon.dart';
import 'icon_data.dart';
import 'icons.g.dart';
import 'lane_pair.dart';
import 'look.dart';
import 'one_shot.dart';
import 'tokens.dart';

/// The rest between sets. The host's clock drives it: each second it sends
/// [remaining] and the words for it ([text]); the number clicks over and the
/// two lanes glide to `remaining / total` over that second. Seconds 3, 2 and
/// 1 each tick. When the host sets [over], the card is the go state in one
/// frame, with one heavy buzz. It keeps no timer, and nothing loops: with no
/// new second it is still.
///
/// It arrives (words run in, icon draws on) only as a rest starts or ends.
/// Built part-way through, as when a screen is opened again, it is whole from
/// the first frame.
///
/// Given one exact height it fills it; else it is as tall as it needs.
class RestClock extends StatefulWidget {
  const RestClock({
    super.key,
    required this.remaining,
    required this.total,
    required this.text,
    this.over = false,
    this.title = 'REST',
    this.overTitle = 'GO',
    this.overText = 'NEXT SET',
    this.overIcon = LaneIcons.strength,
    this.look,
    this.semanticLabel,
  });

  final Duration remaining;
  final Duration total;

  /// [remaining] as the app writes it ("1:29").
  final String text;
  final bool over;
  final String title;
  final String overTitle;
  final String overText;
  final LaneIconData overIcon;
  final KitLook? look;

  /// Null reads the title and the time, or the two go lines.
  final String? semanticLabel;

  @override
  State<RestClock> createState() => _RestClockState();
}

class _RestClockState extends State<RestClock>
    with SingleTickerProviderStateMixin {
  late final AnimationController _level = AnimationController(
    vsync: this,
    value: _target(widget),
  );

  /// Whether the state now shown began while this was on screen.
  late bool _arrives =
      !widget.over &&
      widget.total - widget.remaining < const Duration(seconds: 1);

  static double _target(RestClock w) => w.total <= Duration.zero
      ? 0
      : (w.remaining.inMilliseconds / w.total.inMilliseconds).clamp(0.0, 1.0);

  static int _second(RestClock w) => (w.remaining.inMilliseconds / 1000).ceil();

  @override
  void didUpdateWidget(RestClock old) {
    super.didUpdateWidget(old);
    if (widget.over != old.over) _arrives = true;
    final was = _second(old);
    final now = _second(widget);
    if (!widget.over && now < was && now >= 1 && now <= 3) {
      SupremeHaptics.countdown();
    }
    final to = _target(widget);
    if (widget.over && !old.over) {
      SupremeHaptics.boundary();
      _level.value = to;
    }
    if (to == _target(old)) return;
    if (widget.over || MediaQuery.disableAnimationsOf(context)) {
      _level.value = to;
    } else if (was - now == 1) {
      _level.animateTo(to, duration: const Duration(seconds: 1));
    } else {
      // A jump (skip, 30 s more): move with the new number, not before it.
      _level.animateTo(
        to,
        duration: SupremeMotion.tap + SupremeMotion.quick,
        curve: const Interval(1 / 3, 1, curve: SupremeMotion.standard),
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_level.isAnimating && MediaQuery.disableAnimationsOf(context)) {
      _level.value = _target(widget);
    }
  }

  @override
  void dispose() {
    _level.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final look = widget.look ?? KitLook.of(context);
    final words = widget.over
        ? '${widget.overTitle}, ${widget.overText}'
        : '${widget.title}, ${widget.text}';
    return Semantics(
      container: true,
      liveRegion: widget.over,
      label: widget.semanticLabel ?? words,
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, box) => widget.over
            ? _go(look, box.maxWidth, box.hasTightHeight)
            : _rest(look, box.hasTightHeight),
      ),
    );
  }

  Widget _rest(KitLook look, bool fill) => Column(
    key: const ValueKey('rest'),
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
    children: [
      RunIn(
        play: _arrives,
        child: Row(
          children: [
            LaneIconDraw(
              LaneIcons.rest,
              size: 44,
              play: _arrives,
              color: look.ink,
              timing: const LaneDraw(draw: Duration(milliseconds: 420)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                widget.title,
                style: look.displayAt(40),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
      if (fill) const Spacer() else const SizedBox(height: 24),
      RunIn(
        play: _arrives,
        delay: 40,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: ClickNumber(widget.text, style: look.displayAt(96)),
        ),
      ),
      const SizedBox(height: 18),
      RepaintBoundary(
        child: Stack(
          children: [
            LanePair(color: look.rail),
            AnimatedBuilder(
              animation: _level,
              builder: (context, _) =>
                  LanePair(color: look.ink, level: _level.value),
            ),
          ],
        ),
      ),
      if (fill) const Spacer(),
    ],
  );

  /// Sizes follow the card's width [w], as the design's do.
  Widget _go(KitLook look, double w, bool fill) => Column(
    key: const ValueKey('go'),
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
    children: [
      Row(
        children: [
          Expanded(
            child: RunIn(
              play: _arrives,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(widget.overTitle, style: look.displayAt(w * 0.56)),
              ),
            ),
          ),
          LaneIconDraw(
            widget.overIcon,
            size: w * 0.42,
            play: _arrives,
            color: look.ink,
            timing: const LaneDraw(draw: Duration(milliseconds: 380)),
          ),
        ],
      ),
      if (fill) const Spacer() else const SizedBox(height: 24),
      RunIn(
        play: _arrives,
        delay: 40,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(widget.overText, style: look.displayAt(w * 0.288)),
        ),
      ),
      const SizedBox(height: 14),
      // The drained lanes run back in, full width.
      RepaintBoundary(
        child: OneShot(
          total: const Duration(milliseconds: 440),
          onMount: _arrives,
          builder: (context, ms) => AnimatedBuilder(
            animation: ms,
            builder: (context, _) => LanePair(
              color: look.ink,
              lane: 10,
              gap: 8,
              level: phase(ms.value, 0, 440),
            ),
          ),
        ),
      ),
    ],
  );
}
