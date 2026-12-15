import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../theme/lanes.dart';
import '../theme/theme.dart';

/// The small raster art (shoe thumb, stride frames, mascot), decoded once
/// and kept, so painters can draw it without a loading frame.
abstract final class DelightArt {
  static const shoe = 'assets/delight/thumb_shoe.webp';
  static const shoeStep = 'assets/delight/sprite_shoe_step.webp';
  static const runMascot = 'assets/delight/mascot_run_empty.webp';

  static final Map<String, ui.Image> _images = {};

  static ui.Image? of(String asset) => _images[asset];

  /// Never throws: art that fails to load is simply not drawn.
  static Future<void> load([
    List<String> assets = const [shoe, shoeStep, runMascot],
  ]) async {
    for (final a in assets) {
      if (_images.containsKey(a)) continue;
      try {
        final data = await rootBundle.load(a);
        final codec = await ui.instantiateImageCodec(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
        _images[a] = (await codec.getNextFrame()).image;
        codec.dispose();
      } on Object catch (e) {
        debugPrint('art: $a not loaded ($e)');
      }
    }
  }
}

/// The shoe mascot on an empty screen: still, one small hop when tapped.
class DelightMascot extends StatefulWidget {
  const DelightMascot({super.key, this.size = 128});

  final double size;

  @override
  State<DelightMascot> createState() => _DelightMascotState();
}

class _DelightMascotState extends State<DelightMascot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _hop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
  );

  @override
  void initState() {
    super.initState();
    DelightArt.load([DelightArt.runMascot]).then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _hop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: GestureDetector(
      onTap: () {
        if (!MediaQuery.disableAnimationsOf(context)) _hop.forward(from: 0);
      },
      child: AnimatedBuilder(
        animation: _hop,
        builder: (context, child) => Transform.translate(
          offset: Offset(0, -12 * math.sin(math.pi * _hop.value)),
          child: child,
        ),
        child: SizedBox.square(
          dimension: widget.size,
          child: RawImage(
            image: DelightArt.of(DelightArt.runMascot),
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
          ),
        ),
      ),
    ),
  );
}

/// A slider whose thumb is a running shoe, beside a stepper: it picks from
/// the stepper's own [values] and reports the absolute value. Only a sideways
/// drag moves it (from where it is, never jumping to the finger), so a tap or
/// a page scroll never does. The short values get more of the track (square
/// law), since most reps are far below the stepper's limit.
/// The shoe strides with the distance dragged; reduced motion keeps it still.
class StrideSlider extends StatefulWidget {
  const StrideSlider({
    super.key,
    required this.values,
    required this.value,
    required this.onChanged,
    required this.format,
    required this.label,
  });

  /// Ascending; at least two.
  final List<int> values;
  final int value;
  final ValueChanged<int> onChanged;
  final String Function(int) format;
  final String label;

  @override
  State<StrideSlider> createState() => _StrideSliderState();
}

class _StrideSliderState extends State<StrideSlider>
    with SingleTickerProviderStateMixin {
  /// The magnet: when the shoe moves to a new stop its art is left
  /// [_pullFrom] px behind and pulled on (0 to 1, 220 ms, one tiny overshoot).
  late final _pull = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  double _pullFrom = 0;

  /// The track's length in px as last laid out.
  double _track = 0;

  /// Px the shoe trails its stop right now. Public for tests.
  double get pullPx => _pullFrom * (1 - magnetCurve.transform(_pull.value));

  /// A sideways drag is moving the shoe.
  bool _dragging = false;

  /// Where the finger has taken the shoe along the track, 0 to 1.
  double _at = 0;

  void _stop() {
    if (_dragging) setState(() => _dragging = false);
  }

  @override
  void initState() {
    super.initState();
    _pull.addListener(() => setState(() {}));
    DelightArt.load([DelightArt.shoe, DelightArt.shoeStep]).then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(StrideSlider old) {
    super.didUpdateWidget(old);
    final from = _indexOf(old.value, old.values);
    final to = _index;
    if (MediaQuery.disableAnimationsOf(context)) {
      _pullFrom = 0;
      return;
    }
    if (from == to || _track == 0) return;
    // Where the shoe was less where it is: the art starts at the old stop's
    // place, less whatever it still trailed, and is pulled onto the new one.
    // Capped at two thirds of a step's worth so a fast drag stays subtle.
    final last = widget.values.length - 1;
    final px = _track * (math.sqrt(to / last) - math.sqrt(from / last));
    _pullFrom = (pullPx - px).clamp(-_maxPull, _maxPull);
    _pull.forward(from: 0);
  }

  @override
  void dispose() {
    _pull.dispose();
    super.dispose();
  }

  /// The stop nearest [StrideSlider.value] (a saved value may sit between).
  int get _index => _indexOf(widget.value, widget.values);

  static int _indexOf(int value, List<int> values) {
    var best = 0;
    for (var i = 1; i < values.length; i++) {
      if ((values[i] - value).abs() < (values[best] - value).abs()) best = i;
    }
    return best;
  }

  /// The most the art ever trails its stop (px).
  static const _maxPull = 24.0;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final values = widget.values;
    final last = values.length - 1;
    final index = _index;
    final still = MediaQuery.disableAnimationsOf(context);
    void pick(int i) {
      if (i == index) return;
      HapticFeedback.selectionClick();
      widget.onChanged(values[i]);
    }

    // A saved value past the end of the track stays as it is: the shoe sits at
    // the end, and only a move writes.
    final over = widget.value > values.last;

    // Screen readers step one stepper value at a time.
    return Semantics(
      container: true,
      slider: true,
      label: widget.label,
      value: widget.format(over ? widget.value : values[index]),
      increasedValue: widget.format(values[math.min(index + 1, last)]),
      decreasedValue: widget.format(
        values[over ? last : math.max(index - 1, 0)],
      ),
      onIncrease: over ? null : () => pick(math.min(index + 1, last)),
      onDecrease: over
          ? () => widget.onChanged(values.last)
          : () => pick(math.max(index - 1, 0)),
      child: ExcludeSemantics(
        child: SizedBox(
          height: _ShoeThumb.height,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 6,
              activeTrackColor: t.laneFill(engine.IdentityLane.long),
              inactiveTrackColor: t.lineHair,
              thumbShape: _ShoeThumb(
                pull: pullPx,
                idle: DelightArt.of(DelightArt.shoe),
                stride: _dragging && !still
                    ? DelightArt.of(DelightArt.shoeStep)
                    : null,
                fallback: t.inkPrimary,
              ),
              // The shoe is the feedback: no press disc behind it.
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 30),
              overlayColor: Colors.transparent,
              showValueIndicator: ShowValueIndicator.never,
            ),
            // The Slider only draws. Its own gestures start an interaction on
            // a tap and may never end it.
            child: LayoutBuilder(
              builder: (context, box) {
                final track = box.maxWidth - _ShoeThumb.size.width;
                _track = track;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: (_) => _at = math.sqrt(index / last),
                  onHorizontalDragUpdate: (d) {
                    _at = (_at + d.primaryDelta! / track).clamp(0.0, 1.0);
                    if (!_dragging) setState(() => _dragging = true);
                    pick((_at * _at * last).round());
                  },
                  onHorizontalDragEnd: (_) => _stop(),
                  onHorizontalDragCancel: _stop,
                  child: IgnorePointer(
                    child: Slider(
                      value: math.sqrt(index / last),
                      onChanged: (_) {},
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// 220 ms pull onto a stop: one small overshoot, no wobble.
const magnetCurve = Cubic(0.25, 1.12, 0.4, 1);

class _ShoeThumb extends SliderComponentShape {
  const _ShoeThumb({
    required this.pull,
    required this.idle,
    required this.stride,
    required this.fallback,
  });

  /// Px the art trails the stop it is pulled to (see [magnetCurve]).
  final double pull;
  final ui.Image? idle;

  /// Four frames in a row, set only while dragging.
  final ui.Image? stride;
  final Color fallback;

  /// The art has wide margins: draw only this part of each 160 px frame, at a
  /// scale that makes the 77 px tall shoe 44 dp.
  static const Rect art = Rect.fromLTRB(6, 28, 154, 132);
  static const double scale = 44 / 77;
  static final Size size = art.size * scale;

  /// The row's height, a little over [size].
  static const double height = 60;

  /// Pixels of travel per stride frame.
  static const double step = 16;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => size;

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final image = stride ?? idle;
    final frame0 = (center.dx / step).floor();
    final at = center.translate(pull, 0);
    if (image == null) {
      context.canvas.drawCircle(at, 12, Paint()..color = fallback);
      return;
    }
    final frames = stride == null ? 1 : 4;
    final frame = frame0 % frames;
    final w = image.width / frames;
    context.canvas.drawImageRect(
      image,
      art.shift(Offset(frame * w, 0)),
      Rect.fromCenter(center: at, width: size.width, height: size.height),
      Paint()..filterQuality = FilterQuality.medium,
    );
  }
}
