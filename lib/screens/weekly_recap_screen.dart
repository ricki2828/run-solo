import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIcons;
import 'package:supreme_visuals/supreme_visuals.dart'
    show
        Odometer,
        PlayOnce,
        barRise,
        entranceDuration,
        inOutCubic,
        motionStill,
        seg,
        settleCurve,
        settleDuration;

import '../app/format.dart';
import '../app/services.dart';
import '../platform/gateway.dart';
import '../share/share_card.dart';
import '../share/share_card_sheet.dart';
import '../state/load_source.dart';
import '../state/progress_snapshot.dart';
import '../state/week_recap.dart';
import '../theme/caps_text.dart';
import '../theme/ledger_tokens.dart';
import '../theme/supreme.dart';
import '../theme/theme.dart';
import '../widgets/home_motion/last_run_card.dart' show RouteVisual;
import '../widgets/home_motion/motion_kit.dart' show RouteReplayPainter;
import 'home_last_run.dart' show routeOf;
import 'weekly_load_page.dart';
import 'weekly_story_screen.dart' show weekLabel;

/// The slides the recap tells, in order. A slide whose figures the runs
/// cannot back is left out (never filled with a made-up number).
enum RecapSlide { week, longest, usual, pace, done }

List<RecapSlide> recapSlides(WeekRecap r) => [
  RecapSlide.week,
  if (r.longest != null) RecapSlide.longest,
  if (r.usualKm != null) RecapSlide.usual,
  if (r.paces.length >= 2) RecapSlide.pace,
  RecapSlide.done,
];

/// Ledger's paper and ink, the one blue, and the dark beat's own ground.
const Color _paper = Ledger.bg;
const Color _ink = Ledger.text;
const Color _blue = SupremePalette.run;
const Color _dark = SupremePalette.beatGround;
const Color _darkBlue = SupremePalette.beatBlue;
const Color _darkQuiet = SupremePalette.beatQuiet;

/// The wipe between slides, in the calm range (200-250 ms).
const Duration _wipe = Duration(milliseconds: 250);

double _inUnit(double km, Units u) =>
    u == Units.mi ? km * 1000 / engine.PaceFormat.metresPerMile : km;

String _num1(double km, Units u) => _inUnit(km, u).toStringAsFixed(1);

String _unitWord(Units u) => u == Units.mi ? 'mi' : 'km';

const _dayLetters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
const _dayNames = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];

/// The weekly recap, full screen: a few slides (the week, the longest run
/// with its route, the week against the usual, the pace of each run, the
/// week in four numbers) with a curtain wipe between them. Tap the right of
/// the screen or Next to go on, the left to go back. Each figure counts up or
/// draws on once, the first time its slide shows, then stays put.
///
/// Opened by name (`Routes.weeklyStory`). Every figure is worked out from
/// the runs on the phone ([buildWeekRecap]); [recap], [route] and
/// [loadWeeks] are passed in by tests, otherwise they are read from History.
class WeeklyRecapScreen extends StatefulWidget {
  const WeeklyRecapScreen({
    super.key,
    this.story,
    this.recap,
    this.route,
    this.loadWeeks,
    this.units,
    this.onShare,
  });

  /// The week to tell; null reads the last complete week from History.
  final WeeklyStory? story;
  final WeekRecap? recap;
  final RouteVisual? route;
  final List<engine.WeekLoad>? loadWeeks;
  final Units? units;

  /// Overrides the share flow (tests).
  final void Function(MomentCardData card)? onShare;

  @override
  State<WeeklyRecapScreen> createState() => _WeeklyRecapScreenState();
}

/// Read in an isolate on a phone: the route of one run, outdoors only.
RouteVisual? _routeWork(engine.RunFile run, engine.RunAnalysis a) =>
    a.indoor ? null : routeOf(run, zones: null);

class _Told {
  const _Told({required this.units, this.recap, this.route, this.weeks});
  final WeekRecap? recap;
  final RouteVisual? route;
  final List<engine.WeekLoad>? weeks;
  final Units units;
}

class _WeeklyRecapScreenState extends State<WeeklyRecapScreen> {
  Future<_Told>? _load;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load ??= widget.recap != null
        ? Future.value(
            _Told(
              recap: widget.recap,
              route: widget.route,
              weeks: widget.loadWeeks,
              units: widget.units ?? Units.km,
            ),
          )
        : _read();
  }

  Future<_Told> _read() async {
    final s = AppServices.of(context);
    final p = s.settings.settings;
    final src = await LoadSource.read(s);
    final story =
        widget.story ??
        buildProgressSnapshot(
          src.runs,
          now: src.now,
          sex: p.profileSex,
          birthYear: p.birthYear,
          units: p.units,
        ).story;
    if (story == null) return _Told(units: p.units);
    List<engine.WeekLoad>? weeks;
    try {
      weeks = src.weeksEnding(story.weekStart);
    } catch (e) {
      // A failed load read must not take the recap with it.
      debugPrint('weekly recap: no load comparison ($e)');
    }
    final recap = buildWeekRecap(
      src.runs,
      weekStart: story.weekStart,
      compare: weeks == null ? null : engine.LoadCompare.of(weeks),
    );
    RouteVisual? route;
    final longest = recap?.longest;
    if (longest != null &&
        !longest.missing &&
        longest.mode != RecordMode.treadmill) {
      try {
        route = await s.history.readRun<RouteVisual>(longest.id, _routeWork);
      } catch (e) {
        debugPrint('weekly recap: no route ($e)');
      }
    }
    return _Told(recap: recap, route: route, weeks: weeks, units: p.units);
  }

  void _share(MomentCardData card) {
    if (widget.onShare != null) return widget.onShare!(card);
    showShareCardSheet(context, data: card);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_Told>(
      future: _load,
      builder: (context, snap) {
        final told = snap.data;
        final recap = told?.recap;
        if (recap == null) {
          return _Empty(
            loading:
                !snap.hasError && snap.connectionState != ConnectionState.done,
            failed: snap.hasError,
          );
        }
        return _Deck(
          key: ValueKey('recap-${recap.weekStart.toIso8601String()}'),
          recap: recap,
          route: told!.route,
          weeks: told.weeks,
          units: told.units,
          onShare: _share,
        );
      },
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.loading, this.failed = false});
  final bool loading;
  final bool failed;

  @override
  Widget build(BuildContext context) => Scaffold(
    key: const ValueKey('weekly-recap'),
    backgroundColor: _paper,
    body: SafeArea(
      child: Column(
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: IconButton(
              key: const ValueKey('recap-close'),
              tooltip: 'Close',
              icon: const LaneIcon(LaneIcons.close, color: _ink),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ),
          const Spacer(),
          if (failed)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.x24),
              child: Text(
                "Couldn't load your recap. Close this and try again.",
                key: const ValueKey('recap-error'),
                textAlign: TextAlign.center,
                style: RunSoloType.body17.copyWith(color: _ink),
              ),
            )
          else if (!loading)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.x24),
              child: Text(
                'Your first weekly recap lands after your first full week.',
                key: const ValueKey('recap-empty'),
                textAlign: TextAlign.center,
                style: RunSoloType.body17.copyWith(color: _ink),
              ),
            ),
          const Spacer(),
        ],
      ),
    ),
  );
}

/// The slides and the wipe between them. Slides stay built once reached, so
/// a figure that has counted up never counts again when the runner goes back
/// and forward.
class _Deck extends StatefulWidget {
  const _Deck({
    super.key,
    required this.recap,
    required this.route,
    required this.weeks,
    required this.units,
    required this.onShare,
  });

  final WeekRecap recap;
  final RouteVisual? route;
  final List<engine.WeekLoad>? weeks;
  final Units units;
  final void Function(MomentCardData card) onShare;

  @override
  State<_Deck> createState() => _DeckState();
}

class _DeckState extends State<_Deck> with SingleTickerProviderStateMixin {
  /// Where the curtain is: slide `i` shows `pos - (i - 1)` of itself.
  late final AnimationController _pos = AnimationController.unbounded(
    vsync: this,
    value: 0,
  );
  int _index = 0;
  int _reached = 0;

  @override
  void dispose() {
    _pos.dispose();
    super.dispose();
  }

  void _go(int to, int count) {
    if (to < 0 || to >= count || to == _index) return;
    setState(() {
      _index = to;
      if (to > _reached) _reached = to;
    });
    if (motionStill(context)) {
      _pos.value = to.toDouble();
      return;
    }
    _pos.animateTo(to.toDouble(), duration: _wipe, curve: Curves.easeOutCubic);
  }

  Future<void> _openLoad() async {
    final weeks = widget.weeks;
    if (weeks == null) return;
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        settings: const RouteSettings(name: 'weekly-load'),
        builder: (_) => WeeklyLoadPage(weeks: weeks),
      ),
    );
    if (done == true && mounted) Navigator.of(context).maybePop();
  }

  void _share() {
    final r = widget.recap;
    final u = widget.units;
    final longest = r.longest;
    widget.onShare(
      MomentCardData(
        eyebrow: 'MY WEEK',
        big: '${_num1(r.km, u)} ${_unitWord(u)}',
        detail:
            '${r.runs} ${r.runs == 1 ? 'run' : 'runs'}'
            '${longest == null ? '' : ', longest ${_num1(longest.km, u)} ${_unitWord(u)}'}',
        colour: _blue,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.recap;
    final slides = recapSlides(r);
    final n = slides.length;
    final top = math.min(_reached, n - 1);
    return Scaffold(
      key: const ValueKey('weekly-recap'),
      backgroundColor: _paper,
      body: LayoutBuilder(
        builder: (context, box) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) {
            if (d.localPosition.dx < box.maxWidth * 0.3) {
              _go(_index - 1, n);
            } else {
              _go(_index + 1, n);
            }
          },
          child: AnimatedBuilder(
            animation: _pos,
            builder: (context, _) => Stack(
              fit: StackFit.expand,
              children: [
                for (var i = 0; i <= top; i++)
                  _Curtain(
                    key: ValueKey('recap-slide-$i'),
                    reveal: i == 0 ? 1 : (_pos.value - (i - 1)).clamp(0.0, 1.0),
                    // Only the showing slide is read out: the ones under it are
                    // still built (so a rolled figure never rolls again).
                    child: ExcludeSemantics(
                      key: ValueKey('recap-sem-$i'),
                      excluding: i != _index,
                      child: _slide(slides[i], i, n),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _slide(RecapSlide kind, int i, int n) {
    final r = widget.recap;
    final u = widget.units;
    final frame = _Frame(
      dark: kind == RecapSlide.usual,
      index: i,
      current: _index,
      count: n,
      onNext: () => _go(i + 1, n),
    );
    return switch (kind) {
      RecapSlide.week => _WeekSlide(frame: frame, recap: r, units: u),
      RecapSlide.longest => _LongestSlide(
        frame: frame,
        recap: r,
        route: widget.route,
        units: u,
      ),
      RecapSlide.usual => _UsualSlide(frame: frame, recap: r, units: u),
      RecapSlide.pace => _PaceSlide(frame: frame, recap: r, units: u),
      RecapSlide.done => _DoneSlide(
        frame: frame,
        recap: r,
        units: u,
        onShare: _share,
        onLoad: widget.weeks == null ? null : _openLoad,
      ),
    };
  }
}

/// Reveals its child from the left edge to [reveal] of the width: a hard
/// edge, no blur. Hidden at 0 but kept built.
class _Curtain extends StatelessWidget {
  const _Curtain({super.key, required this.reveal, required this.child});
  final double reveal;
  final Widget child;

  @override
  Widget build(BuildContext context) => Offstage(
    offstage: reveal <= 0,
    child: ClipRect(clipper: _CurtainClip(reveal), child: child),
  );
}

class _CurtainClip extends CustomClipper<Rect> {
  _CurtainClip(this.reveal);
  final double reveal;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * reveal, size.height);

  @override
  bool shouldReclip(_CurtainClip old) => old.reveal != reveal;
}

/// The least height a slide's body is laid out in; below it the body scrolls.
const double _minBodyHeight = 440;

/// What every slide shares: its ground, the progress segments, a kicker line,
/// close, and a Next at the foot.
class _Frame {
  const _Frame({
    required this.dark,
    required this.index,
    required this.current,
    required this.count,
    required this.onNext,
  });
  final bool dark;
  final int index;
  final int current;
  final int count;
  final VoidCallback onNext;

  Color get ground => dark ? _dark : _paper;
  Color get ink => dark ? SupremePalette.beatWhite : _ink;
  Color get quiet => dark ? SupremePalette.beatMuted : Ledger.text2;
  Color get accent => dark ? _darkBlue : _blue;

  bool get last => index == count - 1;

  Widget build(
    BuildContext context, {
    required String kicker,
    required Widget body,
    Widget? footer,
    bool scrolls = true,
  }) {
    return ColoredBox(
      color: ground,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.screenGutter,
            Space.x12,
            Space.screenGutter,
            Space.x16,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Segments(
                count: count,
                current: current,
                on: ink,
                off: ink.withValues(alpha: 0.2),
              ),
              Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: Space.x8),
                      child: Text(
                        kicker,
                        key: ValueKey('recap-kicker-$index'),
                        style: RunSoloType.kicker.copyWith(color: quiet),
                      ),
                    ),
                  ),
                  IconButton(
                    key: ValueKey('recap-close-$index'),
                    tooltip: 'Close',
                    icon: LaneIcon(LaneIcons.close, color: ink),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
              Expanded(
                // A short phone at large text scrolls rather than overflowing;
                // a taller one lays out exactly as it did.
                child: !scrolls
                    ? body
                    : LayoutBuilder(
                        builder: (context, box) =>
                            box.maxHeight >= _minBodyHeight
                            ? body
                            : SingleChildScrollView(
                                // The big figure's glyphs overhang its line box.
                                clipBehavior: Clip.none,
                                child: SizedBox(
                                  height: _minBodyHeight,
                                  child: body,
                                ),
                              ),
                      ),
              ),
              const SizedBox(height: Space.x12),
              footer ?? _NextButton(frame: this),
            ],
          ),
        ),
      ),
    );
  }
}

class _NextButton extends StatelessWidget {
  const _NextButton({required this.frame});
  final _Frame frame;

  @override
  Widget build(BuildContext context) => FilledButton(
    key: ValueKey('recap-next-${frame.index}'),
    style: FilledButton.styleFrom(
      backgroundColor: frame.ink,
      foregroundColor: frame.ground,
      minimumSize: const Size.fromHeight(56),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Ledger.radiusButton),
      ),
      textStyle: RunSoloType.title28,
    ),
    onPressed: frame.onNext,
    child: const CapsText('Next'),
  );
}

/// The slide's progress: the segments up to the showing slide fill in.
class _Segments extends StatelessWidget {
  const _Segments({
    required this.count,
    required this.current,
    required this.on,
    required this.off,
  });
  final int count;
  final int current;
  final Color on;
  final Color off;

  @override
  Widget build(BuildContext context) {
    final d = motionStill(context) ? Duration.zero : settleDuration;
    return Row(
      children: [
        for (var i = 0; i < count; i++)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: AnimatedContainer(
                key: ValueKey('recap-seg-$i'),
                duration: d,
                curve: settleCurve,
                height: 3,
                decoration: BoxDecoration(
                  color: i <= current ? on : off,
                  borderRadius: BorderRadius.circular(1.5),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// A move that plays once when its slide is first built, then holds at 1;
/// reduced motion shows the end at once.
class _Once extends StatelessWidget {
  const _Once({required this.builder});
  final Widget Function(BuildContext context, double t) builder;

  @override
  Widget build(BuildContext context) => motionStill(context)
      ? builder(context, 1)
      : PlayOnce(play: true, duration: entranceDuration, builder: builder);
}

/// The big figure and its unit, counted up once by [Odometer]; scaled down
/// to the width when text is large.
class _Figure extends StatelessWidget {
  const _Figure({
    super.key,
    required this.text,
    required this.unit,
    required this.ink,
    required this.accent,
    required this.label,
  });
  final String text;
  final String unit;
  final Color ink;
  final Color accent;
  final String label;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      // End, not baseline: a wheel has no baseline, so the unit would jump
      // when the roll ends and the digits become text.
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Odometer(
          text,
          semanticLabel: label,
          style: RunSoloType.display96.copyWith(
            fontSize: 150,
            height: 0.95,
            color: ink,
          ),
        ),
        const SizedBox(width: 8),
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Text(
            unit,
            style: RunSoloType.display44.copyWith(color: accent),
            softWrap: false,
          ),
        ),
      ],
    ),
  );
}

class _Chip extends StatelessWidget {
  const _Chip({
    super.key,
    required this.text,
    required this.ink,
    this.filled = false,
    this.fill,
  });
  final String text;
  final Color ink;
  final bool filled;
  final Color? fill;

  @override
  Widget build(BuildContext context) {
    final bg = fill ?? ink;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: filled ? bg : Colors.transparent,
        border: filled ? null : Border.all(color: ink.withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(Radii.pill),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Space.x12,
          vertical: Space.x8,
        ),
        child: Text(
          text,
          style: RunSoloType.micro11.copyWith(
            color: filled ? _readable(bg) : ink,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

Color _readable(Color fill) =>
    fill.computeLuminance() > 0.4 ? _ink : SupremePalette.beatWhite;

// ---- slide 1: the week ----------------------------------------------------

class _WeekSlide extends StatelessWidget {
  const _WeekSlide({
    required this.frame,
    required this.recap,
    required this.units,
  });
  final _Frame frame;
  final WeekRecap recap;
  final Units units;

  @override
  Widget build(BuildContext context) {
    final pct = recap.pctVsUsual;
    final f = frame;
    final peak = recap.dailyKm.fold(0.0, math.max);
    final highlight = peak <= 0 ? -1 : recap.dailyKm.indexOf(peak);
    return f.build(
      context,
      kicker: weekLabel(recap.weekStart).toUpperCase(),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Figure(
            key: const ValueKey('recap-km'),
            text: _num1(recap.km, units),
            unit: _unitWord(units),
            ink: f.ink,
            accent: f.accent,
            label: '${_num1(recap.km, units)} ${_unitWord(units)} this week',
          ),
          const SizedBox(height: Space.x12),
          Wrap(
            spacing: Space.x8,
            runSpacing: Space.x8,
            children: [
              _Chip(
                key: const ValueKey('recap-runs'),
                text: '${recap.runs} ${recap.runs == 1 ? 'RUN' : 'RUNS'}',
                ink: f.ink,
                filled: true,
              ),
              if (pct != null)
                _Chip(
                  key: const ValueKey('recap-vs-usual'),
                  text: recap.levelWithUsual
                      ? 'SAME AS USUAL'
                      : pct == 0
                      ? (recap.km > recap.usualKm!
                            ? 'JUST ABOVE USUAL'
                            : 'JUST BELOW USUAL')
                      : '${pct > 0 ? '+' : '-'}${pct.abs()}% VS USUAL',
                  ink: f.ink,
                ),
            ],
          ),
          const SizedBox(height: Space.x16),
          Expanded(
            child: _Once(
              builder: (context, t) => _DayBars(
                key: const ValueKey('recap-day-bars'),
                km: recap.dailyKm,
                highlight: highlight,
                t: t,
                units: units,
                ink: f.ink,
                accent: f.accent,
                quiet: f.accent.withValues(alpha: 0.35),
                stub: f.ink.withValues(alpha: 0.15),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Seven day bars, Monday first, rising in a short wave; the biggest day is
/// the accent, a rest day a stub.
class _DayBars extends StatelessWidget {
  const _DayBars({
    super.key,
    required this.km,
    required this.highlight,
    required this.t,
    required this.units,
    required this.ink,
    required this.accent,
    required this.quiet,
    required this.stub,
  });
  final List<double> km;
  final int highlight;
  final double t;
  final Units units;
  final Color ink;
  final Color accent;
  final Color quiet;
  final Color stub;

  @override
  Widget build(BuildContext context) {
    final peak = km.fold(0.0, math.max);
    // The value label grows with text scale; keep room for it above the
    // tallest bar (22 px up to 1.3x, as before).
    final label = MediaQuery.textScalerOf(context).scale(15) * 1.07 + 2;
    final above = math.max(22.0, label);
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final room = math.max(0.0, box.maxHeight - above);
              return Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < 7; i++)
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          if (km[i] > 0)
                            Opacity(
                              opacity: seg(t, 0.3 + i * 0.05, 0.6 + i * 0.05),
                              child: Text(
                                _num1(km[i], units),
                                maxLines: 1,
                                style: RunSoloType.heading19.copyWith(
                                  color: ink,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                          const SizedBox(height: 2),
                          Container(
                            key: ValueKey('recap-bar-$i'),
                            width: 28,
                            height: km[i] <= 0 || peak <= 0
                                ? 4
                                : math.max(
                                    6.0,
                                    room * km[i] / peak * barRise(t, i, 7),
                                  ),
                            decoration: BoxDecoration(
                              color: km[i] <= 0
                                  ? stub
                                  : (i == highlight ? accent : quiet),
                              borderRadius: BorderRadius.vertical(
                                top: Radius.circular(km[i] <= 0 ? 2 : 4),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: Space.x8),
        Row(
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: Text(
                  _dayLetters[i],
                  textAlign: TextAlign.center,
                  style: RunSoloType.label13.copyWith(
                    color: ink.withValues(alpha: 0.7),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

// ---- slide 2: the longest run ----------------------------------------------

class _LongestSlide extends StatelessWidget {
  const _LongestSlide({
    required this.frame,
    required this.recap,
    required this.route,
    required this.units,
  });
  final _Frame frame;
  final WeekRecap recap;
  final RouteVisual? route;
  final Units units;

  @override
  Widget build(BuildContext context) {
    final f = frame;
    final run = recap.longest!;
    final pace = run.km >= 1 && run.movingMs > 0
        ? Fmt.paceUnit(run.paceSecPerKm, units)
        : null;
    final day = _dayNames[run.start.weekday - 1];
    final rt = route;
    return f.build(
      context,
      kicker: 'LONGEST RUN · $day',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Figure(
            key: const ValueKey('recap-longest'),
            text: _num1(run.km, units),
            unit: _unitWord(units),
            ink: f.ink,
            accent: f.accent,
            label: 'Longest run ${_num1(run.km, units)} ${_unitWord(units)}',
          ),
          const SizedBox(height: Space.x12),
          Wrap(
            spacing: Space.x8,
            runSpacing: Space.x8,
            children: [
              _Chip(
                key: const ValueKey('recap-longest-chip'),
                text: [Fmt.clock(run.movingMs), ?pace].join(' · '),
                ink: f.ink,
              ),
            ],
          ),
          const SizedBox(height: Space.x16),
          Expanded(
            child: rt == null
                ? Align(
                    alignment: Alignment.topLeft,
                    child: Text(
                      "The route isn't available for this run.",
                      key: const ValueKey('recap-no-route'),
                      style: RunSoloType.body15.copyWith(color: f.quiet),
                    ),
                  )
                : _Once(
                    builder: (context, t) => CustomPaint(
                      key: const ValueKey('recap-route'),
                      size: Size.infinite,
                      painter: RouteReplayPainter(
                        route: rt.replayIn([
                          for (var i = 0; i < rt.points.length - 1; i++)
                            f.accent,
                        ]),
                        t: t,
                        ground: f.ink.withValues(alpha: 0.15),
                        head: f.ink,
                        headRing: f.ground,
                        stroke: 4,
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

// ---- slide 3: this week against the usual (the dark beat) -----------------

class _UsualSlide extends StatelessWidget {
  const _UsualSlide({
    required this.frame,
    required this.recap,
    required this.units,
  });
  final _Frame frame;
  final WeekRecap recap;
  final Units units;

  @override
  Widget build(BuildContext context) {
    final f = frame;
    final usual = recap.usualKm!;
    final diff = recap.km - usual;
    final shown = _inUnit(diff, units);
    final level = recap.levelWithUsual;
    final text = level
        ? '0.0'
        : '${shown > 0 ? '+' : '-'}${shown.abs().toStringAsFixed(1)}';
    final words = level
        ? 'ABOUT YOUR USUAL ${_num1(usual, units)}'
        : '${shown > 0 ? 'MORE' : 'LESS'} THAN YOUR USUAL '
              '${_num1(usual, units)}';
    final peak = math.max(usual, recap.km);
    return f.build(
      context,
      kicker: 'THIS WEEK VS YOUR USUAL',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Figure(
            key: const ValueKey('recap-diff'),
            text: text,
            unit: _unitWord(units),
            ink: f.ink,
            accent: f.accent,
            label: words.toLowerCase(),
          ),
          const SizedBox(height: Space.x12),
          Wrap(
            children: [
              _Chip(
                key: const ValueKey('recap-diff-chip'),
                text: words,
                ink: f.ink,
                filled: true,
                fill: SupremePalette.beatWhite,
              ),
            ],
          ),
          const SizedBox(height: Space.x16),
          Expanded(
            child: _Once(
              builder: (context, t) => Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _CompareBar(
                      key: const ValueKey('recap-usual-bar'),
                      label: 'USUAL ${_num1(usual, units)}',
                      fraction: usual / peak,
                      rise: barRise(t, 0, 2),
                      colour: _darkQuiet,
                      ink: f.ink,
                    ),
                  ),
                  const SizedBox(width: Space.x16),
                  Expanded(
                    child: _CompareBar(
                      key: const ValueKey('recap-week-bar'),
                      label: 'THIS WEEK ${_num1(recap.km, units)}',
                      fraction: recap.km / peak,
                      rise: barRise(t, 1, 2),
                      colour: _darkBlue,
                      ink: f.ink,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CompareBar extends StatelessWidget {
  const _CompareBar({
    super.key,
    required this.label,
    required this.fraction,
    required this.rise,
    required this.colour,
    required this.ink,
  });
  final String label;
  final double fraction;
  final double rise;
  final Color colour;
  final Color ink;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: FractionallySizedBox(
            heightFactor: (fraction * rise).clamp(0.01, 1.0),
            widthFactor: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colour,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(8),
                ),
              ),
            ),
          ),
        ),
      ),
      const SizedBox(height: Space.x8),
      Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: RunSoloType.heading19.copyWith(color: ink, fontSize: 16),
      ),
    ],
  );
}

// ---- slide 4: the pace of each run -----------------------------------------

class _PaceSlide extends StatelessWidget {
  const _PaceSlide({
    required this.frame,
    required this.recap,
    required this.units,
  });
  final _Frame frame;
  final WeekRecap recap;
  final Units units;

  @override
  Widget build(BuildContext context) {
    final f = frame;
    final avg = recap.avgPace!;
    final usual = recap.usualPace;
    String? versus;
    if (usual != null) {
      final d = engine.PaceFormat.toUnit(avg - usual, _eu(units)).round();
      if (d.abs() >= 3) {
        versus =
            '${d.abs()} S/${_unitWord(units).toUpperCase()} '
            '${d < 0 ? 'FASTER' : 'SLOWER'} THAN USUAL';
      }
    }
    return f.build(
      context,
      kicker: 'AVERAGE PACE',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Figure(
            key: const ValueKey('recap-pace'),
            text: Fmt.pace(avg, units),
            unit: '/ ${_unitWord(units)}',
            ink: f.ink,
            accent: f.accent,
            label: 'Average pace ${Fmt.paceUnit(avg, units)}',
          ),
          const SizedBox(height: Space.x12),
          if (versus != null)
            Wrap(
              children: [
                _Chip(
                  key: const ValueKey('recap-pace-chip'),
                  text: versus,
                  ink: f.ink,
                  filled: true,
                ),
              ],
            ),
          const SizedBox(height: Space.x16),
          Expanded(
            child: _Once(
              builder: (context, t) => CustomPaint(
                key: const ValueKey('recap-pace-trace'),
                size: Size.infinite,
                painter: PaceTracePainter(
                  paces: recap.paces,
                  labels: [for (final p in recap.paces) Fmt.pace(p, units)],
                  t: t,
                  line: f.accent,
                  fill: f.accent.withValues(alpha: 0.15),
                  dot: f.ink,
                  text: f.ink,
                  grid: f.ink.withValues(alpha: 0.12),
                  scaler: MediaQuery.textScalerOf(context),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static engine.Units _eu(Units u) =>
      u == Units.mi ? engine.Units.mi : engine.Units.km;
}

/// One point per run, faster = higher, the line drawn left to right with its
/// dots and pace labels landing as it reaches them.
class PaceTracePainter extends CustomPainter {
  PaceTracePainter({
    required this.paces,
    required this.labels,
    required this.t,
    required this.line,
    required this.fill,
    required this.dot,
    required this.text,
    required this.grid,
    required this.scaler,
  });

  final List<double> paces;
  final List<String> labels;
  final double t;
  final Color line;
  final Color fill;
  final Color dot;
  final Color text;
  final Color grid;
  final TextScaler scaler;

  @override
  void paint(Canvas canvas, Size size) {
    final n = paces.length;
    if (n < 2) return;
    const padX = 28.0, top = 30.0, bottom = 8.0;
    final w = size.width - 2 * padX;
    final h = size.height - top - bottom;
    if (w <= 0 || h <= 0) return;
    final lo = paces.reduce(math.min), hi = paces.reduce(math.max);
    final range = math.max(hi - lo, 10.0);
    Offset at(int i) => Offset(
      padX + w * i / (n - 1),
      top + h * 0.08 + (h * 0.84) * (paces[i] - lo) / range,
    );
    for (var k = 0; k < 3; k++) {
      final y = top + h * k / 2;
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        Paint()
          ..color = grid
          ..strokeWidth = 1,
      );
    }
    final drawn = inOutCubic(seg(t, 0, 0.85)) * (n - 1);
    final pts = <Offset>[];
    for (var i = 0; i < n; i++) {
      if (i <= drawn) pts.add(at(i));
    }
    final whole = drawn.floor();
    if (whole < n - 1) {
      final a = at(whole), b = at(whole + 1);
      pts.add(Offset.lerp(a, b, drawn - whole)!);
    }
    if (pts.length >= 2) {
      final path = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (final p in pts.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      final area = Path.from(path)
        ..lineTo(pts.last.dx, size.height)
        ..lineTo(pts.first.dx, size.height)
        ..close();
      canvas
        ..drawPath(area, Paint()..color = fill)
        ..drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4
            ..strokeJoin = StrokeJoin.round
            ..strokeCap = StrokeCap.round
            ..color = line,
        );
    }
    for (var i = 0; i < n; i++) {
      if (i > drawn) break;
      final p = at(i);
      canvas.drawCircle(p, 6, Paint()..color = dot);
      final tp = TextPainter(
        text: TextSpan(
          text: labels[i],
          style: RunSoloType.heading19.copyWith(color: text, fontSize: 16),
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      final x = (p.dx - tp.width / 2).clamp(0.0, size.width - tp.width);
      // A dip takes its label below, clear of the line coming down to it.
      final valley =
          i > 0 &&
          i < n - 1 &&
          at(i).dy > at(i - 1).dy &&
          at(i).dy > at(i + 1).dy;
      tp.paint(canvas, Offset(x, valley ? p.dy + 12 : p.dy - 12 - tp.height));
      tp.dispose();
    }
  }

  @override
  bool shouldRepaint(PaceTracePainter old) =>
      old.t != t || old.paces != paces || old.line != line;
}

// ---- slide 5: the week in four numbers -------------------------------------

class _DoneSlide extends StatelessWidget {
  const _DoneSlide({
    required this.frame,
    required this.recap,
    required this.units,
    required this.onShare,
    required this.onLoad,
  });
  final _Frame frame;
  final WeekRecap recap;
  final Units units;
  final VoidCallback onShare;
  final VoidCallback? onLoad;

  @override
  Widget build(BuildContext context) {
    final f = frame;
    final u = _unitWord(units);
    final longest = recap.longest;
    final avg = recap.avgPace;
    return f.build(
      context,
      kicker: 'WEEK DONE',
      scrolls: false,
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Your week in\nfour numbers.',
              key: const ValueKey('recap-done-title'),
              style: RunSoloType.display64.copyWith(
                color: f.ink,
                fontSize: 36,
                height: 1.0,
              ),
            ),
            const SizedBox(height: Space.x16),
            Row(
              children: [
                Expanded(
                  child: _Stat(
                    key: const ValueKey('recap-stat-distance'),
                    label: 'DISTANCE',
                    value: _num1(recap.km, units),
                    unit: u,
                  ),
                ),
                const SizedBox(width: Space.x12),
                Expanded(
                  child: _Stat(
                    key: const ValueKey('recap-stat-runs'),
                    label: 'RUNS',
                    value: '${recap.runs}',
                  ),
                ),
              ],
            ),
            const SizedBox(height: Space.x12),
            Row(
              children: [
                Expanded(
                  child: _Stat(
                    key: const ValueKey('recap-stat-longest'),
                    label: 'LONGEST',
                    value: longest == null ? '--' : _num1(longest.km, units),
                    unit: longest == null ? null : u,
                  ),
                ),
                const SizedBox(width: Space.x12),
                Expanded(
                  child: _Stat(
                    key: const ValueKey('recap-stat-pace'),
                    label: 'PACE',
                    value: Fmt.pace(avg, units),
                    unit: avg == null ? null : '/$u',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          FilledButton(
            key: const ValueKey('recap-share'),
            style: FilledButton.styleFrom(
              backgroundColor: _blue,
              foregroundColor: SupremePalette.beatWhite,
              minimumSize: const Size.fromHeight(56),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(Ledger.radiusButton),
              ),
              textStyle: RunSoloType.title28.copyWith(fontSize: 22),
            ),
            onPressed: onShare,
            child: const CapsText('Share recap'),
          ),
          const SizedBox(height: Space.x8),
          Row(
            children: [
              if (onLoad != null)
                Expanded(
                  child: TextButton(
                    key: const ValueKey('recap-load'),
                    onPressed: onLoad,
                    child: const Text('Your load'),
                  ),
                ),
              Expanded(
                child: TextButton(
                  key: const ValueKey('recap-done'),
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: const Text('Done'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({super.key, required this.label, required this.value, this.unit});
  final String label;
  final String value;
  final String? unit;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Ledger.card,
      borderRadius: BorderRadius.circular(Ledger.radiusCard),
      boxShadow: Ledger.shadowCard,
    ),
    child: Padding(
      padding: const EdgeInsets.all(Space.cardPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: RunSoloType.kicker.copyWith(color: Ledger.text2)),
          const SizedBox(height: Space.x16),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  value,
                  style: RunSoloType.display64.copyWith(
                    color: _ink,
                    fontSize: 48,
                  ),
                ),
                if (unit != null) ...[
                  const SizedBox(width: 4),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      unit!,
                      style: RunSoloType.heading26.copyWith(color: _blue),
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
