import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:supreme_kit/supreme_kit.dart';

import '../brand/track_bend.dart';
import '../brand/track_bend_paths.dart';
import '../theme/lanes.dart' show readableOn;
import '../theme/ledger_tokens.dart';
import '../theme/supreme.dart';
import '../theme/theme.dart';
import 'count_up_text.dart';
import 'pressable.dart';
import 'scroll_compress.dart';

/// [done] is the filled green "all set" pill (setup rows); [ok] is the quiet
/// raised pill.
enum PillTone { ok, done, warn, danger, muted }

/// Status pill: warn / ok / danger (design brief §5).
class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.label, required this.tone});
  final String label;
  final PillTone tone;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final (Color fg, Color bg) = switch (tone) {
      PillTone.ok => (t.inkPrimary, t.bgRaised),
      PillTone.done => (readableOn(t.semImproving), t.semImproving),
      PillTone.warn => (t.bgBase, t.semWarn),
      PillTone.danger => (readableOn(t.semDanger), t.semDanger),
      PillTone.muted => (t.inkMuted, t.bgRaised),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Space.x12, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(Radii.pill),
      ),
      child: Text(label, style: RunSoloType.micro11.copyWith(color: fg)),
    );
  }
}

/// Micro label + display44 tabular number.
class StatTile extends StatelessWidget {
  const StatTile({
    super.key,
    required this.label,
    required this.value,
    this.valueColor,
    this.labelColor,
    this.size = 44,
    this.align = CrossAxisAlignment.start,
    this.countUp = false,
  });
  final String label;
  final String value;

  /// The figure counts up from zero ([CountUpText]); off, it is as given.
  final bool countUp;
  final Color? valueColor;
  final Color? labelColor;
  final double size;
  final CrossAxisAlignment align;

  TextStyle _figure(RunSoloTokens t) => RunSoloType.display44.copyWith(
    fontSize: size,
    color: valueColor ?? t.inkPrimary,
  );

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Column(
      crossAxisAlignment: align,
      mainAxisSize: MainAxisSize.min,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: align == CrossAxisAlignment.end
              ? Alignment.centerRight
              : Alignment.centerLeft,
          child: countUp
              ? CountUpText(value, style: _figure(t))
              : Text(value, softWrap: false, style: _figure(t)),
        ),
        const SizedBox(height: Space.x4),
        Text(
          label.toUpperCase(),
          style: RunSoloType.micro11.copyWith(
            color: labelColor ?? t.inkSecondary,
          ),
        ),
      ],
    );
  }
}

/// The Track Bend mark (brand, `lib/brand/track_bend_paths.dart`): five zone
/// lanes of a 400 m bend, open to the right.
class TrackBendMark extends StatelessWidget {
  const TrackBendMark({super.key, this.height = 48});
  final double height;

  @override
  Widget build(BuildContext context) =>
      _TrackBendBox(height: height, progress: null);
}

/// The Track Bend mark drawing itself once: the lanes run round the bend,
/// outer Z1 first, the inner lanes chasing (the intro's draw, scaled for a
/// screen). Reduced motion shows the finished [TrackBendMark] at once.
class TrackBendDrawMark extends StatefulWidget {
  const TrackBendDrawMark({super.key, this.height = 96});
  final double height;

  @override
  State<TrackBendDrawMark> createState() => _TrackBendDrawMarkState();
}

class _TrackBendDrawMarkState extends State<TrackBendDrawMark>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.of(context).disableAnimations) {
      _c.value = 1;
    } else {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, _) => _TrackBendBox(
      height: widget.height,
      progress: [
        for (var i = 0; i < TrackBendGeometry.laneCount; i++)
          Curves.easeOutCubic.transform(
            ((_c.value * 900 - i * 90) / 540).clamp(0.0, 1.0),
          ),
      ],
    ),
  );
}

class _TrackBendBox extends StatelessWidget {
  const _TrackBendBox({required this.height, required this.progress});
  final double height;
  final List<double>? progress;

  @override
  Widget build(BuildContext context) {
    final colors = trackBendColors(Theme.of(context).brightness);
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size(
          TrackBendGeometry.markWidth / TrackBendGeometry.markHeight * height,
          height,
        ),
        painter: _TrackBendPainter(colors, progress),
      ),
    );
  }
}

class _TrackBendPainter extends CustomPainter {
  _TrackBendPainter(this.colors, this.progress);
  final List<Color> colors;
  final List<double>? progress;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.height / TrackBendGeometry.markHeight);
    paintTrackBendLanes(canvas, colors: colors, progress: progress);
  }

  @override
  bool shouldRepaint(_TrackBendPainter old) =>
      old.colors != colors || old.progress != progress;
}

/// Full-bleed 2 px Bone rule with a 24 px gap (design brief §2.2).
class LapLineDivider extends StatelessWidget {
  const LapLineDivider({super.key, this.gapAt = 0.5});
  final double gapAt;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return SizedBox(
      height: 2,
      child: CustomPaint(painter: _LapLinePainter(t.inkPrimary, gapAt)),
    );
  }
}

class _LapLinePainter extends CustomPainter {
  _LapLinePainter(this.color, this.gapAt);
  final Color color;
  final double gapAt;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 2;
    final gx = size.width * gapAt;
    canvas.drawLine(Offset(0, 1), Offset(gx - 12, 1), p);
    canvas.drawLine(Offset(gx + 12, 1), Offset(size.width, 1), p);
  }

  @override
  bool shouldRepaint(_LapLinePainter old) =>
      old.color != color || old.gapAt != gapAt;
}

enum AppTab { home, history, trend, settings }

/// The bottom bar Run, Gym and Health share (the owner's choice, card
/// b_12ede96f2764): a grey pill behind the picked tab, ordinary letters, and
/// the app's colour in the icon only. Sizes are Gym's (its tab_glide.dart).
/// The tab just chosen has its icon's inner lane run one lap in the accent and
/// stay lit.
class BottomNav extends StatelessWidget {
  const BottomNav({super.key, required this.current, required this.onSelect});
  final AppTab current;
  final ValueChanged<AppTab> onSelect;

  static const double height = 80;
  static const double pillHeight = 56;
  static const double pillInset = 10;

  static const _labels = {
    AppTab.home: 'Today',
    AppTab.history: 'History',
    AppTab.trend: 'Progress',
    AppTab.settings: 'Settings',
  };

  /// Room for the words: Gym's pill where they fit, a wider one where large
  /// text needs it, and only then smaller letters, the same size on all four
  /// tabs. Large text grows to 1.3.
  static ({double inset, TextScaler scaler}) _fit(
    BuildContext context,
    double slot,
  ) {
    const clear = 2.0, least = 2.0;
    final full = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    // Measured as Text will draw it, inherited spacing included.
    final drawn = DefaultTextStyle.of(context).style
        .merge(RunSoloType.navLabel.copyWith(fontWeight: FontWeight.w700));
    var widest = 0.0;
    for (final label in _labels.values) {
      final word = TextPainter(
        text: TextSpan(text: label, style: drawn),
        textDirection: TextDirection.ltr,
        textScaler: full,
      )..layout();
      if (word.width > widest) widest = word.width;
      word.dispose();
    }
    final inset = ((slot - widest) / 2 - clear).clamp(least, pillInset);
    final room = math.max(0.0, slot - 2 * (inset + clear));
    final size = drawn.fontSize!;
    return (
      inset: inset,
      scaler: widest <= room
          ? full
          : TextScaler.linear(full.scale(size) / size * room / widest),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    // The pill's slide; the tab colours fade over the same beat, so a label
    // lights as the pill lands. Reduced motion: both at once.
    final slide = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);
    Widget fade(Color to, Widget Function(Color) builder) =>
        TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: to),
          duration: slide,
          curve: Curves.easeOutCubic,
          builder: (context, c, _) => builder(c ?? to),
        );
    Widget tab(AppTab tab, LaneIconData icon, TextScaler scaler) {
      final label = _labels[tab]!;
      final on = tab == current;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          label: label,
          child: Pressable(
            haptic: !on,
            scale: 0.94,
            child: InkWell(
              onTap: () => onSelect(tab),
              child: SizedBox(
                height: height,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    LaneIconLap(
                      icon,
                      on: on,
                      size: 28,
                      color: on ? t.inkPrimary : t.inkMuted,
                      accent: SupremePalette.run,
                    ),
                    const SizedBox(height: 2),
                    // One line, already sized to its pill by [_fit].
                    fade(
                      on ? t.inkPrimary : t.inkMuted,
                      (c) => Text(
                        label,
                        softWrap: false,
                        textScaler: scaler,
                        style: RunSoloType.navLabel.copyWith(
                          color: c,
                          fontWeight: on ? FontWeight.w700 : FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return ColoredBox(
      color: t.bgRaised,
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, box) {
            final fit = _fit(context, box.maxWidth / AppTab.values.length);
            return Stack(
              children: [
                // The pill under the current tab slides to the one tapped
                // (220 ms, no overshoot); reduced motion moves it at once.
                Positioned.fill(
                  child: ExcludeSemantics(
                    child: AnimatedAlign(
                      key: const ValueKey('nav-pill'),
                      alignment: Alignment(
                        -1 + 2 * current.index / (AppTab.values.length - 1),
                        0,
                      ),
                      duration: slide,
                      curve: Curves.easeOutCubic,
                      child: FractionallySizedBox(
                        widthFactor: 1 / AppTab.values.length,
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: fit.inset),
                          child: DecoratedBox(
                            // Quiet on purpose: the picked tab is also darker,
                            // bolder and has its icon lit in the accent.
                            decoration: BoxDecoration(
                              color: t.bgSunken,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: const SizedBox(
                              width: double.infinity,
                              height: pillHeight,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Row(
                  children: [
                    tab(AppTab.home, LaneIcons.home, fit.scaler),
                    tab(AppTab.history, LaneIcons.history, fit.scaler),
                    tab(AppTab.trend, LaneIcons.progress, fit.scaler),
                    tab(AppTab.settings, LaneIcons.settings, fit.scaler),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// A page body that scrolls above a pinned footer (the CONTINUE button): on
/// a short phone, at a large text size or with the keyboard up the content
/// scrolls and the button stays on screen, never "BOTTOM OVERFLOWED". While
/// there is more below, the list fades out over its last 32 px so clipped
/// text reads as "more below", not as a cut line; content that fits, or a
/// list scrolled to its end, is never faded.
class PinnedFooterLayout extends StatefulWidget {
  const PinnedFooterLayout({
    super.key,
    required this.content,
    required this.footer,
  });
  final List<Widget> content;
  final List<Widget> footer;

  @override
  State<PinnedFooterLayout> createState() => _PinnedFooterLayoutState();
}

class _PinnedFooterLayoutState extends State<PinnedFooterLayout> {
  bool _moreBelow = false;

  bool _onMetrics(ScrollMetrics m) {
    final more = m.extentAfter > 0.5;
    if (more == _moreBelow) return false;
    // The first metrics of a list that overflows arrive during layout, where
    // setState is an error ("Build scheduled during frame"): wait one frame.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted && more != _moreBelow) setState(() => _moreBelow = more);
      });
    } else {
      setState(() => _moreBelow = more);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final list = NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _onMetrics(n.metrics),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => _onMetrics(n.metrics),
        child: ListView(children: widget.content),
      ),
    );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.screenGutter),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              // One tree either way: remounting the list would reset its
              // scroll position, so only the gradient changes.
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (rect) => LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        NightSession.inkPrimary,
                        NightSession.inkPrimary,
                        _moreBelow
                            ? Colors.transparent
                            : NightSession.inkPrimary,
                      ],
                      stops: [0, 1 - (32 / rect.height).clamp(0.0, 1.0), 1],
                    ).createShader(rect),
                    child: list,
                  ),
                  if (_moreBelow)
                    const SizedBox.shrink(key: ValueKey('more-below-fade')),
                ],
              ),
            ),
            const SizedBox(height: Space.x12),
            ...widget.footer,
          ],
        ),
      ),
    );
  }
}

/// The one app bar every pushed and tabbed screen uses: same height, same
/// title style (display, uppercase), a back arrow when the route can pop,
/// and at most one trailing action. Arrow and action are 48 dp minimum.
class RunAppBar extends StatelessWidget implements PreferredSizeWidget {
  const RunAppBar({
    super.key,
    this.title,
    this.titleWidget,
    this.trailing,
    this.showBack,
    this.compress,
  }) : assert(title != null || titleWidget != null);

  final String? title;

  /// Replaces [title] (Home's brand mark); same slot, same height.
  final Widget? titleWidget;
  final Widget? trailing;

  /// null = a back arrow when the route can pop.
  final bool? showBack;

  /// When given, the title shrinks as the screen scrolls (transform only: the
  /// bar keeps its height).
  final ScrollCompress? compress;

  static const double height = 64;
  static const double minTarget = 48;

  @override
  Size get preferredSize => const Size.fromHeight(height);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final back = showBack ?? (ModalRoute.canPopOf(context) ?? false);
    final Widget titleText =
        titleWidget ??
        Text(
          title!.toUpperCase(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: RunSoloType.appBarTitle.copyWith(color: t.inkPrimary),
        );
    // Light bar: ground fill, ink title in the display face, hairline under it.
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.lineHair)),
      ),
      child: AppBar(
        toolbarHeight: height,
        automaticallyImplyLeading: false,
        leadingWidth: back ? 64 : 0,
        leading: back
            ? Align(
                alignment: Alignment.centerLeft,
                child: IconButton(
                  tooltip: 'Back',
                  constraints: const BoxConstraints(
                    minWidth: minTarget,
                    minHeight: minTarget,
                  ),
                  icon: const LaneIcon(LaneIcons.back),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              )
            : null,
        titleSpacing: back ? 0 : Space.screenGutter,
        centerTitle: false,
        title: compress == null
            ? titleText
            : CompressedTitle(scroll: compress!, child: titleText),
        actions: [
          if (trailing != null)
            Padding(
              padding: const EdgeInsets.only(right: Space.screenGutter),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minWidth: minTarget,
                  minHeight: minTarget,
                ),
                child: Center(child: trailing),
              ),
            ),
        ],
      ),
    );
  }
}

/// The header of a bottom sheet: the app bar's title style and 48 dp back
/// arrow (when [onBack] is given), minus the bar itself.
class RunSheetHeader extends StatelessWidget {
  const RunSheetHeader({
    super.key,
    required this.title,
    this.onBack,
    this.backTooltip = 'Back',
  });
  final String title;
  final VoidCallback? onBack;
  final String backTooltip;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: RunAppBar.minTarget),
      child: Row(
        children: [
          if (onBack != null)
            IconButton(
              tooltip: backTooltip,
              constraints: const BoxConstraints(
                minWidth: RunAppBar.minTarget,
                minHeight: RunAppBar.minTarget,
              ),
              icon: LaneIcon(LaneIcons.back, color: t.inkPrimary),
              onPressed: onBack,
            ),
          Expanded(
            child: Text(
              title.toUpperCase(),
              style: RunSoloType.appBarTitle.copyWith(color: t.inkPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

/// The three button weights (review #20). One dialect: condensed display
/// type, uppercase, [Radii.button] corners.
/// - primary: the one action a screen exists for. Ink fill, 64 dp.
/// - secondary: the other way on (DETAILS next to DONE, SAVE next to SAVE &
///   READY UP). 2 dp ink outline, 64 dp.
/// - tertiary: small in-row actions (a map region's DELETE). Hairline
///   outline, 48 dp, sized to its label.
enum RunButtonKind { primary, secondary, tertiary }

class RunButton extends StatelessWidget {
  const RunButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = RunButtonKind.primary,
  });

  const RunButton.secondary({
    super.key,
    required this.label,
    required this.onPressed,
  }) : kind = RunButtonKind.secondary;

  const RunButton.tertiary({
    super.key,
    required this.label,
    required this.onPressed,
  }) : kind = RunButtonKind.tertiary;

  final String label;

  /// null = disabled.
  final VoidCallback? onPressed;
  final RunButtonKind kind;

  static const double height = 64;
  static const double tertiaryHeight = 48;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final shape = RoundedRectangleBorder(
      borderRadius: SupremeTheme.pill(context, Radii.button),
    );
    final text = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(label.toUpperCase(), maxLines: 1),
    );
    switch (kind) {
      case RunButtonKind.primary:
        return FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(height),
            shape: shape,
            textStyle: RunSoloType.title28,
          ),
          child: text,
        );
      case RunButtonKind.secondary:
        return OutlinedButton(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(height),
            shape: shape,
            // Ledger: a filled step, no outline; disabled drops the fill.
            backgroundColor: onLedger(t) ? Ledger.card2 : t.bgRaised,
            disabledBackgroundColor: onLedger(t) ? Ledger.card : t.bgRaised,
            foregroundColor: t.inkPrimary,
            disabledForegroundColor: t.inkDisabled,
            side: onLedger(t)
                ? BorderSide.none
                : BorderSide(
                    color: onPressed == null ? t.lineHair : t.inkPrimary,
                    width: 2,
                  ),
            textStyle: RunSoloType.title28,
          ),
          child: text,
        );
      case RunButtonKind.tertiary:
        return OutlinedButton(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, tertiaryHeight),
            padding: const EdgeInsets.symmetric(horizontal: Space.x16),
            shape: shape,
            backgroundColor: onLedger(t) ? Ledger.card2 : t.bgRaised,
            disabledBackgroundColor: onLedger(t) ? Ledger.card : t.bgRaised,
            foregroundColor: t.inkPrimary,
            disabledForegroundColor: t.inkDisabled,
            side: onLedger(t)
                ? BorderSide.none
                : BorderSide(color: t.lineHair, width: 2),
            textStyle: RunSoloType.heading19,
          ),
          child: text,
        );
    }
  }
}
