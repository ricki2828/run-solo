/// Home's one pastel tile (Ledger spec): pages that rotate over a fixed
/// footer, so Start never leaves the screen.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/ledger_tokens.dart';
import '../theme/supreme.dart';
import '../theme/theme.dart';
import 'count_up_text.dart';
import 'home_motion/motion_kit.dart';

/// One page of the hero. [lines] sit under the title.
class HeroPage {
  const HeroPage({
    required this.id,
    required this.kicker,
    required this.title,
    this.lines = const [],
    this.shortLines,
    this.onTap,
    this.counts = true,
    this.rises = false,
    this.motion,
  });

  /// The title rises out of its line when the page first shows (a figure
  /// that does not count up: "5K 23:03").
  final bool rises;

  /// The page's own move, played once when it first shows.
  final HeroMotion? motion;

  /// False where the title is a name that holds a number ("Yasso 800s").
  final bool counts;

  final String id;
  final String kicker;
  final String title;
  final List<String> lines;

  /// What a short phone ([HeroPage.isShort]) shows instead of [lines], so
  /// the last run card under the hero still shows on the first screen; null
  /// shows the first two of [lines] there (the rest are on Progress or the
  /// cards below the hero).
  final List<String>? shortLines;
  final VoidCallback? onTap;

  /// A phone this short or shorter (logical px) gets [shortLines]: a
  /// 360x640 phone does, a 360x800 one does not.
  static const double shortHeight = 700;

  static bool isShort(BuildContext context) =>
      MediaQuery.sizeOf(context).height <= shortHeight;
}

/// Capitals for a hero title, keeping units and the "x" of "4x4" lower case:
/// "NORWEGIAN 4x4", "8 × 400 m", "6.00 km".
String heroCase(String s) => s
    .toUpperCase()
    .replaceAllMapped(
      RegExp(r'(\d ?)(KM|MIN|MI|M)\b'),
      (m) => '${m[1]}${m[2]!.toLowerCase()}',
    )
    .replaceAllMapped(RegExp(r'(\d)X(\d)'), (m) => '${m[1]}x${m[2]}');

/// Which pages the hero shows: [lead] (next, last), then up to
/// [heroExtraPages] insights that have data, then [fill] (lanes, race) in any
/// spare slots. A null insight has no data. [held] slots are kept empty for
/// insights still being worked out, so a page being read is never bumped.
List<HeroPage> heroSlots({
  required List<HeroPage> lead,
  required List<HeroPage?> insights,
  required List<HeroPage?> fill,
  int held = 0,
}) {
  final shown = insights.nonNulls.take(heroExtraPages).toList();
  final spare = heroExtraPages - shown.length - held;
  return [...lead, ...shown, ...fill.nonNulls.take(spare < 0 ? 0 : spare)];
}

const int heroExtraPages = 3;

/// A hero page's move (the companion's loops): it plays once, the first time
/// the page is on screen, and rests on its last frame. Each is drawn from
/// figures the page already states, never invented.
sealed class HeroMotion {
  const HeroMotion();

  /// Inside the hero's turn ([Ledger.heroAdvance]), so a page never turns
  /// mid-move.
  static const Duration duration = Duration(milliseconds: 800);
  static const double height = 40;
}

/// Seven day bars, oldest first, today last (the week loop).
class HeroDayBars extends HeroMotion {
  const HeroDayBars({required this.values, required this.letters});
  final List<double> values;

  /// "M", "T"... under each bar.
  final List<String> letters;
}

/// Time in Z1..Z5 sweeping across (the loops' zone strip).
class HeroZoneSweep extends HeroMotion {
  const HeroZoneSweep({required this.seconds, required this.colors});
  final List<double> seconds;
  final List<Color> colors;
}

/// Places on a 0-100 track, strongest first (the lanes' percentiles).
class HeroTrackDots extends HeroMotion {
  const HeroTrackDots(this.dots);
  final List<(int, Color)> dots;
}

class HomeHero extends StatefulWidget {
  const HomeHero({super.key, required this.pages, required this.footer});

  /// Only pages with something real to show; never empty.
  final List<HeroPage> pages;

  /// Start and Change under every page; told which page is showing.
  final Widget Function(HeroPage page) footer;

  @override
  State<HomeHero> createState() => _HomeHeroState();
}

class _HomeHeroState extends State<HomeHero> with WidgetsBindingObserver {
  /// Nothing turns while nobody can see it: another tab, a screen on top,
  /// or the app in the background.
  bool _covered = false;
  bool _background = false;

  /// The page showing, by id: pages arrive as their data loads, and the one
  /// being read must not change under the runner.
  String? _id;
  Timer? _timer;
  bool _still = false;

  /// A screen reader is on: turning pages would pull its focus away.
  bool _reading = false;

  /// Off while an ancestor has stopped tickers (the shell's hidden tabs).
  bool _ticking = true;

  /// Slower than this is a wobble of the finger, not a swipe.
  static const double _swipeVelocity = 300;

  int get _index {
    final i = widget.pages.indexWhere((p) => p.id == _id);
    return i < 0 ? 0 : i;
  }

  bool get _rotates =>
      !_still &&
      !_reading &&
      _ticking &&
      !_covered &&
      !_background &&
      widget.pages.length > 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _background = state != AppLifecycleState.resumed;
    // Back again: a full wait before the first turn.
    _arm();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The in-app "Reduced motion" setting arrives here too (main.dart).
    _still = MediaQuery.disableAnimationsOf(context);
    _reading = MediaQuery.accessibleNavigationOf(context);
    _ticking = TickerMode.valuesOf(context).enabled;
    _covered = !(ModalRoute.of(context)?.isCurrent ?? true);
    _arm();
  }

  @override
  void didUpdateWidget(HomeHero old) {
    super.didUpdateWidget(old);
    // Rebuilds are frequent: only start or stop, never restart the wait.
    if (!_rotates) {
      _timer?.cancel();
      _timer = null;
    } else if (_timer == null) {
      _arm();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  void _arm([Duration wait = Ledger.heroAdvance]) {
    _timer?.cancel();
    _timer = null;
    if (!_rotates) return;
    _timer = Timer(wait, () {
      if (!mounted) return;
      _step(1);
      _arm();
    });
  }

  /// Keeps the pages' state (a figure already counted) as the fade around
  /// them is re-keyed on each turn.
  final GlobalKey _stack = GlobalKey();

  /// The first page is there at once; only a change of page fades in.
  bool _stepped = false;

  void _step(int by) {
    final n = widget.pages.length;
    setState(() {
      _stepped = true;
      _id = widget.pages[(_index + by) % n].id;
    });
  }

  /// A touch holds the page; rotation comes back after the last one.
  void _touched() => _arm(Ledger.heroResumeAfterTouch);

  @override
  Widget build(BuildContext context) {
    final pages = widget.pages;
    final index = _index;
    final page = pages[index];
    // Sized to the tallest page, so the footer and what follows never jump.
    // Pages not showing are offstage: not painted, tapped or read out.
    Widget body = IndexedStack(
      key: _stack,
      index: index,
      children: [
        // Keyed by page: when an insight lands and the pages shift, each
        // page keeps its own played-once state.
        for (final p in pages)
          KeyedSubtree(
            key: ValueKey('hero-body-${p.id}'),
            child: _PageBody(
              p,
              shown: p == page && p.counts,
              visible: p == page,
            ),
          ),
      ],
    );
    if (!_still && _stepped) {
      body = TweenAnimationBuilder<double>(
        key: ValueKey(page.id),
        tween: Tween(begin: 0, end: 1),
        duration: Ledger.standard,
        curve: Ledger.curve,
        builder: (context, v, child) => Opacity(opacity: v, child: child),
        child: body,
      );
    }
    return Listener(
      onPointerDown: (_) => _touched(),
      onPointerUp: (_) => _touched(),
      child: Container(
        key: const ValueKey('home-hero'),
        width: double.infinity,
        padding: const EdgeInsets.all(Ledger.heroPad),
        decoration: BoxDecoration(
          color: SupremeTheme.maybeOf(context)?.accentSoft ?? Ledger.hero,
          borderRadius: BorderRadius.circular(
            SupremeTheme.maybeOf(context) == null
                ? Ledger.radiusHero
                : SupremeShapes.rLg,
          ),
          border: SupremeTheme.maybeOf(context) == null
              ? null
              : Border.all(color: SupremePalette.run.withValues(alpha: 0.18)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: page.onTap,
              onHorizontalDragEnd: pages.length < 2
                  ? null
                  : (d) {
                      final v = d.primaryVelocity ?? 0;
                      if (v.abs() >= _swipeVelocity) _step(v < 0 ? 1 : -1);
                    },
              child: KeyedSubtree(
                key: ValueKey('hero-page-${page.id}'),
                child: body,
              ),
            ),
            const SizedBox(height: Space.x16),
            widget.footer(page),
            if (pages.length > 1) ...[
              const SizedBox(height: Space.x16),
              Semantics(
                container: true,
                label: 'Card ${index + 1} of ${pages.length}',
                onIncrease: () => _step(1),
                onDecrease: () => _step(-1),
                child: Row(
                  children: [
                    for (var i = 0; i < pages.length; i++)
                      Container(
                        width: i == index ? 18 : 6,
                        height: 6,
                        margin: const EdgeInsets.only(right: 6),
                        decoration: BoxDecoration(
                          color: i == index
                              ? Ledger.heroInk
                              : Ledger.heroInkMuted.withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PageBody extends StatelessWidget {
  const _PageBody(this.page, {required this.shown, required this.visible});
  final bool shown;

  /// The page is the one showing (its move may play).
  final bool visible;
  final HeroPage page;

  // Full ink on the pastel, for the pixel contrast check.
  static final TextStyle _kicker = RunSoloType.kicker.copyWith(
    color: Ledger.heroInk,
  );

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(page.kicker, key: const ValueKey('hero-kicker'), style: _kicker),
      const SizedBox(height: Space.x8),
      if (page.rises)
        PlayOnce(
          key: ValueKey('hero-rise-${page.id}'),
          play: visible,
          duration: HeroMotion.duration,
          builder: (context, t) => RiseReveal(
            p: seg(t, 0, 0.6),
            child: _FittedTitle(heroCase(page.title), play: false),
          ),
        )
      else
        _FittedTitle(heroCase(page.title), play: shown),
      for (final line
          in HeroPage.isShort(context)
              ? page.shortLines ?? page.lines.take(2)
              : page.lines) ...[
        const SizedBox(height: Space.x8),
        Text(
          line,
          style: RunSoloType.body15.copyWith(color: Ledger.heroInkMuted),
        ),
      ],
      if (page.motion case final motion?) ...[
        const SizedBox(height: Space.x12),
        // Full width: the page's column is start-aligned, and a painter
        // given no width draws nothing.
        SizedBox(
          width: double.infinity,
          child: ExcludeSemantics(
            child: PlayOnce(
              key: ValueKey('hero-motion-${page.id}'),
              play: visible,
              duration: HeroMotion.duration,
              builder: (context, t) => _Motion(motion, t: t),
            ),
          ),
        ),
      ],
    ],
  );
}

class _Motion extends StatelessWidget {
  const _Motion(this.motion, {required this.t});
  final HeroMotion motion;
  final double t;

  @override
  Widget build(BuildContext context) {
    final quiet = Ledger.heroInkMuted.withValues(alpha: 0.45);
    return switch (motion) {
      HeroDayBars(:final values, :final letters) => Column(
        key: const ValueKey('hero-day-bars'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: HeroMotion.height - 16,
            child: CustomPaint(
              painter: DayBarsPainter(
                values: values,
                highlight: values.length - 1,
                color: Ledger.heroInk,
                quiet: quiet,
                stub: quiet,
                t: t,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              for (final (i, l) in letters.indexed)
                Expanded(
                  child: Text(
                    l,
                    textAlign: TextAlign.center,
                    style: RunSoloType.kicker.copyWith(
                      color: i == letters.length - 1
                          ? Ledger.heroInk
                          : Ledger.heroInkMuted,
                      height: 1.1,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
      HeroZoneSweep(:final seconds, :final colors) => SizedBox(
        key: const ValueKey('hero-zone-sweep'),
        height: 10,
        child: CustomPaint(
          painter: ZoneSweepPainter(
            seconds: seconds,
            colors: colors,
            track: quiet,
            t: t,
          ),
        ),
      ),
      HeroTrackDots(:final dots) => SizedBox(
        key: const ValueKey('hero-track-dots'),
        height: 20,
        child: CustomPaint(
          painter: TrackDotsPainter(
            dots: dots,
            track: quiet,
            ring: SupremeTheme.maybeOf(context)?.accentSoft ?? Ledger.hero,
            t: t,
          ),
        ),
      ),
    };
  }
}

/// A title that wraps between words and shrinks until its longest word fits:
/// a long session name is never clipped or broken mid-word (spec R6).
class _FittedTitle extends StatelessWidget {
  const _FittedTitle(this.text, {required this.play});
  final bool play;
  final String text;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // A short phone: a tighter title, so the last run fits under the hero.
      final short = HeroPage.isShort(context);
      final base = RunSoloType.display64.copyWith(color: Ledger.heroInk);
      final style = short
          ? base.copyWith(fontSize: base.fontSize! * 0.8)
          : base;
      final scaler = MediaQuery.textScalerOf(context);
      var widest = 0.0;
      for (final word in text.split(' ')) {
        final painter = TextPainter(
          text: TextSpan(text: word, style: style),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
        )..layout();
        if (painter.width > widest) widest = painter.width;
        painter.dispose();
      }
      final fit = widest <= box.maxWidth ? 1.0 : box.maxWidth / widest;
      return CountUpText(
        text,
        textKey: const ValueKey('hero-title'),
        play: play,
        style: style.copyWith(fontSize: style.fontSize! * fit * 0.98),
      );
    },
  );
}
