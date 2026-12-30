/// The record screen's MAP view (founder 2-Oct: "see the map during the
/// run, toggleable"). NUMBERS stays the default and the first-class screen;
/// MAP swaps the middle of it for the follow-the-runner map under a compact
/// hero strip. The header (phase, heart rate and zone, total), the LAP /
/// BEGIN REPS button and Pause / Stop are the record screen's own and do not
/// move. The map exists only while this widget is built and the app is in
/// the foreground; with the screen off nothing renders and no map is alive.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../map/map_surface.dart';
import '../map/retrace_tracker.dart' show RetraceInput;
import '../map/route_builder.dart';
import '../state/live_route.dart';
import '../theme/theme.dart';

/// The biggest number for the phase, as the NUMBERS layout would show it.
///
/// Free and Trail have no single biggest number (founder 3-Oct): distance,
/// time and average pace are [figures], equal in size, distance first. [text]
/// and [label] then carry the lead figure (distance).
class LiveHero {
  const LiveHero({
    required this.text,
    required this.label,
    this.figures = const [],
  });
  final String text;
  final String label;
  final List<LiveFigure> figures;
}

/// One of an equal-size set of figures: a small label over a value.
class LiveFigure {
  const LiveFigure({required this.label, required this.value});
  final String label;
  final String value;
}

/// Distance on its own row, time and average pace side by side under it, all
/// at ONE size: the largest that fits the worst-case strings (an hour-plus
/// clock in a half-width column, a double-digit distance), never under the
/// 36 sp floor and never over [cap]. The size comes from the worst case, not
/// the live text, so it does not jump when the clock rolls past an hour.
/// [figures] is distance, time, pace; [valueKeys] the same order.
class EqualFigures extends StatelessWidget {
  const EqualFigures({
    super.key,
    required this.figures,
    required this.valueKeys,
    required this.cap,
    required this.labelColor,
    required this.valueColor,
    this.rowGap = Space.x4,
    this.distanceTrailing,
    this.stacked = false,
    this.odometer,
  }) : assert(figures.length == 3 && valueKeys.length == 3);
  final List<LiveFigure> figures;
  final List<Key> valueKeys;
  final double cap;
  final Color labelColor;
  final Color valueColor;
  final double rowGap;

  /// Sits in the free right half of the DISTANCE row (the map view's VS
  /// START), so it costs no height.
  final Widget? distanceTrailing;

  /// Distance, time and pace each on a full-width row (page 1 of the record
  /// screen, where there is room now the route readouts moved to the map).
  final bool stacked;

  /// Builds the distance value as an odometer (the golden-only variant).
  final Widget Function(TextStyle style)? odometer;

  static const double _gap = Space.x16;
  static final double floor = RunSoloType.runSize(36);

  static double _width(String text, TextStyle style) {
    final p = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    return p.width;
  }

  /// The shared size for a column [maxWidth] wide.
  ///
  /// [time] is the time on show: hours are only reserved for once it has
  /// them (Barlow's tabular digits are too wide to reserve them always).
  /// With [pace] given (time and pace side by side), the row is then shared
  /// by what each needs ([splitFor]) rather than halved, so the size holds
  /// past one hour. [textScale] is allowed for in the time's fit, so a
  /// large text size cannot run the time into the pace.
  static double sizeFor(
    double maxWidth,
    double cap, {
    required String time,
    bool stacked = false,
    String? pace,
    double textScale = 1,
  }) {
    const ref = 100.0;
    final base = _refStyle(ref);
    final half = (maxWidth - _gap) / 2;
    final split = pace == null ? null : _splitWidths(time, pace, base);
    final fit = [
      if (split != null)
        (maxWidth - _gap) / (split.$1 + split.$2) * ref / textScale
      else
        (stacked ? maxWidth : half) /
            _width(time.length > 5 ? '8:88:88' : '88:88', base) *
            ref /
            textScale,
      maxWidth / _width('88.88 mi', base) * ref,
    ].reduce((a, b) => a < b ? a : b);
    return fit.clamp(floor / textScale, cap).floorToDouble();
  }

  /// The largest size at which a two-digit distance fits a row [width] wide,
  /// before the text setting.
  static double distanceFit(double width) =>
      width / _width('88.88 mi', _refStyle(100)) * 100;

  static TextStyle _refStyle(double size) => RunSoloType.display44.copyWith(
    fontSize: size,
    fontWeight: FontWeight.w700,
  );

  /// The widths time and pace reserve once the time has hours; null before.
  static (double, double)? _splitWidths(
    String time,
    String pace,
    TextStyle style,
  ) => time.length > 5
      ? (
          _width('8:88:88', style),
          _width(pace.length > 4 ? '88:88' : '8:88', style),
        )
      : null;

  /// Flex of the time and pace columns: halves, until the time has hours.
  static (int, int) splitFor(String time, String pace) {
    final w = _splitWidths(time, pace, _refStyle(100));
    return w == null ? (1, 1) : (w.$1.round(), w.$2.round());
  }

  /// Past one hour at a large text size, halves are too narrow for the time:
  /// time and pace then share the row by what each needs.
  bool _roomForTime(TextScaler scaler) =>
      !stacked && figures[1].value.length > 5 && scaler.scale(cap) > cap;

  double _size(double width, TextScaler scaler) {
    final hours = figures[1].value.length > 5;
    return sizeFor(
      width,
      cap,
      time: figures[1].value,
      stacked: stacked,
      pace: _roomForTime(scaler) ? figures[2].value : null,
      textScale: hours ? scaler.scale(cap) / cap : 1,
    );
  }

  /// The height these figures need at their own size in a column [width]
  /// wide (never scaled down): two rows of a label over a value, or three
  /// when [stacked], with the text scale applied.
  double heightFor(BuildContext context, double width) {
    final scaler = MediaQuery.textScalerOf(context);
    double h(TextStyle style) {
      final p = TextPainter(
        text: TextSpan(text: '0', style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      return p.height;
    }

    final value = h(
      RunSoloType.display44.copyWith(
        fontSize: _size(width, scaler),
        fontWeight: FontWeight.w700,
      ),
    );
    final label = h(RunLabelScope.style(context, labelColor));
    final rows = stacked ? 3 : 2;
    return rows * (label + value) + (rows - 1) * rowGap;
  }

  Widget _one(BuildContext context, int i, TextStyle style) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      // One line, as [heightFor] counts it: "AVG PACE /km" wrapped to three at
      // text 1.3 once the time had hours.
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(
          figures[i].label,
          softWrap: false,
          style: RunLabelScope.style(context, labelColor),
        ),
      ),
      if (i == 0 && odometer != null)
        KeyedSubtree(key: valueKeys[i], child: odometer!(style))
      else
        Text(
          figures[i].value,
          key: valueKeys[i],
          softWrap: false,
          maxLines: 1,
          overflow: TextOverflow.visible,
          style: style,
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final scaler = MediaQuery.textScalerOf(context);
      final flex = _roomForTime(scaler)
          ? splitFor(figures[1].value, figures[2].value)
          : (1, 1);
      final style = RunSoloType.display44.copyWith(
        fontSize: _size(c.maxWidth, scaler),
        fontWeight: FontWeight.w700,
        color: valueColor,
      );
      if (stacked) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) SizedBox(height: rowGap),
              _one(context, i, style),
            ],
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (distanceTrailing == null)
            _one(context, 0, style)
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Flexible(child: _one(context, 0, style)),
                const SizedBox(width: _gap),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: distanceTrailing,
                    ),
                  ),
                ),
              ],
            ),
          SizedBox(height: rowGap),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(flex: flex.$1, child: _one(context, 1, style)),
              const SizedBox(width: _gap),
              Expanded(flex: flex.$2, child: _one(context, 2, style)),
            ],
          ),
        ],
      );
    },
  );
}

/// Page 2 of the record screen: the map and every route readout (distance
/// back to start, height vs start, climb, follow-route turn hints). The run
/// numbers live on page 1; nothing here repeats them. The map exists only
/// while this widget is built and the app is in the foreground; with the
/// screen off nothing renders and no map is alive.
class LiveMapView extends StatefulWidget {
  const LiveMapView({
    super.key,
    required this.maps,
    required this.track,
    required this.typeColor,
    required this.readouts,
    this.plan,
    this.terrain = false,
    this.retrace,
    this.mapBoxKey,
    this.numbers,
    this.hideMap = false,
    this.cleared,
  });

  /// Wraps the figures and readouts (not the map) so the in-run moment can
  /// clear what its band would cut through; null leaves them as they are.
  final Widget Function(Widget)? cleared;

  /// Keys the map's box (tests and layout checks find it by this).
  final GlobalKey? mapBoxKey;

  /// The run numbers (distance, time, pace) above the map, big. They take the
  /// room the map does not: the map is capped at [mapFraction] of the height.
  /// They are never shrunk under their own size (the 36 sp floor): when the
  /// route readouts leave too little room they are left off, since page 1
  /// has them, and the map takes the room (24-Oct review #9). Once left off
  /// they stay off for the run, so they never flicker with the readouts.
  final EqualFigures? numbers;

  /// No map at all, the numbers take the room. Decided by the caller from
  /// screen height and run type (stable for the run), never from live layout,
  /// so the platform view is not torn down and rebuilt mid-run.
  final bool hideMap;

  /// The most of the page's height the map may take when [numbers] is set.
  static const double minMapHeight = 72;
  static const double mapFraction = 0.4;

  final MapSurfaceFactory maps;
  final LiveRouteTrack track;

  /// The run type's colour: the route so far.
  final Color typeColor;

  /// The route readouts above the map, already styled by the record screen.
  final List<Widget> readouts;

  /// The planned line being followed, drawn under the track.
  final List<GeoPoint>? plan;

  /// Free and Trail runs: Google's terrain map instead of the night style.
  final bool terrain;

  /// The recorder's retrace state, for the map to draw (null: none).
  final RetraceInput? retrace;

  @override
  State<LiveMapView> createState() => _LiveMapViewState();
}

class _LiveMapViewState extends State<LiveMapView> with WidgetsBindingObserver {
  bool _foreground = true;

  /// The run numbers were left off for want of room. One way for the life of
  /// the page: readouts come and go mid-run (a turn line, VS START, the
  /// ghost), and the numbers must not pop in and out with them, nor the map
  /// jump between 40 % and full height (review of #393, P2-1). At most one
  /// change per run, at the first squeeze.
  bool _numbersDropped = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Screen off or app in the background: drop the map entirely (the
  /// platform view, its tiles and its camera timers go with it). It is
  /// rebuilt from the recorder's route when the screen comes back.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed;
    if (fg != _foreground) setState(() => _foreground = fg);
  }

  // A repaint boundary: the numbers around the map tick 4x/s and must not
  // repaint the map layer with them.
  Widget _map(BuildContext context) => _foreground
      ? RepaintBoundary(
          child: widget.maps.buildLive(
            context,
            track: widget.track,
            color: widget.typeColor,
            plan: widget.plan,
            terrain: widget.terrain,
            retrace: widget.retrace,
          ),
        )
      : const SizedBox.shrink(key: ValueKey('map-off'));

  // The map is display-only: it follows the runner and recentres itself. It
  // must not take touches, or its platform view eats the horizontal drags the
  // page swiper needs (17-Oct: swipe still unreliable over the map).
  Widget _mapBox(BuildContext context) => SizedBox(
    key: widget.mapBoxKey ?? const ValueKey('map-page-map'),
    child: IgnorePointer(
      key: const ValueKey('map-ignore-touches'),
      child: _map(context),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final numbers = widget.numbers;
    Widget clear(Widget w) => widget.cleared?.call(w) ?? w;
    return LayoutBuilder(
      builder: (context, page) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Every trail and route readout at once, at large text on a short
          // phone, is taller than the page: they are drawn smaller, and the
          // map (a platform view, never scaled) keeps a strip.
          if (widget.readouts.isNotEmpty)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.max(
                  0,
                  page.maxHeight - LiveMapView.minMapHeight,
                ),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: page.maxWidth,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final r in widget.readouts) ...[
                        clear(r),
                        const SizedBox(height: Space.x8),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          if (numbers == null)
            Expanded(child: _mapBox(context))
          else if (widget.hideMap)
            Expanded(
              child: LayoutBuilder(
                builder: (context, c) => Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: SizedBox(width: c.maxWidth, child: clear(numbers)),
                  ),
                ),
              ),
            )
          else
            Expanded(
              child: LayoutBuilder(
                builder: (context, c) {
                  final mapH = c.maxHeight * LiveMapView.mapFraction;
                  final room = c.maxHeight - mapH - Space.x8;
                  if (!_numbersDropped &&
                      numbers.heightFor(context, c.maxWidth) > room) {
                    _numbersDropped = true;
                  }
                  final fits = !_numbersDropped;
                  // Same three children either way, so the map's platform
                  // view is kept, not rebuilt, when a readout comes or goes.
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: fits ? room : 0,
                        child: fits
                            ? Align(
                                alignment: Alignment.centerLeft,
                                child: clear(numbers),
                              )
                            : null,
                      ),
                      SizedBox(height: fits ? Space.x8 : 0),
                      SizedBox(
                        height: fits ? mapH : c.maxHeight,
                        child: _mapBox(context),
                      ),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
