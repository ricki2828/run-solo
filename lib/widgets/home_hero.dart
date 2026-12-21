/// Home's one pastel tile (Ledger spec): pages that rotate over a fixed
/// footer, so Start never leaves the screen.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supreme_visuals/supreme_visuals.dart' show SettleDots;

import '../theme/hero_colour.dart';
import '../theme/ledger_tokens.dart';
import '../theme/supreme.dart';
import '../theme/theme.dart';
import 'count_up_text.dart';
import 'fade_in.dart';
import 'home_motion/motion_kit.dart';
import 'scroll_compress.dart';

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
    this.visual,
    this.chip,
    this.ghost,
  });

  /// A numeral ghosted behind the tile's bottom-right corner (the "8" of
  /// "8 × 400 m"); null shows none.
  final String? ghost;

  /// The title rises out of its line when the page first shows (a figure
  /// that does not count up: "5K 23:03").
  final bool rises;

  /// The page's one picture (a visual from the shared kit), told whether
  /// it is the page showing (it plays once, calm, the first time it is) and
  /// whether the phone is short ([isShort]: a compact picture, so the last
  /// run card still shows under the hero).
  final Widget Function(bool play, bool compact)? visual;

  /// A delta beside the kicker ("+11% vs usual").
  final Widget? chip;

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

class HomeHero extends StatefulWidget {
  const HomeHero({
    super.key,
    required this.pages,
    required this.footer,
    this.scroll,
  });

  /// The screen's scroll: the page text trails it (0.15x, 12 dp at most).
  final ScrollCompress? scroll;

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
      body = FadeIn(
        key: ValueKey(page.id),
        duration: Ledger.standard,
        curve: Ledger.curve,
        child: body,
      );
    }
    return Listener(
      onPointerDown: (_) => _touched(),
      onPointerUp: (_) => _touched(),
      child: Container(
        key: const ValueKey('home-hero'),
        width: double.infinity,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: HeroColour.cobalt,
          borderRadius: BorderRadius.circular(
            SupremeTheme.maybeOf(context) == null
                ? Ledger.radiusHero
                : SupremeShapes.rLg,
          ),
        ),
        child: Stack(
          children: [
            if (page.ghost case final ghost?)
              Positioned(
                right: -Space.x16,
                bottom: -Space.x32,
                child: ExcludeSemantics(
                  child: Text(
                    ghost,
                    key: const ValueKey('hero-ghost'),
                    softWrap: false,
                    // A decoration: it does not grow with the text size.
                    textScaler: TextScaler.noScaling,
                    style: RunSoloType.display96.copyWith(
                      fontSize: 280,
                      color: HeroColour.ghost,
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(Ledger.heroPad),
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
                            if (v.abs() >= _swipeVelocity) {
                              _step(v < 0 ? 1 : -1);
                            }
                          },
                    child: KeyedSubtree(
                      key: ValueKey('hero-page-${page.id}'),
                      child: widget.scroll == null
                          ? body
                          : ScrollParallax(scroll: widget.scroll!, child: body),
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
                      child: SettleDots(
                        count: pages.length,
                        index: index,
                        active: HeroColour.onField,
                        idle: HeroColour.mark,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PageBody extends StatelessWidget {
  const _PageBody(this.page, {required this.shown, required this.visible});
  final bool shown;

  /// The page is the one showing (its picture may play).
  final bool visible;
  final HeroPage page;

  /// The title's rise ("5K 23:03"): as long as the old page moves were.
  static const Duration _rise = Duration(milliseconds: 800);

  // White on cobalt (4.81:1), for the pixel contrast check.
  static final TextStyle _kicker = RunSoloType.kicker.copyWith(
    color: HeroColour.onField,
  );

  @override
  Widget build(BuildContext context) {
    final visual = page.visual;
    final chip = page.chip;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                page.kicker,
                key: const ValueKey('hero-kicker'),
                style: _kicker,
              ),
            ),
            if (chip != null) ...[const SizedBox(width: Space.x8), chip],
          ],
        ),
        const SizedBox(height: Space.x8),
        if (page.rises)
          PlayOnce(
            key: ValueKey('hero-rise-${page.id}'),
            play: visible,
            duration: _rise,
            builder: (context, t) => RiseReveal(
              p: seg(t, 0, 0.6),
              child: _FittedTitle(heroCase(page.title), play: false),
            ),
          )
        else
          _FittedTitle(heroCase(page.title), play: shown),
        if (visual != null) ...[
          const SizedBox(height: Space.x12),
          // Full width: a painter given no width draws nothing.
          SizedBox(
            key: ValueKey('hero-visual-${page.id}'),
            width: double.infinity,
            child: visual(visible, HeroPage.isShort(context)),
          ),
        ],
        for (final line
            in HeroPage.isShort(context)
                ? page.shortLines ?? page.lines.take(2)
                : page.lines) ...[
          const SizedBox(height: Space.x8),
          Text(
            line,
            style: RunSoloType.body15.copyWith(color: HeroColour.onField),
          ),
        ],
      ],
    );
  }
}

/// A title that wraps between words and shrinks until its longest word fits:
/// a long session name is never clipped or broken mid-word (spec R6).
class _FittedTitle extends StatelessWidget {
  static final RegExp _figureUnit = RegExp(r'\d ?(km|m|min|mi)$');

  const _FittedTitle(this.text, {required this.play});
  final bool play;
  final String text;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // A short phone: a tighter title, so the last run fits under the hero.
      final short = HeroPage.isShort(context);
      final base = RunSoloType.display64.copyWith(color: HeroColour.onField);
      final style = short
          ? base.copyWith(fontSize: base.fontSize! * 0.8)
          : base;
      final scaler = MediaQuery.textScalerOf(context);
      var widest = 0.0;
      // A title that ends in a figure and its unit ("8 × 400 m", "10 × 1000
      // m") is one unit: it shrinks to stay on one line rather than strand
      // its unit on a second one at 1.3 text.
      for (final word
          in _figureUnit.hasMatch(text) ? [text] : text.split(' ')) {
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
