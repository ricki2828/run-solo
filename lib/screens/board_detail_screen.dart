import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../app/event_names.dart';
import '../app/format.dart';
import '../app/services.dart';
import '../platform/gateway.dart';
import '../state/boards.dart';
import '../state/courses.dart';
import '../state/history_store.dart';
import '../theme/ledger_tokens.dart';
import '../theme/pack_look.dart';
import '../theme/theme.dart';
import '../widgets/board_figure_hero.dart';
import '../widgets/board_pace_switch.dart';
import '../widgets/chrome.dart';
import '../widgets/delta_glyph.dart';
import '../widgets/recent_bars_chart.dart';
import '../widgets/run_card.dart';
import '../widgets/weather_chip.dart';
import 'run_detail_screen.dart';

/// The board detail (LB3d, mockup frames 2-8, design addendum A11.3-5):
/// one board's hero best, trend in words, the recent-runs bar
/// chart (taller is always better, cropped axis) and the full table. The
/// first visit after a best replays the PB quietly (A11.4), then clears
/// the board's NEW tag.
/// A10.3: a rank or PB chip (or an overview card) opens that board's
/// detail; back returns to the screen that opened it.
void openBoardDetail(BuildContext context, String boardKey) {
  Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => BoardDetailScreen(boardKey: boardKey)),
  );
}

/// The Boards tab's way in: a short fade-up of the board over the old page,
/// so the PB figure can fly between them. [initial] is what the overview has
/// already read: the detail then has its hero on its first frame, which a
/// flight needs. Other entry points keep the app's stock push
/// ([openBoardDetail]). Reduced motion: no transition, so no flight either.
Route<void> boardDetailRoute(
  BuildContext context,
  String boardKey, {
  ({Boards boards, List<RunSummary> runs})? initial,
}) {
  final reduced = MediaQuery.disableAnimationsOf(context);
  return PageRouteBuilder<void>(
    settings: RouteSettings(name: 'board-detail-$boardKey'),
    transitionDuration: reduced
        ? Duration.zero
        : const Duration(milliseconds: 320),
    reverseTransitionDuration: reduced
        ? Duration.zero
        : const Duration(milliseconds: 240),
    pageBuilder: (_, _, _) =>
        BoardDetailScreen(boardKey: boardKey, initialData: initial),
    transitionsBuilder: (_, animation, _, child) => FadeTransition(
      opacity: animation.drive(
        CurveTween(
          curve: const Interval(0.25, 1, curve: MotionCurves.standard),
        ),
      ),
      child: child,
    ),
  );
}

class BoardDetailScreen extends StatefulWidget {
  const BoardDetailScreen({
    super.key,
    required this.boardKey,
    this.initialData,
  });

  /// Boards and runs the opener already holds: shown on the first frame.
  final ({Boards boards, List<RunSummary> runs})? initialData;

  final String boardKey;

  @override
  State<BoardDetailScreen> createState() => _BoardDetailScreenState();
}

class _BoardDetailScreenState extends State<BoardDetailScreen>
    with SingleTickerProviderStateMixin {
  Future<({Boards boards, List<RunSummary> runs})>? _load;
  late final AnimationController _pb;

  /// The seen-PB check runs once, against the settings as they were when
  /// the screen opened; marking seen after the replay must not restart it.
  bool _seenChecked = false;
  bool _pbMoment = false;
  int? _selected;

  @override
  void initState() {
    super.initState();
    _pb = AnimationController(
      vsync: this,
      duration: const Duration(
        milliseconds: 640,
      ), // A11.4: 400 ms grow, then 240 ms move.
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final services = AppServices.of(context);
    final history = services.history;
    _load ??= () async {
      final boards = await history.boards();
      final runs = await history.list();
      return (boards: boards, runs: runs);
    }();
  }

  @override
  void dispose() {
    _pb.dispose();
    super.dispose();
  }

  /// A11.6's "PB seen": the runner has opened the board at its current
  /// best, so the overview's NEW tag clears.
  void _markSeen(engine.BoardRun pb) {
    final settings = AppServices.of(context).settings;
    final actual = _actual;
    if (Boards.pbIsSeen(
      settings.settings.pbSeen,
      widget.boardKey,
      pb.runId,
      actual: actual,
    )) {
      return;
    }
    final key = Boards.pbKey(widget.boardKey, actual);
    settings.update((s) => s.copyWith(pbSeen: {...s.pbSeen, key: pb.runId}));
  }

  /// The figure this board is showing: Actual only where it differs.
  bool _actual = false;

  /// The switch: the other figure, with no replay and no stale selection.
  void _switched() => setState(() {
    _pbMoment = false;
    _selected = null;
    _pb.stop();
    _pb.value = 1;
  });

  /// Decides, once per opening, whether this visit replays the PB
  /// (A11.4). Runs inside the first build so the hero never flashes the
  /// new value before the roll: [_pbMoment] is set before the body reads
  /// it, and the seen mark lands when the replay ends (A11.6).
  void _checkPbMoment(engine.Leaderboard board) {
    if (_seenChecked) return;
    _seenChecked = true;
    final pb = board.pb;
    if (pb == null) return;
    final settings = AppServices.of(context).settings.settings;
    if (Boards.pbIsSeen(
      settings.pbSeen,
      widget.boardKey,
      pb.runId,
      actual: _actual,
    )) {
      return;
    }
    final reduced =
        settings.reducedMotion || MediaQuery.disableAnimationsOf(context);
    // The replay is the True Pace best only.
    if (board.length < 2 || reduced || _actual) {
      // No replay: the end state shows straight away (A11.4).
      _pb.value = 1;
      WidgetsBinding.instance.addPostFrameCallback((_) => _markSeen(pb));
      return;
    }
    _pbMoment = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Not under the page's own fade, which would hide its start.
      final page = ModalRoute.of(context)?.animation;
      if (page == null || page.isCompleted) return _replay(pb);
      late final AnimationStatusListener onPage;
      onPage = (s) {
        if (s != AnimationStatus.completed) return;
        page.removeStatusListener(onPage);
        _replay(pb);
      };
      page.addStatusListener(onPage);
    });
  }

  void _replay(engine.BoardRun pb) {
    if (mounted && _pbMoment) {
      _pb.forward().whenComplete(() => _markSeen(pb));
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: ledgerTheme(Theme.of(context)),
    child: Builder(builder: _screen),
  );

  Widget _screen(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final services = AppServices.of(context);
    return Scaffold(
      backgroundColor: t.bgBase,
      appBar: const RunAppBar(title: 'BOARD'),
      body: SafeArea(
        child: FutureBuilder<({Boards boards, List<RunSummary> runs})>(
          future: _load,
          initialData: widget.initialData,
          builder: (context, snap) {
            final data = snap.data;
            if (data == null) {
              return Center(
                child: Text(
                  'Checking your boards',
                  style: RunSoloType.body15.copyWith(color: t.inkSecondary),
                ),
              );
            }
            final units = services.settings.settings.units;
            final offered = data.boards.offers(widget.boardKey, units);
            _actual = offered && services.settings.settings.boardsActual;
            final board = data.boards.ranked(
              actual: _actual,
              units: units,
            )[widget.boardKey];
            if (board == null || board.pb == null) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Image.asset(
                      ChartArt.trophy,
                      width: 96,
                      height: 96,
                      excludeFromSemantics: true,
                    ),
                    const SizedBox(height: Space.x16),
                    Text(
                      'This board has no entries yet',
                      style: RunSoloType.body15.copyWith(color: t.inkSecondary),
                    ),
                  ],
                ),
              );
            }
            final labels = CourseLabels(data.runs, services.courseNames);
            final view = _BoardView.of(
              widget.boardKey,
              board,
              data.boards,
              labels,
              units,
            );
            _checkPbMoment(board);
            // Switched to a best this runner has not opened: it is seen now.
            if (!_pbMoment && _seenChecked) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && !_pb.isAnimating) _markSeen(board.pb!);
              });
            }
            return _DetailBody(
              view: view,
              paceSwitch: offered
                  ? BoardPaceSwitch(onChanged: _switched)
                  : null,
              boards: data.boards,
              units: units,
              now: services.now(),
              pb: _pb,
              pbMoment: _pbMoment,
              selected: _selected,
              onSelect: (i) => setState(() => _selected = i),
            );
          },
        ),
      ),
    );
  }
}

/// One board's display facts, resolved once from the key: the title, the
/// count noun, and how its metric formats, rounds and reads ("faster is
/// taller" vs "further is taller").
class _BoardView {
  const _BoardView({
    required this.key,
    required this.board,
    required this.title,
    required this.noun,
    required this.lower,
    required this.roundTo,
    required this.steps,
  });

  final String key;
  final engine.Leaderboard board;
  final String title;

  /// "runs" / "tests" / "sessions", for the header count.
  final String noun;

  /// Time and pace boards: lower is better (the chart inverts its axis).
  final bool lower;

  /// The cropped baseline rounds outward to this (15 s, 5 s/km, 100 m, 1).
  final double roundTo;

  /// Axis step candidates; the first with at most ~3 gaps wins.
  final List<double> steps;

  static _BoardView of(
    String key,
    engine.Leaderboard board,
    Boards boards,
    CourseLabels labels,
    Units units,
  ) {
    final String title;
    final String noun;
    if (key == engine.ComparisonKey.cooper) {
      title = '12-min test';
      noun = 'tests';
    } else if (engine.ComparisonKey.isParkrun(key) &&
        key != engine.ComparisonKey.parkrun) {
      title = labels.labelOf(
        key.substring(engine.ComparisonKey.parkrun.length + 1),
      );
      noun = 'runs';
    } else {
      title = boards.titleOf(key, kEventNames, units: units);
      noun = switch (board.kind) {
        engine.BoardKind.interval => 'sessions',
        _ => 'runs',
      };
    }
    final (roundTo, steps) = switch (board.kind) {
      engine.BoardKind.interval => (5.0, const [5.0, 10.0, 30.0]),
      engine.BoardKind.distanceInTime => (100.0, const [100.0, 200.0, 500.0]),
      engine.BoardKind.cooper => (1.0, const [1.0, 2.0]),
      _ => (15.0, const [30.0, 60.0, 120.0]),
    };
    return _BoardView(
      key: key,
      board: board,
      title: title,
      noun: noun,
      lower:
          board.kind != engine.BoardKind.cooper &&
          board.kind != engine.BoardKind.distanceInTime,
      roundTo: roundTo,
      steps: steps,
    );
  }

  /// The value as the board reads it (time, pace, distance, VO2 number).
  String fmt(double metric, Units units) => switch (board.kind) {
    engine.BoardKind.cooper => metric.round().toString(),
    _ => Boards.value(board, metric, units),
  };

  /// The short chart-axis tick: "24:30", "4:35", "5.80", "46".
  String tick(double metric, Units units) => switch (board.kind) {
    engine.BoardKind.bestEffort ||
    engine.BoardKind.course ||
    engine.BoardKind.goalDistance => Fmt.clock((metric * 1000).round()),
    engine.BoardKind.interval => Fmt.clock((metric * 1000).round()),
    engine.BoardKind.distanceInTime => Fmt.distanceBare(metric, units),
    engine.BoardKind.cooper => metric.round().toString(),
  };

  String axisUnit(Units units) => switch (board.kind) {
    engine.BoardKind.distanceInTime => units == Units.mi ? ' mi' : ' km',
    engine.BoardKind.cooper => '',
    _ => '',
  };

  /// "+17 s", "+1:18", "+3 s/km", "+110 m", "+0.8" - the gap to the best.
  String gap(double metric, Units units) {
    final best = board.rankValue(board.pb!);
    final g = switch (board.kind) {
      engine.BoardKind.cooper => best - metric,
      engine.BoardKind.distanceInTime => best - metric,
      _ => metric - best,
    };
    if (g <= 0) return '–';
    return switch (board.kind) {
      engine.BoardKind.bestEffort ||
      engine.BoardKind.course ||
      engine.BoardKind.goalDistance =>
        g.round() < 60 ? '+${g.round()} s' : '+${Fmt.clock(g.round() * 1000)}',
      engine.BoardKind.interval =>
        '+${g.round()} s/${units == Units.mi ? 'mi' : 'km'}',
      engine.BoardKind.distanceInTime => '+${Fmt.distance(g, units)}',
      engine.BoardKind.cooper => '+${g.toStringAsFixed(1)}',
    };
  }
}

class _DetailBody extends StatelessWidget {
  const _DetailBody({
    required this.view,
    required this.paceSwitch,
    required this.boards,
    required this.units,
    required this.now,
    required this.pb,
    required this.pbMoment,
    required this.selected,
    required this.onSelect,
  });

  final _BoardView view;
  final Widget? paceSwitch;
  final Boards boards;
  final Units units;
  final DateTime now;
  final AnimationController pb;
  final bool pbMoment;
  final int? selected;
  final ValueChanged<int?> onSelect;

  static const _months = [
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

  static String _shortDate(DateTime d) => '${d.day} ${_months[d.month - 1]}';

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final board = view.board;
    final n = board.length;
    final one = n == 1;
    final oldBest = pbMoment && n >= 2 ? board.ranked[1] : null;
    return ListView(
      key: const ValueKey('board-detail'),
      padding: const EdgeInsets.only(bottom: Space.x32),
      children: [
        _LanesHeader(title: view.title, count: n, noun: view.noun),
        if (paceSwitch != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              Space.screenGutter,
              Space.x12,
              Space.screenGutter,
              0,
            ),
            child: paceSwitch,
          ),
        _Hero(
          view: view,
          boards: boards,
          units: units,
          one: one,
          animation: pb,
          oldBest: oldBest,
        ),
        if (oldBest != null) _GainLine(view: view, old: oldBest, units: units),
        _TrendLine(view: view, units: units, now: now),
        const SizedBox(height: Space.x24),
        if (n < 2)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.screenGutter),
            child: ChartEmptyState(
              key: const ValueKey('board-chart-empty'),
              art: ChartArt.trophy,
              title: 'Two ${view.noun} draw the first chart.',
              body: n == 1 ? 'One so far. The next one lands beside it.' : null,
            ),
          )
        else ...[
          const SizedBox(height: Space.x8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.screenGutter),
            child: _BoardChart(
              view: view,
              units: units,
              animation: pb,
              pbMoment: pbMoment,
              selected: selected,
              onSelect: onSelect,
            ),
          ),
          // The key names the event colour, so only where a bar wears it (the
          // PB bar is Arc, unless the best is tied and none is).
          if (_BoardChart.shownRuns(board).any(
            (e) =>
                e.isEvent &&
                (_BoardChart._tiedBest(board) ||
                    !(e.runId == board.pb!.runId &&
                        e.metric == board.pb!.metric)),
          )) ...[
            const SizedBox(height: Space.x8),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Space.screenGutter,
              ),
              child: _EventKey(label: kEventNames.parkrun),
            ),
          ],
          // The key explains the tick, so only where a shown run has one.
          if (_BoardChart.shownRuns(board).any(_BoardChart.hasTwin)) ...[
            const SizedBox(height: Space.x8),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Space.screenGutter,
              ),
              child: _Legend(actual: !board.trueRanked),
            ),
          ],
        ],
        const SizedBox(height: Space.x24),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.screenGutter),
          child: Text(
            'ALL',
            style: RunSoloType.micro11.copyWith(color: t.inkSecondary),
          ),
        ),
        const SizedBox(height: Space.x4),
        _AllTable(
          view: view,
          units: units,
          selectedRunId: selected == null
              ? null
              : _BoardChart.shownRuns(view.board)[selected!].runId,
          shortDate: _shortDate,
        ),
      ],
    );
  }
}

/// "← 5K · 12 RUNS" on lane lines (§2.2), 20 pt Barlow 800 uppercase.
class _LanesHeader extends StatelessWidget {
  const _LanesHeader({
    required this.title,
    required this.count,
    required this.noun,
  });
  final String title;
  final int count;
  final String noun;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return CustomPaint(
      painter: _LanesPainter(color: t.lineHair),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          Space.screenGutter,
          Space.x12,
          Space.screenGutter,
          Space.x16,
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '$title · $count ${count == 1 ? noun.substring(0, noun.length - 1) : noun}'
                    .toUpperCase(),
                style: RunSoloType.title28.copyWith(
                  fontSize: 20,
                  color: t.inkPrimary,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LanesPainter extends CustomPainter {
  _LanesPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (var y = 0.5; y < size.height; y += 8) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_LanesPainter old) => old.color != color;
}

/// The PB in Barlow, 101 - the biggest number on the screen (A8). In
/// the PB moment it rolls over from the old best as the Best line moves.
class _Hero extends StatelessWidget {
  const _Hero({
    required this.view,
    required this.boards,
    required this.units,
    required this.one,
    required this.animation,
    required this.oldBest,
  });

  final _BoardView view;
  final Boards boards;
  final Units units;
  final bool one;
  final AnimationController animation;
  final engine.BoardRun? oldBest;

  /// "From km 2.1 to 7.1 of a 7.4 km Free run": the best-effort window's
  /// own offsets (A11.6), a course's time source, the test's distance.
  String? _provenance(engine.BoardRun pbRun) {
    final src = boards.sourceOf(pbRun.runId);
    switch (view.board.kind) {
      case engine.BoardKind.bestEffort:
        final d = engine.BestEffortDistance.ofKey(view.key);
        final eff = d == null ? null : boards.inputOf(pbRun.runId)?.efforts[d];
        final off = pbRun.officialMetric;
        // An event run counted on elapsed or official time has no 5K window
        // to point at; one with a window keeps its "From km" line and says
        // the official time under it.
        if (pbRun.isEvent && eff == null) {
          return pbRun.official
              ? 'Official time'
              : pbRun.byClock
              ? 'Start to finish time: no clean GPS 5K'
              : off == null
              ? 'Watch time'
              : 'Watch time · official ${Fmt.clock((off * 1000).round())}';
        }
        if (d == null || eff == null || src == null) {
          return src?.sessionName;
        }
        final start = eff.startOffsetM;
        final end = start + d.metres;
        return 'From ${Fmt.distance(start, units)} to '
            '${Fmt.distance(end, units)} of a '
            '${Fmt.distance(src.totalM, units)} '
            '${src.sessionName ?? 'run'}'
            '${pbRun.isEvent && off != null ? '\nOfficial time ${Fmt.clock((off * 1000).round())}' : ''}';
      case engine.BoardKind.course:
        return pbRun.official ? 'Official time' : 'GPS time';
      case engine.BoardKind.cooper:
        final m = src?.cooperM;
        return m == null ? null : '${Fmt.distance(m, units)} in 12 minutes';
      case engine.BoardKind.distanceInTime:
      case engine.BoardKind.goalDistance:
      case engine.BoardKind.interval:
        return src?.sessionName;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final board = view.board;
    final pbRun = board.pb!;
    final l1 = one
        ? 'Your first ${view.title} on the board · ${Fmt.dayDate(pbRun.date)}'
        : board.kind == engine.BoardKind.cooper
        ? 'Your best estimate · ${Fmt.dayDate(pbRun.date)}'
        : 'Your best ${board.trueRanked ? 'true' : 'actual'} ${view.board.kind == engine.BoardKind.interval
              ? 'pace'
              : view.board.kind == engine.BoardKind.distanceInTime
              ? 'distance'
              : 'time'} · ${Fmt.dayDate(pbRun.date)}';
    final l2 = _provenance(pbRun);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Space.screenGutter,
        Space.x16,
        Space.screenGutter,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedBuilder(
            animation: animation,
            builder: (context, _) {
              final shown = oldBest == null
                  ? board.rankValue(pbRun)
                  : board.rankValue(oldBest!) +
                        (board.rankValue(pbRun) - board.rankValue(oldBest!)) *
                            const Interval(
                              0.625,
                              1,
                              curve: MotionCurves.standard,
                            ).transform(animation.value);
              final hero = Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  // A replay starts on the old best, which must not be what
                  // flies in from the card.
                  HeroMode(
                    enabled: oldBest == null || animation.isCompleted,
                    child: BoardFigureHero(
                      boardKey: view.key,
                      child: Text(
                        view.fmt(shown, units),
                        key: const ValueKey('board-hero'),
                        style: RunSoloType.display96.copyWith(
                          fontWeight: FontWeight.w600,
                          height: 0.9,
                          color: t.inkPrimary,
                        ),
                      ),
                    ),
                  ),
                  if (board.kind == engine.BoardKind.cooper) ...[
                    const SizedBox(width: Space.x4),
                    Text(
                      'VO2 est.',
                      style: RunSoloType.title28.copyWith(
                        fontSize: 36,
                        color: t.inkSecondary,
                      ),
                    ),
                  ],
                ],
              );
              final pace = Boards.avgPace(board, shown, units);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: hero,
                  ),
                  if (pace != null) ...[
                    const SizedBox(height: Space.x4),
                    Text(
                      '$pace avg ${board.trueRanked ? 'true pace' : 'pace'}',
                      key: const ValueKey('board-hero-pace'),
                      style: RunSoloType.title28.copyWith(
                        fontSize: 20,
                        color: t.inkSecondary,
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: Space.x8),
          Wrap(
            spacing: Space.x8,
            runSpacing: Space.x4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                l1,
                style: RunSoloType.body15.copyWith(color: t.inkSecondary),
              ),
              if (pbRun.isEvent)
                _Tag(
                  key: const ValueKey('board-hero-event'),
                  text: kEventNames.parkrun,
                  color: t.typeGoal,
                ),
              if (pbRun.byClock) _Tag(text: 'no GPS 5K', color: t.inkSecondary),
              if (pbRun.official) _Tag(text: 'official', color: t.inkSecondary),
            ],
          ),
          if (l2 != null) ...[
            const SizedBox(height: Space.x4),
            Text(l2, style: RunSoloType.label13.copyWith(color: t.inkMuted)),
          ],
        ],
      ),
    );
  }
}

/// "▲ 1:18 quicker than your old best", for the PB-moment visit only.
class _GainLine extends StatelessWidget {
  const _GainLine({required this.view, required this.old, required this.units});
  final _BoardView view;
  final engine.BoardRun old;
  final Units units;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final gap =
        (view.board.rankValue(view.board.pb!) - view.board.rankValue(old))
            .abs();
    final how = switch (view.board.kind) {
      engine.BoardKind.cooper =>
        'up ${gap.toStringAsFixed(1)} from your old best',
      engine.BoardKind.distanceInTime =>
        '${Fmt.distance(gap, units)} further than your old best',
      engine.BoardKind.interval =>
        '${gap.round()} s/${units == Units.mi ? 'mi' : 'km'} '
            'quicker than your old best',
      _ =>
        '${gap.round() < 60 ? '${gap.round()} s' : Fmt.clock(gap.round() * 1000)} '
            'quicker than your old best',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Space.screenGutter,
        Space.x8,
        Space.screenGutter,
        0,
      ),
      child: Row(
        children: [
          DeltaGlyph(
            direction: DeltaDirection.up,
            color: t.inkPrimary,
            size: 12,
          ),
          const SizedBox(width: Space.x8),
          Text(
            how,
            key: const ValueKey('board-gain'),
            style: RunSoloType.label13.copyWith(
              fontSize: 15,
              color: t.inkPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

/// "▲ 8 s/km quicker a month" (Theil-Sen), or why there is no trend.
class _TrendLine extends StatelessWidget {
  const _TrendLine({
    required this.view,
    required this.units,
    required this.now,
  });
  final _BoardView view;
  final Units units;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final board = view.board;
    final trend = board.trend(now);
    if (trend == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          Space.screenGutter,
          Space.x12,
          Space.screenGutter,
          0,
        ),
        child: Text(
          board.length == 1
              ? 'The next ${view.noun == 'tests'
                    ? 'test'
                    : view.noun == 'sessions'
                    ? 'session'
                    : view.title} races this one'
              : 'Not enough ${view.noun} yet for a trend',
          key: const ValueKey('board-trend'),
          style: RunSoloType.body15.copyWith(color: t.inkSecondary),
        ),
      );
    }
    final m = trend.perMonth;
    final DeltaDirection dir;
    final String words;
    switch (board.kind) {
      case engine.BoardKind.distanceInTime:
        if (m.abs() < 5) {
          dir = DeltaDirection.flat;
          words = 'Holding steady month on month';
        } else {
          dir = m > 0 ? DeltaDirection.up : DeltaDirection.down;
          words =
              '${Fmt.distance(m.abs(), units)} ${m > 0 ? 'further' : 'less'} a month';
        }
      case engine.BoardKind.cooper:
        if (m.abs() < 0.05) {
          dir = DeltaDirection.flat;
          words = 'Holding steady month on month';
        } else {
          dir = m > 0 ? DeltaDirection.up : DeltaDirection.down;
          words =
              '${m.abs().toStringAsFixed(1)} ${m > 0 ? 'up' : 'down'} a month';
        }
      default:
        final s = m.abs().round();
        if (s < 1) {
          dir = DeltaDirection.flat;
          words = 'Holding steady month on month';
        } else {
          // A time board's trend is pace (s/km): negative is faster.
          dir = m < 0 ? DeltaDirection.up : DeltaDirection.down;
          words =
              '$s s/${units == Units.mi ? 'mi' : 'km'} '
              '${m < 0 ? 'quicker' : 'slower'} a month';
        }
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Space.screenGutter,
        Space.x12,
        Space.screenGutter,
        0,
      ),
      child: Row(
        children: [
          DeltaGlyph(direction: dir, color: t.inkPrimary, size: 12),
          const SizedBox(width: Space.x8),
          Text(
            words,
            key: const ValueKey('board-trend'),
            style: RunSoloType.label13.copyWith(
              fontSize: 15,
              color: t.inkPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

/// The recent-runs chart (A11.3.5) on the shared bar style: the last 8,
/// oldest left. Taller is always better; the axis is cropped past the
/// worst and says where it starts; the Best line sits at the PB's height
/// even when the PB is older than the shown runs.
class _BoardChart extends StatelessWidget {
  const _BoardChart({
    required this.view,
    required this.units,
    required this.animation,
    required this.pbMoment,
    required this.selected,
    required this.onSelect,
  });

  final _BoardView view;
  final Units units;
  final AnimationController animation;
  final bool pbMoment;
  final int? selected;
  final ValueChanged<int?> onSelect;

  /// The runs the chart draws, oldest first; the table's selection maps
  /// through the same list.
  static List<engine.BoardRun> shownRuns(engine.Leaderboard board) {
    final last = board.last10;
    return last.length > _maxBars ? last.sublist(last.length - _maxBars) : last;
  }

  static const _maxBars = 8;

  /// Hills or heat moved it, so the actual value gets its own tick.
  static bool hasTwin(engine.BoardRun e) =>
      e.adjMetric != null && e.adjMetric != e.metric;

  /// The figure the board is not ranking by; only read where [hasTwin].
  double _other(engine.BoardRun e) =>
      view.board.trueRanked ? e.metric : e.adjMetric!;

  /// Two runs level on the best: neither is the PB.
  static bool _tiedBest(engine.Leaderboard b) =>
      b.ranked.length > 1 &&
      b.rankValue(b.ranked[0]) == b.rankValue(b.ranked[1]);

  @override
  Widget build(BuildContext context) {
    final board = view.board;
    final shown = shownRuns(board);
    final pbRun = board.pb!;
    final direction = switch (board.kind) {
      engine.BoardKind.cooper => 'Higher is taller',
      engine.BoardKind.distanceInTime => 'Further is taller',
      _ => 'Faster is taller',
    };
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return RecentBarsChart(
      chartKey: const ValueKey('board-chart'),
      barColor: switch (board.kind) {
        engine.BoardKind.cooper => t.typeTests,
        engine.BoardKind.interval => t.typeIntervals,
        engine.BoardKind.distanceInTime ||
        engine.BoardKind.goalDistance => t.typeGoal,
        _ => t.typeFree,
      },
      points: [
        for (final e in shown)
          // The bar is the value the board ranks; the tick is the other
          // one, only where hills or heat moved it.
          BarPoint(
            date: e.date,
            value: board.rankValue(e),
            twin: hasTwin(e) ? _other(e) : null,
            accent: e.isEvent,
          ),
      ],
      accentColor: t.typeGoal,
      lowerIsBetter: view.lower,
      format: (v) => view.fmt(v, units),
      tick: (v) => view.tick(v, units),
      axisSuffix: view.axisUnit(units),
      roundTo: view.roundTo,
      steps: view.steps,
      // At least 30 s/km of range: over the board's distance for a time
      // board, 30 for a pace board.
      minSpan: switch (board.kind) {
        engine.BoardKind.interval => 30,
        engine.BoardKind.bestEffort ||
        engine.BoardKind.course ||
        engine.BoardKind.goalDistance => 30 * (board.metres ?? 0) / 1000,
        _ => 0,
      },
      direction: direction,
      emptyArt: ChartArt.trophy,
      emptyTitle: 'Two ${view.noun} draw the first chart.',
      best: view.board.rankValue(pbRun),
      bestIndex: _tiedBest(board)
          ? -1
          : shown.indexWhere(
              (e) => e.runId == pbRun.runId && e.metric == pbRun.metric,
            ),
      maxBars: _maxBars,
      showValues: false,
      showTwins: true,
      selected: selected,
      onSelect: onSelect,
      selectedLabel: (i) {
        final e = shown[i];
        final gap = e.runId == pbRun.runId && e.metric == pbRun.metric
            ? 'your best'
            : '${view.gap(board.rankValue(e), units).replaceFirst('+', '')} off your best';
        // The official time rides beside the raw (watch) figure.
        final off = e.officialMetric == null
            ? ''
            : ' (official ${view.fmt(e.officialMetric!, units)})';
        final other = !hasTwin(e)
            ? ''
            : board.trueRanked
            ? ' (actual ${view.fmt(_other(e), units)}${e.officialMetric == null ? '' : ' · official ${view.fmt(e.officialMetric!, units)}'})'
            : ' (true pace ${view.fmt(_other(e), units)})';
        final rank = view.fmt(board.rankValue(e), units);
        return '${Fmt.dayDate(e.date)} · '
            '$rank${hasTwin(e) && board.trueRanked ? '' : off}$other · $gap';
      },
      moment: pbMoment && board.length >= 2 ? animation : null,
      previousBest: pbMoment && board.length >= 2
          ? board.rankValue(board.ranked[1])
          : null,
    );
  }
}

/// The event bars' key: a swatch in the event colour and the event's name
/// (K1: from the flavour config, never a literal).
class _EventKey extends StatelessWidget {
  const _EventKey({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Row(
      key: const ValueKey('board-event-key'),
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: t.typeGoal,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: RunSoloType.label13.copyWith(color: t.inkSecondary),
          ),
        ),
      ],
    );
  }
}

/// The chart's one key: the tick for the figure the bars are not. The PB and
/// the best line are labelled on the chart itself.
class _Legend extends StatelessWidget {
  const _Legend({required this.actual});

  /// The bars are actual, so the tick is true pace.
  final bool actual;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Padding(
      key: const ValueKey('board-legend'),
      padding: const EdgeInsets.symmetric(vertical: Space.x4),
      child: Row(
        children: [
          SizedBox(
            width: 16,
            height: 2,
            child: ColoredBox(color: t.inkSecondary),
          ),
          const SizedBox(width: 6),
          Text(
            actual ? 'true pace' : 'actual',
            style: RunSoloType.label13.copyWith(color: t.inkSecondary),
          ),
        ],
      ),
    );
  }
}

/// The ALL table (A11.3.7): # · true value · gap · date · actual, tabular.
/// #1 carries the 6 dp Arc dot; an official course time carries its tag.
/// A row opens its run; the header's (i) opens the true pace sheet.
class _AllTable extends StatelessWidget {
  const _AllTable({
    required this.view,
    required this.units,
    required this.selectedRunId,
    required this.shortDate,
  });

  final _BoardView view;
  final Units units;
  final String? selectedRunId;
  final String Function(DateTime) shortDate;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final board = view.board;
    final valueHeader = switch (board.kind) {
      engine.BoardKind.cooper => 'VO2 est.',
      _ when !board.trueRanked => 'ACTUAL',
      engine.BoardKind.distanceInTime =>
        units == Units.mi ? 'TRUE MI' : 'TRUE KM',
      engine.BoardKind.interval => 'TRUE PACE',
      _ => 'TRUE TIME',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.screenGutter),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: Space.x4),
            child: Row(
              children: [
                SizedBox(width: 22, child: Text('#', style: _head(t))),
                // One line each at large text: shrink, never wrap or touch.
                _headCell(74, valueHeader, t),
                _headCell(60, 'BEHIND', t),
                Expanded(child: Text('DATE', style: _head(t))),
                InkWell(
                  key: const ValueKey('board-heat-info'),
                  onTap: () => showTruePaceInfoSheet(context),
                  child: SizedBox(
                    width: 70,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        // At large text "ACTUAL" and its (i) outgrow the
                        // column by a few points: the word gives way.
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              board.trueRanked ? 'ACTUAL' : 'TRUE',
                              style: _head(t),
                            ),
                          ),
                        ),
                        const SizedBox(width: Space.x4),
                        Icon(
                          Icons.info_outline,
                          size: 14,
                          color: t.inkSecondary,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          for (var i = 0; i < board.ranked.length; i++)
            _row(context, t, board.ranked[i], i),
        ],
      ),
    );
  }

  Widget _headCell(double width, String text, RunSoloTokens t) => Container(
    width: width,
    padding: const EdgeInsets.only(right: Space.x4),
    alignment: Alignment.centerLeft,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(text, style: _head(t)),
    ),
  );

  TextStyle _head(RunSoloTokens t) =>
      RunSoloType.micro11.copyWith(color: t.inkSecondary);

  /// A cell's time with its average pace beneath, on a distance board. One
  /// scaled-down line each, so it never wraps or overflows at large text.
  Widget _timeAndPace(
    RunSoloTokens t,
    engine.BoardRun r,
    double? metric,
    Units units,
    bool lead,
  ) {
    // An event run's official time rides in brackets under the watch time
    // (the official clock starts at the gun, the watch at your own start).
    // It sits with the raw figure: Actual in the right column on True pace,
    // the left one on Actual.
    final off = r.officialMetric != null && lead != view.board.trueRanked
        ? '(${view.fmt(r.officialMetric!, units)})'
        : null;
    final time = metric == null ? '–' : view.fmt(metric, units);
    final pace = metric == null
        ? null
        : Boards.avgPace(view.board, metric, units);
    final align = lead ? Alignment.centerLeft : Alignment.centerRight;
    Widget line(String text, TextStyle style) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: align,
      child: Text(text, maxLines: 1, softWrap: false, style: style),
    );
    return Column(
      crossAxisAlignment: lead
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.end,
      children: [
        line(
          time,
          RunSoloType.label13.copyWith(
            fontSize: 14,
            color: lead ? t.inkPrimary : t.inkSecondary,
          ),
        ),
        if (pace != null)
          KeyedSubtree(
            key: ValueKey(
              'board-row-pace-${lead ? 'rank' : 'other'}-${r.runId}',
            ),
            child: line(
              pace,
              RunSoloType.micro11.copyWith(color: t.inkSecondary),
            ),
          ),
        if (off != null)
          KeyedSubtree(
            key: ValueKey('board-row-official-${r.runId}'),
            child: line(
              off,
              RunSoloType.micro11.copyWith(color: t.inkSecondary),
            ),
          ),
      ],
    );
  }

  Widget _row(BuildContext context, RunSoloTokens t, engine.BoardRun r, int i) {
    final rank = i + 1;
    final selected = r.runId == selectedRunId;
    return RunCard(
      key: ValueKey('board-row-${r.runId}'),
      accent: rank == 1 && !_BoardChart._tiedBest(view.board)
          ? t.accentArc
          : boardAccent(t, view.board.kind),
      best: rank == 1 && !_BoardChart._tiedBest(view.board),
      wash: selected ? 0.32 : PackLook.laneTint,
      margin: const EdgeInsets.only(bottom: Space.x8),
      padding: const EdgeInsets.symmetric(
        horizontal: Space.x12,
        vertical: Space.x8,
      ),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => RunDetailScreen(runId: r.runId)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 22,
            child: rank == 1
                ? Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: t.accentArc,
                    ),
                  )
                : Text(
                    '$rank',
                    style: RunSoloType.label13.copyWith(
                      fontSize: 14,
                      color: t.inkSecondary,
                    ),
                  ),
          ),
          SizedBox(
            width: 74,
            child: _timeAndPace(t, r, view.board.rankValue(r), units, true),
          ),
          SizedBox(
            width: 60,
            child: Text(
              view.gap(view.board.rankValue(r), units),
              style: RunSoloType.label13.copyWith(
                fontSize: 13,
                color: t.inkSecondary,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  shortDate(r.date),
                  style: RunSoloType.label13.copyWith(
                    fontSize: 14,
                    color: t.inkSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (r.isEvent || r.official)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Wrap(
                      spacing: Space.x4,
                      runSpacing: 2,
                      children: [
                        if (r.isEvent)
                          _Tag(
                            key: ValueKey('board-row-event-${r.runId}'),
                            text: kEventNames.parkrun,
                            color: t.typeGoal,
                          ),
                        if (r.byClock)
                          _Tag(
                            key: ValueKey('board-row-clock-${r.runId}'),
                            text: 'no GPS 5K',
                            color: t.inkSecondary,
                          ),
                        if (r.official)
                          _Tag(text: 'official', color: t.inkSecondary),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(
            width: 70,
            child: _timeAndPace(
              t,
              r,
              view.board.trueRanked ? r.metric : r.adjMetric,
              units,
              false,
            ),
          ),
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({super.key, required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: onLedger(t) ? t.bgSunken : null,
        border: onLedger(t) ? null : Border.all(color: t.lineHair),
        borderRadius: BorderRadius.circular(Radii.chip),
      ),
      // A long event name (the play build's) scales down, never truncates.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          text,
          maxLines: 1,
          style: RunSoloType.label13.copyWith(fontSize: 10, color: color),
        ),
      ),
    );
  }
}
