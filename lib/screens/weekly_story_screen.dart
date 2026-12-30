import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIcons;

import '../app/services.dart';
import '../platform/gateway.dart' show Units;
import '../state/load_source.dart';
import '../state/progress_snapshot.dart';
import '../theme/lanes.dart';
import '../theme/theme.dart';
import '../widgets/rolling_number.dart';
import 'weekly_load_page.dart';

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
const _days = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

String _laneName(engine.IdentityLane l) => switch (l) {
  engine.IdentityLane.aerobic => 'AEROBIC',
  engine.IdentityLane.speed => 'SPEED',
  engine.IdentityLane.mid => 'MID',
  engine.IdentityLane.long => 'LONG',
};

/// "5 to 11 Oct" for the Monday-to-Sunday week starting [start].
String weekLabel(DateTime start) {
  final end = start.add(const Duration(days: 6));
  final from = start.month == end.month
      ? '${start.day}'
      : '${start.day} ${_months[start.month - 1]}';
  return '$from to ${end.day} ${_months[end.month - 1]}';
}

/// The weekly story, full screen: week label, the week's km, one headline,
/// Monday-to-Sunday bars in lane colours, the lane of the week. Next opens
/// page 2, the week's load against the usual week ([WeeklyLoadPage]), when
/// the week has load to tell. Opened by name (`Routes.weeklyStory`);
/// [story] (and [loadWeeks], oldest first, the last the story's week) are
/// passed in by tests, otherwise both are read from History.
class WeeklyStoryScreen extends StatefulWidget {
  const WeeklyStoryScreen({super.key, this.story, this.loadWeeks});
  final WeeklyStory? story;
  final List<engine.WeekLoad>? loadWeeks;

  @override
  State<WeeklyStoryScreen> createState() => _WeeklyStoryScreenState();
}

class _WeeklyStoryScreenState extends State<WeeklyStoryScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );
  Future<_Told>? _load;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load ??= widget.story != null && widget.loadWeeks != null
        ? Future.value(_Told(widget.story, widget.loadWeeks))
        : _read();
    if (_started) return;
    _started = true;
    if (MediaQuery.of(context).disableAnimations) {
      _c.value = 1;
    } else {
      _c.forward();
    }
  }

  Future<_Told> _read() async {
    final s = AppServices.of(context);
    final src = await LoadSource.read(s);
    final p = s.settings.settings;
    final story =
        widget.story ??
        buildProgressSnapshot(
          src.runs,
          now: src.now,
          sex: p.profileSex,
          birthYear: p.birthYear,
          units: p.units,
        ).story;
    List<engine.WeekLoad>? weeks;
    try {
      weeks = story == null ? null : src.weeksEnding(story.weekStart);
    } catch (e) {
      // A failed load read must not take the km story with it.
      debugPrint('weekly story: no load page ($e)');
    }
    return _Told(story, weeks);
  }

  /// Next: the load page when there is one, then Done closes both.
  Future<void> _next(List<engine.WeekLoad>? weeks) async {
    if (weeks == null) {
      await Navigator.of(context).maybePop();
      return;
    }
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        settings: const RouteSettings(name: 'weekly-load'),
        builder: (_) => WeeklyLoadPage(weeks: weeks),
      ),
    );
    if (done == true && mounted) Navigator.of(context).maybePop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    const fill = AuroraStory.fill;
    final ink = readableOn(fill);
    return FutureBuilder<_Told>(
      future: _load,
      builder: (context, snap) {
        final story = snap.data?.story;
        return Scaffold(
          key: const ValueKey('weekly-story'),
          backgroundColor: fill,
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.screenGutter,
                Space.x8,
                Space.screenGutter,
                Space.x24,
              ),
              child: story == null
                  ? _Empty(
                      ink: ink,
                      loading: snap.connectionState != ConnectionState.done,
                    )
                  : _Body(
                      story: story,
                      t: t,
                      ink: ink,
                      fill: fill,
                      c: _c,
                      onNext: () => _next(snap.data?.weeks),
                    ),
            ),
          ),
        );
      },
    );
  }
}

/// The story and, when its week has runs, the weeks the load page tells.
class _Told {
  const _Told(this.story, this.weeks);
  final WeeklyStory? story;
  final List<engine.WeekLoad>? weeks;
}

class _Empty extends StatelessWidget {
  const _Empty({required this.ink, required this.loading});
  final Color ink;
  final bool loading;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Align(
        alignment: Alignment.centerRight,
        child: IconButton(
          key: const ValueKey('story-close'),
          tooltip: 'Close',
          icon: LaneIcon(LaneIcons.close, color: ink),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      const Spacer(),
      if (!loading)
        Text(
          'Your first weekly story lands after your first full week.',
          key: const ValueKey('story-empty'),
          textAlign: TextAlign.center,
          style: RunSoloType.body17.copyWith(color: ink),
        ),
      const Spacer(),
    ],
  );
}

class _Body extends StatelessWidget {
  const _Body({
    required this.story,
    required this.t,
    required this.ink,
    required this.fill,
    required this.c,
    required this.onNext,
  });
  final VoidCallback onNext;
  final WeeklyStory story;
  final RunSoloTokens t;
  final Color ink;
  final Color fill;
  final AnimationController c;

  @override
  Widget build(BuildContext context) {
    Animation<double> beat(double a, double b, [Curve k = Curves.easeOut]) =>
        CurvedAnimation(
          parent: c,
          curve: Interval(a, b, curve: k),
        );
    final bars = beat(0.35, 0.9, Curves.easeOutCubic);
    final rest = beat(0.5, 0.9);
    final lane = story.laneOfWeek;
    // A short phone (360 x 640) scrolls instead of overflowing; a taller one
    // keeps the Spacers' layout.
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: IntrinsicHeight(
            child: _column(context, lane, beat, bars, rest),
          ),
        ),
      ),
    );
  }

  Widget _column(
    BuildContext context,
    engine.IdentityLane? lane,
    Animation<double> Function(double, double, [Curve]) beat,
    Animation<double> bars,
    Animation<double> rest,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: Space.x4),
                child: Text(
                  'WEEKLY STORY  ${weekLabel(story.weekStart).toUpperCase()}',
                  key: const ValueKey('story-week'),
                  style: RunSoloType.runLabel.copyWith(
                    color: ink.withValues(alpha: 0.85),
                  ),
                ),
              ),
            ),
            IconButton(
              key: const ValueKey('story-close'),
              tooltip: 'Close',
              icon: LaneIcon(LaneIcons.close, color: ink),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ],
        ),
        const Spacer(flex: 2),
        // The week's distance rolls up from zero once (reduced motion: as is).
        FadeTransition(
          opacity: beat(0.05, 0.3),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: RollingText(
              (AppServices.of(context).settings.settings.units == Units.mi
                      ? story.km * 1000 / engine.PaceFormat.metresPerMile
                      : story.km)
                  .toStringAsFixed(1),
              textKey: const ValueKey('story-km'),
              fromZero: true,
              maxLines: 1,
              style: RunSoloType.display96.copyWith(fontSize: 200, color: ink),
            ),
          ),
        ),
        FadeTransition(
          opacity: rest,
          child: Text(
            AppServices.of(context).settings.settings.units == Units.mi
                ? 'MILES'
                : 'KILOMETRES',
            style: RunSoloType.display44.copyWith(color: ink),
          ),
        ),
        const SizedBox(height: Space.x16),
        FadeTransition(
          opacity: rest,
          child: Text(
            story.headline,
            key: const ValueKey('story-headline'),
            style: RunSoloType.body17.copyWith(color: ink),
          ),
        ),
        const Spacer(),
        DecoratedBox(
          decoration: BoxDecoration(
            color: t.bgRaised,
            borderRadius: BorderRadius.circular(Radii.card),
          ),
          child: Padding(
            padding: const EdgeInsets.all(Space.cardPadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 132,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (var i = 0; i < 7; i++)
                        Expanded(
                          child: _Bar(
                            key: ValueKey('story-bar-$i'),
                            km: i < story.dailyKm.length ? story.dailyKm[i] : 0,
                            maxKm: _max(story.dailyKm),
                            colour: _colourFor(i),
                            empty: t.lineHair,
                            grow: bars,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: Space.x8),
                Row(
                  children: [
                    for (var i = 0; i < 7; i++)
                      Expanded(
                        child: Text(
                          _days[i],
                          textAlign: TextAlign.center,
                          style: RunSoloType.label13.copyWith(
                            color: t.inkSecondary,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: Space.x16),
        FadeTransition(
          opacity: rest,
          child: Row(
            children: [
              Text(
                '${story.runs} ${story.runs == 1 ? 'RUN' : 'RUNS'}',
                key: const ValueKey('story-runs'),
                style: RunSoloType.heading26.copyWith(color: ink),
              ),
              const Spacer(),
              if (lane != null)
                DecoratedBox(
                  key: const ValueKey('story-lane'),
                  decoration: BoxDecoration(
                    color: t.laneFill(lane),
                    borderRadius: BorderRadius.circular(Radii.pill),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: Space.x12,
                      vertical: Space.x8,
                    ),
                    child: Text(
                      'LANE OF THE WEEK  ${_laneName(lane)}',
                      style: RunSoloType.micro11.copyWith(
                        color: readableOn(t.laneFill(lane)),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: Space.x24),
        FadeTransition(
          opacity: rest,
          child: FilledButton(
            key: const ValueKey('story-next'),
            style: FilledButton.styleFrom(
              backgroundColor: ink,
              foregroundColor: fill,
            ),
            onPressed: onNext,
            child: const Text('Next'),
          ),
        ),
      ],
    );
  }

  Color _colourFor(int i) {
    final lane = i < story.dailyLane.length ? story.dailyLane[i] : null;
    return lane == null ? t.inkMuted : t.laneFill(lane);
  }

  static double _max(List<double> v) =>
      v.fold<double>(1, (a, b) => b > a ? b : a);
}

/// One day's bar at its full height; it grows by a scale from the baseline
/// (compositor only: the row is laid out once, not per frame).
class _Bar extends StatelessWidget {
  const _Bar({
    super.key,
    required this.km,
    required this.maxKm,
    required this.colour,
    required this.empty,
    required this.grow,
  });
  final double km;
  final double maxKm;
  final Color colour;
  final Color empty;
  final Animation<double> grow;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) {
      final h = km <= 0 ? 4.0 : 10 + (box.maxHeight - 10) * (km / maxKm);
      return Align(
        alignment: Alignment.bottomCenter,
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: grow,
            builder: (_, child) => Transform(
              alignment: Alignment.bottomCenter,
              transform: Matrix4.diagonal3Values(
                1,
                grow.value.clamp(0.0, 1.0),
                1,
              ),
              child: child,
            ),
            child: Container(
              width: 26,
              height: h,
              decoration: BoxDecoration(
                color: km <= 0 ? empty : colour,
                borderRadius: BorderRadius.circular(5),
              ),
            ),
          ),
        ),
      );
    },
  );
}
