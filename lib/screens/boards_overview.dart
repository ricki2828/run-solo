import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../app/event_names.dart';
import '../app/format.dart';
import '../app/services.dart';
import '../platform/gateway.dart';
import '../state/boards.dart';
import '../state/courses.dart';
import '../state/history_store.dart';
import '../state/settings.dart';
import '../state/trails.dart';
import '../theme/lanes.dart';
import '../theme/ledger_tokens.dart';
import '../theme/supreme.dart';
import '../theme/theme.dart';
import '../widgets/board_figure_hero.dart';
import '../widgets/board_pace_switch.dart';
import '../widgets/board_spark.dart';
import '../widgets/rolling_number.dart';
import '../widgets/run_card.dart';
import 'board_detail_screen.dart';
import 'trail_board_screen.dart';

/// Category tag for a board card and its optional filter chip.
///
/// There is no separate Goals category: a goal board is a distance board (a
/// custom `goal:d*` target, a standard goal's `be:*` slice) or a
/// distance-in-time board (`goal:t*`, `bt:*`), so all of them sit under
/// [distance].
enum BoardCategory { interval, distance, parkrun, trail, test }

/// One unified entry on the Boards tab (either a standard/goal/interval/test
/// [board] or a repeated [trail] group), ready for last-done-first rendering.
class SortedBoardItem {
  const SortedBoardItem({
    required this.key,
    required this.title,
    required this.category,
    required this.lastDoneAt,
    required this.isIncidentalSlice,
    this.board,
    this.trail,
  }) : assert(board != null || trail != null);

  final String key;
  final String title;
  final BoardCategory category;
  final DateTime lastDoneAt;

  /// True for auto-extracted `be:*` distance or `bt:*` time slices. On an
  /// exact timestamp tie (same run), the primary workout board sorts above its
  /// incidental slices (P2).
  final bool isIncidentalSlice;
  final engine.Leaderboard? board;
  final engine.TrailGroup? trail;

  static const freshWindow = Duration(days: 14);

  bool isFresh(DateTime now) {
    final pb = board?.pb;
    return pb != null && !pb.date.isBefore(now.subtract(freshWindow));
  }
}

/// Builds the unified list of all earned boards (standard, goal, interval,
/// course, test and trail), sorted most recently completed first (P2):
/// 1. [SortedBoardItem.lastDoneAt] descending.
/// 2. Primary workout board before incidental `be:*` / `bt:*` slices on the
///    same timestamp (e.g. `8km board` ranks #1 with `5K`/`mile`/`1 km`
///    directly below it).
/// 3. Longest distance / time window first among tied incidental slices.
/// 4. Alphabetical title fallback.
List<SortedBoardItem> buildSortedBoards({
  required Boards boards,
  required Map<String, engine.Leaderboard> shown,
  required List<RunSummary> runs,
  required Units units,
  required CourseNamesController courseNames,
  List<engine.TrailGroup>? trails,
}) {
  final labels = CourseLabels(runs, courseNames);
  final runStartById = {for (final r in runs) r.id: r.start};
  final items = <SortedBoardItem>[];

  for (final e in shown.entries) {
    final b = e.value;
    if (b.length == 0) continue;
    final lastDone = b.ranked
        .map((r) => r.date)
        .reduce((a, c) => a.isAfter(c) ? a : c);
    items.add(
      SortedBoardItem(
        key: e.key,
        title: _titleOf(boards, labels, e.key, units),
        category: _categoryOf(e.key),
        lastDoneAt: lastDone,
        isIncidentalSlice:
            engine.BestEffortDistance.ofKey(e.key) != null ||
            engine.BestTimeWindow.ofKey(e.key) != null,
        board: b,
      ),
    );
  }

  for (final g in trails ?? trailBoards(runs)) {
    if (g.runs.isEmpty) continue;
    // Use the RunSummary UTC start instant so trails compare on the exact same
    // clock as Leaderboard.BoardRun.date (TrailRunFacts.start is wall-clock).
    final instants = [for (final r in g.runs) ?runStartById[r.id]];
    if (instants.isEmpty) continue;
    final lastDone = instants.reduce((a, c) => a.isAfter(c) ? a : c);
    items.add(
      SortedBoardItem(
        key: g.key,
        title: g.name,
        category: BoardCategory.trail,
        lastDoneAt: lastDone,
        isIncidentalSlice: false,
        trail: g,
      ),
    );
  }

  items.sort(_compareBoardItems);
  return items;
}

int _compareBoardItems(SortedBoardItem a, SortedBoardItem b) {
  final byDate = b.lastDoneAt.compareTo(a.lastDoneAt);
  if (byDate != 0) return byDate;
  if (a.isIncidentalSlice != b.isIncidentalSlice) {
    return a.isIncidentalSlice ? 1 : -1;
  }
  if (a.isIncidentalSlice && b.isIncidentalSlice) {
    final ma = engine.Leaderboards.metresOf(a.key);
    final mb = engine.Leaderboards.metresOf(b.key);
    if (ma != null && mb != null && ma != mb) return mb.compareTo(ma);
    if (ma != null && mb == null) return -1;
    if (ma == null && mb != null) return 1;
    final wa = engine.BestTimeWindow.ofKey(a.key)?.seconds ?? 0;
    final wb = engine.BestTimeWindow.ofKey(b.key)?.seconds ?? 0;
    if (wa != wb) return wb.compareTo(wa);
  }
  final byTitle = a.title.compareTo(b.title);
  if (byTitle != 0) return byTitle;
  return a.key.compareTo(b.key);
}

/// Summary metadata for the Progress Overview tab (count, unseen PB indicator,
/// and top recent boards peek).
({int count, bool hasUnseenPb, List<SortedBoardItem> recent}) boardsSummary({
  required Boards boards,
  required List<RunSummary> runs,
  required Units units,
  required DateTime now,
  required CourseNamesController courseNames,
  required Map<String, String> pbSeen,
  required bool actual,
}) {
  final shown = boards.ranked(actual: actual, units: units);
  final items = buildSortedBoards(
    boards: boards,
    shown: shown,
    runs: runs,
    units: units,
    courseNames: courseNames,
  );
  final unseen = items.any((item) {
    final pb = item.board?.pb;
    return pb != null &&
        item.isFresh(now) &&
        !Boards.pbIsSeen(pbSeen, item.key, pb.runId, actual: actual);
  });
  return (count: items.length, hasUnseenPb: unseen, recent: items);
}

/// Human-readable recency stamp for a board's latest run (`Today`, `Yesterday`,
/// `3 days ago`, or `Sun 13 Dec`). Compares UTC calendar dates from the local
/// y/m/d so DST spring-forward/fall-back transitions never skew day counts.
String boardRecencyLabel(DateTime date, DateTime now) {
  final d = date.toLocal();
  final n = now.toLocal();
  final dDay = DateTime.utc(d.year, d.month, d.day);
  final nDay = DateTime.utc(n.year, n.month, n.day);
  final days = nDay.difference(dDay).inDays;
  if (days <= 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days < 7) return '$days days ago';
  if (d.year == n.year) return Fmt.dayDate(date);
  return '${Fmt.dayMonth(date)} ${d.year}';
}

/// Formats one board item's headline value (for cards and the Overview peek).
String boardHeadlineValue(
  SortedBoardItem item,
  Units units, {
  required bool actual,
}) {
  if (item.trail case final g?) {
    final best = g.bestBy(actual: actual);
    return Fmt.clock(g.timeMs(best, actual: actual));
  }
  final b = item.board!;
  return _value(b, b.rankValue(b.pb!), units);
}

/// Accent dot colour for a board category pill.
Color boardCategoryColor(RunSoloTokens t, BoardCategory category) =>
    switch (category) {
      BoardCategory.parkrun => t.typeGoal,
      BoardCategory.interval => t.typeIntervals,
      BoardCategory.distance => t.typeFree,
      BoardCategory.trail => t.typeTrail,
      BoardCategory.test => t.typeTests,
    };

/// Short pill label for a board category.
String boardCategoryPillLabel(BoardCategory category) => switch (category) {
  BoardCategory.interval => 'INTERVALS',
  BoardCategory.distance => 'DISTANCE',
  BoardCategory.parkrun => kEventNames.parkrun.toUpperCase(),
  BoardCategory.trail => 'TRAIL',
  BoardCategory.test => 'TEST',
};

String _filterLabel(BoardCategory category) => switch (category) {
  BoardCategory.interval => 'Intervals',
  BoardCategory.distance => 'Distance',
  BoardCategory.parkrun => kEventNames.parkrun,
  BoardCategory.trail => 'Trails',
  BoardCategory.test => 'Tests',
};

/// The boards overview (Option A Progress redesign): every board the runs have
/// earned — distance (goals included), intervals, courses, tests and trails — unified and
/// ordered by last done (most recently completed first).
class BoardsOverview extends StatefulWidget {
  const BoardsOverview({super.key, this.embedded = false});

  /// Inside another scroll view: wraps its content and leaves the scrolling
  /// and outer padding to the parent.
  final bool embedded;

  @override
  State<BoardsOverview> createState() => _BoardsOverviewState();
}

class _BoardsOverviewState extends State<BoardsOverview> {
  Future<({Boards boards, List<RunSummary> runs})>? _load;
  SettingsController? _settings;
  AppServices? _services;
  BoardCategory? _filter;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final services = AppServices.of(context);
    if (_services != services) {
      _settings?.removeListener(_settingsChanged);
      _services?.history.derivedChanged.removeListener(_reload);
      _services = services;
      // A board detail marks its PB seen (A11.6): the NEW tags refresh.
      _settings = services.settings..addListener(_settingsChanged);
      services.history.derivedChanged.addListener(_reload);
      _load = _fetch(services);
    }
  }

  Future<({Boards boards, List<RunSummary> runs})> _fetch(
    AppServices services,
  ) async {
    final boards = await services.history.boards();
    final runs = await services.history.list();
    return (boards: boards, runs: runs);
  }

  void _reload() {
    if (!mounted || _services == null) return;
    setState(() => _load = _fetch(_services!));
  }

  void _settingsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _settings?.removeListener(_settingsChanged);
    _services?.history.derivedChanged.removeListener(_reload);
    super.dispose();
  }

  void _openBoard(String key, ({Boards boards, List<RunSummary> runs}) data) {
    Navigator.of(context).push(boardDetailRoute(context, key, initial: data));
  }

  void _openTrail(String trailKey) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => TrailBoardScreen(trailKey: trailKey)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final services = AppServices.of(context);
    return FutureBuilder<({Boards boards, List<RunSummary> runs})>(
      future: _load,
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
        final boards = data.boards;
        final trails = trailBoards(data.runs);
        if (boards.isEmpty && trails.isEmpty) {
          return _Empty(parkrun: kEventNames.parkrun);
        }
        final units = services.settings.settings.units;
        final seen = services.settings.settings.pbSeen;
        final canSwitch =
            boards.hasTwins(units) || trails.any((g) => g.hasTwins);
        final actual = services.settings.settings.boardsActual;
        final shown = boards.ranked(actual: actual, units: units);
        final now = services.now();
        final allItems = buildSortedBoards(
          boards: boards,
          shown: shown,
          runs: data.runs,
          units: units,
          courseNames: services.courseNames,
          trails: trails,
        );
        if (allItems.isEmpty) {
          return _Empty(parkrun: kEventNames.parkrun);
        }
        final presentCategories = [
          for (final c in BoardCategory.values)
            if (allItems.any((i) => i.category == c)) c,
        ];
        final activeFilter = presentCategories.contains(_filter)
            ? _filter
            : null;
        final visible = activeFilter == null
            ? allItems
            : [
                for (final i in allItems)
                  if (i.category == activeFilter) i,
              ];

        bool unseen(SortedBoardItem item) {
          final pb = item.board?.pb;
          return pb != null &&
              !Boards.pbIsSeen(seen, item.key, pb.runId, actual: actual);
        }

        final labels = CourseLabels(data.runs, services.courseNames);
        String titleOf(String key) => _titleOf(boards, labels, key, units);
        // A new best is a True Pace one, whatever the switch shows.
        final strip = activeFilter == null
            ? _latestBest(boards.byKey, titleOf, now)
            : null;
        final labelTrue =
            strip != null && actual && boards.offers(strip.key, units);
        // The first row would say the strip's result again right under it.
        // It stays when it has something else to say: the clock figure, or a
        // newer run that was not the best.
        final repeats =
            strip != null &&
            !labelTrue &&
            visible.first.key == strip.key &&
            !strip.board.ranked.any(
              (r) => r.date.isAfter(strip.board.pb!.date),
            );
        final rows = repeats ? visible.skip(1) : visible;

        return ListView(
          key: const ValueKey('boards-overview'),
          shrinkWrap: widget.embedded,
          physics: widget.embedded
              ? const NeverScrollableScrollPhysics()
              : null,
          padding: widget.embedded
              ? EdgeInsets.zero
              : const EdgeInsets.fromLTRB(
                  Space.screenGutter,
                  Space.x8,
                  Space.screenGutter,
                  Space.x32,
                ),
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: Space.x12),
              child: Text(
                'SORTED · LAST DONE FIRST',
                style: RunSoloType.kicker.copyWith(color: t.inkMuted),
              ),
            ),
            if (canSwitch) const BoardPaceSwitch(),
            if (presentCategories.length >= 2) ...[
              _FilterStrip(
                categories: presentCategories,
                selected: activeFilter,
                onSelect: (c) => setState(() => _filter = c),
              ),
              const SizedBox(height: Space.x12),
            ],
            if (boards.updating)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.x12),
                child: Text(
                  'Updating your boards',
                  style: RunSoloType.label13.copyWith(color: t.inkSecondary),
                ),
              ),
            if (strip != null) ...[
              _LatestBestStrip(
                spot: strip,
                units: units,
                // Say so where the cards below are on the clock.
                labelTrue: labelTrue,
                // The row under it is not drawn: its figure flies from here.
                hero: repeats,
                onTap: () => _openBoard(strip.key, data),
              ),
              const SizedBox(height: Space.x16),
            ],
            for (final item in rows) ...[
              if (item.trail case final g?)
                _TrailCard(
                  item: item,
                  group: g,
                  actual: actual,
                  now: now,
                  onTap: () => _openTrail(g.key),
                )
              else
                _BoardCard(
                  item: item,
                  units: units,
                  actual: actual && canSwitch,
                  now: now,
                  fresh: item.isFresh(now) && unseen(item),
                  onTap: () => _openBoard(item.key, data),
                ),
              const SizedBox(height: Space.x12),
            ],
          ],
        );
      },
    );
  }
}

/// A board's display name: the course's own label for a course board, the
/// test's name, otherwise the engine's dynamic goal / distance / window /
/// session title.
String _titleOf(Boards boards, CourseLabels labels, String key, Units units) {
  if (key == engine.ComparisonKey.cooper) return '12-minute test';
  if (engine.ComparisonKey.isParkrun(key) &&
      key != engine.ComparisonKey.parkrun) {
    return labels.labelOf(
      key.substring(engine.ComparisonKey.parkrun.length + 1),
    );
  }
  return boards.titleOf(key, kEventNames, units: units);
}

BoardCategory _categoryOf(String key) {
  // Custom goal boards (`goal:d*` / `goal:t*`), best-effort distances and
  // distance-in-time windows are all "how far / how fast over a distance or
  // time": one Distance group, no orphans.
  if (engine.ComparisonKey.isGoal(key) ||
      engine.BestTimeWindow.ofKey(key) != null ||
      engine.BestEffortDistance.ofKey(key) != null) {
    return BoardCategory.distance;
  }
  if (engine.ComparisonKey.isParkrun(key)) return BoardCategory.parkrun;
  if (key == engine.ComparisonKey.cooper) return BoardCategory.test;
  return BoardCategory.interval;
}

class _SpotData {
  const _SpotData({
    required this.key,
    required this.title,
    required this.board,
    required this.previous,
  });
  final String key;
  final String title;
  final engine.Leaderboard board;
  final engine.BoardRun previous;
}

_SpotData? _latestBest(
  Map<String, engine.Leaderboard> boards,
  String Function(String) titleOf,
  DateTime now,
) {
  _SpotData? found;
  for (final e in boards.entries) {
    final b = e.value;
    if (b.length < 2) continue;
    final pb = b.pb;
    if (pb == null ||
        pb.date.isBefore(now.subtract(SortedBoardItem.freshWindow))) {
      continue;
    }
    final isPrimary =
        engine.BestEffortDistance.ofKey(e.key) == null &&
        engine.BestTimeWindow.ofKey(e.key) == null;
    if (found == null) {
      found = _SpotData(
        key: e.key,
        title: titleOf(e.key),
        board: b,
        previous: b.ranked[1],
      );
      continue;
    }
    final foundDate = found.board.pb!.date;
    final foundPrimary =
        engine.BestEffortDistance.ofKey(found.key) == null &&
        engine.BestTimeWindow.ofKey(found.key) == null;
    bool beatsFound() {
      if (pb.date.isAfter(foundDate)) return true;
      if (!pb.date.isAtSameMomentAs(foundDate)) return false;
      if (isPrimary != foundPrimary) return isPrimary;
      final m = engine.Leaderboards.metresOf(e.key) ?? 0;
      final fm = engine.Leaderboards.metresOf(found!.key) ?? 0;
      if (m != fm) return m > fm;
      final w = engine.BestTimeWindow.ofKey(e.key)?.seconds ?? 0;
      final fw = engine.BestTimeWindow.ofKey(found.key)?.seconds ?? 0;
      return w > fw;
    }

    if (beatsFound()) {
      found = _SpotData(
        key: e.key,
        title: titleOf(e.key),
        board: b,
        previous: b.ranked[1],
      );
    }
  }
  return found;
}

/// "17 s", "3 s/km", "110 m", "1.0" - the gap between two results, read
/// the way the board reads its values.
String _gapText(engine.BoardKind kind, double gap, Units units) {
  return switch (kind) {
    engine.BoardKind.bestEffort ||
    engine.BoardKind.course ||
    engine.BoardKind.goalDistance => () {
      final s = gap.round();
      return s < 60 ? '$s s' : Fmt.clock(s * 1000);
    }(),
    engine.BoardKind.interval =>
      '${gap.round()} s/${units == Units.mi ? 'mi' : 'km'}',
    engine.BoardKind.distanceInTime => Fmt.distance(gap, units),
    engine.BoardKind.cooper => gap.toStringAsFixed(1),
  };
}

/// The card's big number: the board's best, read the way the board reads
/// (the VO2 estimate keeps its unit on a line of its own).
String _value(engine.Leaderboard board, double metric, Units units) =>
    switch (board.kind) {
      engine.BoardKind.cooper => metric.round().toString(),
      _ => Boards.value(board, metric, units),
    };

class _FilterStrip extends StatelessWidget {
  const _FilterStrip({
    required this.categories,
    required this.selected,
    required this.onSelect,
  });

  final List<BoardCategory> categories;
  final BoardCategory? selected;
  final ValueChanged<BoardCategory?> onSelect;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      key: const ValueKey('boards-filter-strip'),
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _FilterChip(
            key: const ValueKey('boards-filter-all'),
            label: 'All · Recent',
            selected: selected == null,
            onTap: () => onSelect(null),
          ),
          for (final c in categories) ...[
            const SizedBox(width: Space.x8),
            _FilterChip(
              key: ValueKey('boards-filter-${c.name}'),
              label: _filterLabel(c),
              selected: selected == c,
              onTap: () => onSelect(c),
            ),
          ],
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(SupremeShapes.rPill),
        child: Ink(
          decoration: BoxDecoration(
            color: selected ? SupremePalette.runSoft : t.bgRaised,
            borderRadius: BorderRadius.circular(SupremeShapes.rPill),
            border: Border.all(
              color: selected ? SupremePalette.run : SupremePalette.line200,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Center(
                widthFactor: 1,
                child: Text(
                  label,
                  maxLines: 1,
                  style: RunSoloType.label13.copyWith(
                    color: selected ? SupremePalette.run : t.inkSecondary,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LatestBestStrip extends StatelessWidget {
  const _LatestBestStrip({
    required this.spot,
    required this.units,
    required this.labelTrue,
    required this.hero,
    required this.onTap,
  });
  final _SpotData spot;

  /// The figure flies into the board's detail. Only where no row for the same
  /// board is drawn: one hero per board.
  final bool hero;
  final Units units;
  final bool labelTrue;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final board = spot.board;
    final pb = board.pb!;
    final gap = (board.rankValue(pb) - board.rankValue(spot.previous)).abs();
    // The earned moment of the screen: the new best rolls up once.
    final figure = RollingText(
      _value(board, board.rankValue(pb), units),
      style: RunSoloType.display44.copyWith(color: t.inkPrimary),
      fromZero: true,
    );
    final how = switch (board.kind) {
      engine.BoardKind.cooper => 'up ${_gapText(board.kind, gap, units)}',
      engine.BoardKind.distanceInTime =>
        '${_gapText(board.kind, gap, units)} further',
      _ => '${_gapText(board.kind, gap, units)} quicker',
    };
    return RunCard(
      key: const ValueKey('boards-latest-best'),
      accent: t.accentArc,
      best: true,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'NEW BEST · ${spot.title.toUpperCase()}'
            '${labelTrue ? ' · TRUE PACE' : ''}',
            style: RunSoloType.kicker.copyWith(color: t.accentArc),
          ),
          const SizedBox(height: Space.x4),
          if (hero)
            BoardFigureHero(boardKey: spot.key, child: figure)
          else
            figure,
          Text(
            '${Fmt.dayDate(pb.date)} · $how than ${Fmt.dayDate(spot.previous.date)}',
            style: RunSoloType.body15.copyWith(color: t.inkSecondary),
          ),
        ],
      ),
    );
  }
}

class _BoardCard extends StatelessWidget {
  const _BoardCard({
    required this.item,
    required this.units,
    required this.actual,
    required this.now,
    required this.fresh,
    required this.onTap,
  });
  final SortedBoardItem item;
  final Units units;

  /// The overview's switch is on Actual (a board with no twins still ranks
  /// on True pace, but reads as the switch says).
  final bool actual;
  final DateTime now;
  final bool fresh;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final board = item.board!;
    final pb = board.pb!;
    final byDate = [...board.ranked]..sort((a, b) => a.date.compareTo(b.date));
    final last = byDate.last;
    final rank = board.rankOf(last.runId)!;
    final n = board.length;
    final higher =
        board.kind == engine.BoardKind.cooper ||
        board.kind == engine.BoardKind.distanceInTime;
    final gap = (board.rankValue(last) - board.rankValue(pb)).abs();
    final sub = n == 1
        ? '1 run · the next one races it'
        : rank == 1
        ? '$n runs · best'
        : '$n runs · last #$rank, ${_gapText(board.kind, gap, units)} off';
    final spark = byDate.length > 8
        ? byDate.sublist(byDate.length - 8)
        : byDate;
    final recency = boardRecencyLabel(item.lastDoneAt, now);
    final isToday = recency == 'Today';

    return RunCard(
      key: ValueKey('board-card-${item.key}'),
      accent: boardAccent(t, board.kind),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: _TitleTags(
                  title: item.title,
                  tags: [
                    _CategoryPill(
                      label: boardCategoryPillLabel(item.category),
                      dotColor: boardCategoryColor(t, item.category),
                    ),
                    if (fresh) _Tag(text: 'NEW', filled: t.accentArc),
                    if (pb.isEvent)
                      _Tag(text: kEventNames.parkrun, color: t.typeGoal),
                    if (pb.byClock)
                      _Tag(text: 'no GPS 5K', color: t.inkSecondary),
                    if (pb.official)
                      _Tag(text: 'official', color: t.inkSecondary),
                  ],
                ),
              ),
              const SizedBox(width: Space.x8),
              Text(
                recency,
                style: RunSoloType.label13.copyWith(
                  color: isToday ? t.textOn(t.accentArc) : t.inkMuted,
                  fontWeight: isToday ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: Space.x8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Flies into the detail's hero; rolls only when the best
                    // changes. The box keeps it on one line.
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: BoardFigureHero(
                        boardKey: item.key,
                        child: RollingText(
                          _value(board, board.rankValue(pb), units),
                          maxLines: 1,
                          style: RunSoloType.display44.copyWith(
                            color: t.inkPrimary,
                          ),
                        ),
                      ),
                    ),
                    if (Boards.avgPace(board, board.rankValue(pb), units)
                        case final pace?)
                      Text(
                        '$pace avg ${actual ? 'pace' : 'true pace'}',
                        key: ValueKey('board-card-pace-${item.key}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RunSoloType.micro11.copyWith(
                          color: t.inkSecondary,
                        ),
                      ),
                    if (board.kind == engine.BoardKind.cooper)
                      Text(
                        'VO2 estimate',
                        style: RunSoloType.micro11.copyWith(
                          color: t.inkSecondary,
                        ),
                      ),
                    const SizedBox(height: Space.x4),
                    Text(
                      sub,
                      style: RunSoloType.body15.copyWith(color: t.inkSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: Space.x12),
              SizedBox(
                width: 96,
                child: BoardSpark(
                  values: [for (final r in spark) board.rankValue(r)],
                  lowerBetter: !higher,
                  best: board.rankValue(pb),
                  bestColor: t.accentArc,
                  newestColor: t.inkPrimary,
                  barColor: t.inkMuted,
                  height: 38,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One trail's card on the Boards tab: unified into the last-done list with
/// its best time (heat-adjusted pace over the trail's distance), recency, and
/// spark-bars of the last 8 runs.
class _TrailCard extends StatelessWidget {
  const _TrailCard({
    required this.item,
    required this.group,
    required this.actual,
    required this.now,
    required this.onTap,
  });
  final SortedBoardItem item;
  final engine.TrailGroup group;
  final bool actual;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    int ms(engine.TrailRunFacts r) => group.timeMs(r, actual: actual);
    final best = group.bestBy(actual: actual);
    final last = group.runs.last;
    final n = group.runs.length;
    final rank = 1 + group.runs.where((r) => ms(r) < ms(last)).length;
    final off = ms(last) - ms(best);
    final sub = rank == 1
        ? '$n runs · best'
        : '$n runs · last #$rank, ${Fmt.clock(off)} off';
    final shown = group.runs.length > 8
        ? group.runs.sublist(group.runs.length - 8)
        : group.runs;
    final recency = boardRecencyLabel(item.lastDoneAt, now);
    final isToday = recency == 'Today';

    return RunCard(
      key: ValueKey('board-card-${group.key}'),
      accent: t.typeTrail,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: _TitleTags(
                  title: group.name,
                  tags: [
                    _CategoryPill(
                      label: boardCategoryPillLabel(BoardCategory.trail),
                      dotColor: t.typeTrail,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: Space.x8),
              Text(
                recency,
                style: RunSoloType.label13.copyWith(
                  color: isToday ? t.textOn(t.accentArc) : t.inkMuted,
                  fontWeight: isToday ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: Space.x8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        Fmt.clock(ms(best)),
                        maxLines: 1,
                        softWrap: false,
                        style: RunSoloType.display44.copyWith(
                          color: t.inkPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(height: Space.x4),
                    Text(
                      sub,
                      style: RunSoloType.body15.copyWith(color: t.inkSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: Space.x12),
              SizedBox(
                width: 96,
                child: BoardSpark(
                  values: [for (final r in shown) ms(r) / 1000],
                  lowerBetter: true,
                  best: ms(best) / 1000,
                  bestColor: t.accentArc,
                  newestColor: t.inkPrimary,
                  barColor: t.inkMuted,
                  height: 38,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A card's title and its tags. The tags are one row and never break: beside
/// the title where they fit, else on the line under it.
class _TitleTags extends StatelessWidget {
  const _TitleTags({required this.title, required this.tags});
  final String title;
  final List<Widget> tags;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Wrap(
      spacing: Space.x8,
      runSpacing: Space.x4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          title,
          style: RunSoloType.body15.copyWith(
            color: t.inkPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
        FittedBox(
          key: const ValueKey('board-card-tags'),
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, tag) in tags.indexed) ...[
                if (i > 0) const SizedBox(width: Space.x4),
                tag,
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _CategoryPill extends StatelessWidget {
  const _CategoryPill({required this.label, required this.dotColor});
  final String label;
  final Color dotColor;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: onLedger(t) ? t.bgSunken : t.bgBase,
        borderRadius: BorderRadius.circular(SupremeShapes.rPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: RunSoloType.micro11.copyWith(
              color: t.inkSecondary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text, this.color, this.filled});
  final String text;
  final Color? color;
  final Color? filled;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final fill = filled;
    final fg = fill != null ? readableOn(fill) : (color ?? t.inkSecondary);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: fill ?? (onLedger(t) ? t.bgSunken : null),
        border: fill != null || onLedger(t)
            ? null
            : Border.all(color: t.lineHair),
        borderRadius: BorderRadius.circular(SupremeShapes.rPill),
      ),
      child: Text(
        text,
        style: RunSoloType.micro11.copyWith(
          color: fg,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.parkrun});
  final String parkrun;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Space.x32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              'assets/art/shared_trophy_streak.webp',
              width: 96,
              height: 96,
              excludeFromSemantics: true,
            ),
            const SizedBox(height: Space.x16),
            Text(
              'Nothing to rank yet',
              style: RunSoloType.title28.copyWith(color: t.inkPrimary),
            ),
            const SizedBox(height: Space.x12),
            Text(
              'Your boards build themselves. Finish a run - a $parkrun, '
              'a 5K effort, intervals, a 12-minute test - and the first '
              'one lands here.',
              textAlign: TextAlign.center,
              style: RunSoloType.body15.copyWith(color: t.inkSecondary),
            ),
          ],
        ),
      ),
    );
  }
}
