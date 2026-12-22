import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:run_engine/run_engine.dart' as engine;
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIcons;

import '../app/format.dart';
import '../app/identity_display.dart';
import '../app/quest_sync.dart';
import '../app/routes.dart';
import '../app/services.dart';
import '../platform/gateway.dart';
import '../state/boards.dart';
import '../state/history_store.dart';
import '../state/live_context.dart';
import '../state/progress_snapshot.dart';
import '../state/quests/quest_build.dart';
import '../state/settings.dart';
import '../share/share_card.dart';
import '../share/share_card_sheet.dart';
import '../theme/hero_colour.dart';
import '../theme/lanes.dart';
import '../theme/ledger_tokens.dart';
import '../theme/supreme.dart';
import '../theme/theme.dart';
import '../widgets/home_b/home_b.dart';
import '../widgets/home_data_cards.dart';
import '../widgets/home_scores.dart' show laneUnlockApply;
import '../widgets/pack_panel.dart';
import '../widgets/quests_section.dart';
import '../widgets/race_estimates_card.dart';
import 'board_detail_screen.dart';
import 'boards_overview.dart';
import 'counted_runs_screen.dart';
import 'trail_board_screen.dart';

/// Top-level surfaces of the Progress tab (Option A redesign).
enum ProgressTab { overview, boards }

/// The Progress tab body: pinned OVERVIEW | BOARDS top switcher. Overview
/// shows Standing + Streak/Last Week bento, 2x2 Four Scores, Quests, Recent
/// Boards peek, VO2/Paces/Race Times and How You Compare. Boards shows all
/// earned boards (including Trails) ordered by last done.
class ScoreAnalysis extends StatefulWidget {
  const ScoreAnalysis({
    super.key,
    this.snapshot,
    this.questBoard,
    this.initialTab = ProgressTab.overview,
  });

  /// Goldens and widget tests pass a fixture; production builds one from the
  /// run history with [buildProgressSnapshot].
  final ProgressSnapshot? snapshot;

  /// Goldens pass a fixture board; production builds one from the runs.
  final QuestBoard? questBoard;

  /// Initial top tab (defaults to [ProgressTab.overview]).
  final ProgressTab initialTab;

  @override
  State<ScoreAnalysis> createState() => _ScoreAnalysisState();
}

class _ScoreAnalysisState extends State<ScoreAnalysis> {
  Future<Map<engine.IdentityLane, engine.IdentityScore>>? _scores;
  Future<engine.RaceEstimates?>? _race;
  Future<ProgressSnapshot>? _snap;
  Future<QuestBoard>? _board;
  Future<List<RunSummary>>? _runs;
  Future<({Boards boards, List<RunSummary> runs})>? _boardsData;
  AppServices? _services;

  late ProgressTab _tab = widget.initialTab;

  /// Each score's evidence, and the published sources: closed by default.
  bool _compare = false;
  bool _sources = false;

  /// Where a tapped score block scrolls to.
  final _compareKey = GlobalKey();

  void _showCompare() {
    setState(() => _compare = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _compareKey.currentContext;
      if (!mounted || target == null) return;
      Scrollable.ensureVisible(
        target,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 240),
      );
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final services = AppServices.of(context);
    if (_services != services) {
      _services?.history.derivedChanged.removeListener(_reloadScores);
      _services?.quests.removeListener(_reloadQuests);
      _services = services;
      services.history.derivedChanged.addListener(_reloadScores);
      services.quests.addListener(_reloadQuests);
      _scores = null;
      _race = null;
      _snap = null;
      _board = null;
      _runs = null;
      _boardsData = null;
    }
    _runs ??= services.history.list();
    _boardsData ??= _loadBoardsData(services);
    _snap ??= _loadSnapshot(services);
    _board ??= _loadBoard(services);
    final live = services.live;
    _scores ??= live == null
        ? Future.value(<engine.IdentityLane, engine.IdentityScore>{})
        : live.prepare().then((_) => live.identityScores());
    _race ??= _loadRace(live);
  }

  Future<({Boards boards, List<RunSummary> runs})> _loadBoardsData(
    AppServices services,
  ) async {
    final boards = await services.history.boards();
    final runs = await services.history.list();
    return (boards: boards, runs: runs);
  }

  static Future<engine.RaceEstimates?> _loadRace(LiveContextSource? live) =>
      live == null
      ? Future.value(null)
      : live
            .prepare()
            .then<engine.RaceEstimates?>((_) => live.raceEstimates())
            .catchError((_) => null);

  Future<ProgressSnapshot> _loadSnapshot(AppServices services) async {
    final fixed = widget.snapshot;
    if (fixed != null) return fixed;
    final runs = await services.history.list();
    final q = await syncQuests(services, runs);
    final s = services.settings.settings;
    return buildProgressSnapshot(
      runs,
      now: services.now(),
      sex: s.profileSex,
      hr: services.effortHr,
      birthYear: s.birthYear,
      pausedWeeks: q.pausedWeeks,
      units: s.units,
    );
  }

  /// Never throws: a failure leaves the QUESTS section out.
  Future<QuestBoard> _loadBoard(AppServices services) async {
    final fixed = widget.questBoard;
    if (fixed != null) return fixed;
    if (widget.snapshot != null) return QuestBoard.empty;
    try {
      final List<RunSummary> runs = await services.history.list();
      await syncQuests(services, runs);
      final inputs = services.quests.inputsFor(runs);
      final now = services.now();
      return buildQuestBoard(
        services.quests.state,
        inputs,
        now,
        exposed: questsExposed(inputs.runs, now),
      );
    } catch (e) {
      return QuestBoard.empty;
    }
  }

  void _reloadQuests() {
    if (!mounted) return;
    setState(() {
      _snap = _loadSnapshot(_services!);
      _board = _loadBoard(_services!);
    });
  }

  void _reloadScores() {
    if (!mounted) return;
    final live = _services?.live;
    setState(() {
      _runs = _services!.history.list();
      _boardsData = _loadBoardsData(_services!);
      _snap = _loadSnapshot(_services!);
      _board = _loadBoard(_services!);
      _scores = live == null
          ? Future.value(<engine.IdentityLane, engine.IdentityScore>{})
          : live.prepare().then((_) => live.identityScores());
      _race = _loadRace(live);
    });
  }

  @override
  void dispose() {
    _services?.history.derivedChanged.removeListener(_reloadScores);
    _services?.quests.removeListener(_reloadQuests);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final services = AppServices.of(context);
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return ListenableBuilder(
      listenable: services.settings,
      builder: (context, _) {
        final settings = services.settings.settings;
        return FutureBuilder<({Boards boards, List<RunSummary> runs})>(
          future: _boardsData,
          builder: (context, boardsSnap) {
            final bd = boardsSnap.data;
            final summary = bd == null
                ? null
                : boardsSummary(
                    boards: bd.boards,
                    runs: bd.runs,
                    units: settings.units,
                    now: services.now(),
                    courseNames: services.courseNames,
                    pbSeen: settings.pbSeen,
                    actual: settings.boardsActual,
                  );
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    Space.screenGutter,
                    Space.x8,
                    Space.screenGutter,
                    Space.x12,
                  ),
                  child: _ProgressTabBar(
                    current: _tab,
                    boardCount: summary?.count ?? 0,
                    hasUnseenPb: summary?.hasUnseenPb ?? false,
                    onSelect: (tab) => setState(() => _tab = tab),
                  ),
                ),
                Expanded(
                  child: _tab == ProgressTab.boards
                      ? const BoardsOverview(embedded: false)
                      : _buildOverview(context, services, t, settings, summary),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildOverview(
    BuildContext context,
    AppServices services,
    RunSoloTokens t,
    AppSettings settings,
    ({int count, bool hasUnseenPb, List<SortedBoardItem> recent})? boardSummary,
  ) {
    return FutureBuilder(
      future: _scores,
      builder: (context, snap) {
        final scores =
            snap.data ?? const <engine.IdentityLane, engine.IdentityScore>{};
        final age = settings.birthYear == null
            ? null
            : services.now().year - settings.birthYear!;
        return ListView(
          key: const ValueKey('score-analysis'),
          // The whole page is a short list: build it all, so every lane
          // card exists for finders and screen readers.
          scrollCacheExtent: const ScrollCacheExtent.pixels(10000),
          padding: const EdgeInsets.fromLTRB(
            Space.screenGutter,
            Space.x4,
            Space.screenGutter,
            Space.x32,
          ),
          children: [
            FutureBuilder<ProgressSnapshot>(
              future: _snap,
              initialData: widget.snapshot,
              builder: (context, snap) => PackPanel(
                snapshot: snap.data ?? ProgressSnapshot.empty,
                loaded: snap.data != null,
                units: settings.units,
                onOpenSettings: () =>
                    Navigator.of(context).pushNamed(Routes.settings),
                onShare: packShareData(snap.data?.pack) == null
                    ? null
                    : () => showShareCardSheet(
                        context,
                        data: PackCardData(
                          pack: packShareData(snap.data?.pack)!,
                        ),
                      ),
              ),
            ),
            // Day one the pack above already lists what unlocks each score.
            FutureBuilder<ProgressSnapshot>(
              future: _snap,
              initialData: widget.snapshot,
              builder: (context, snap) =>
                  scores.isEmpty && snap.data?.pack == null
                  ? const SizedBox.shrink()
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: Space.x24),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                scores.isEmpty
                                    ? 'SET YOUR SCORES'
                                    : 'YOUR FOUR SCORES',
                                style: RunSoloType.kicker.copyWith(
                                  color: t.inkSecondary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            InkWell(
                              onTap: _showCompare,
                              borderRadius: BorderRadius.circular(Radii.chip),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minHeight: 44,
                                ),
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: Space.x4,
                                    ),
                                    child: Text(
                                      'How you compare ›',
                                      style: RunSoloType.label13.copyWith(
                                        color: SupremePalette.run,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: Space.x8),
                        HomeLaneBlocks(
                          scores: scores,
                          profileSex: settings.profileSex,
                          age: age,
                          onOpen: _showCompare,
                          onUnlock: (apply) =>
                              Navigator.of(context)
                                  .pushNamed(Routes.start, arguments: apply),
                        ),
                      ],
                    ),
            ),
            FutureBuilder<QuestBoard>(
              future: _board,
              initialData: widget.questBoard,
              builder: (context, snap) {
                final board = snap.data ?? QuestBoard.empty;
                if (board.isEmpty) {
                  return const SizedBox.shrink(key: ValueKey('quests-none'));
                }
                final quests = services.quests;
                return Padding(
                  padding: const EdgeInsets.only(top: Space.x24),
                  child: QuestsSection(
                    board: board,
                    onTake: () => quests.accept(services.now()),
                    onAnother: quests.another,
                    onSkip: quests.skip,
                    onDrop: () => quests.drop(services.now()),
                  ),
                );
              },
            ),
            if (boardSummary != null && boardSummary.recent.isNotEmpty) ...[
              const SizedBox(height: Space.x24),
              _RecentBoardsPeek(
                items: boardSummary.recent.take(2).toList(),
                totalCount: boardSummary.count,
                units: settings.units,
                actual: settings.boardsActual,
                now: services.now(),
                pbSeen: settings.pbSeen,
                onSeeAll: () => setState(() => _tab = ProgressTab.boards),
                onOpenBoard: (item) {
                  if (item.trail case final g?) {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => TrailBoardScreen(trailKey: g.key),
                      ),
                    );
                  } else {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => BoardDetailScreen(boardKey: item.key),
                      ),
                    );
                  }
                },
              ),
            ],
            const SizedBox(height: Space.x16),
            // VO2 estimate and training paces (last-run splits & standalone 5K
            // tile retired from Progress in Option A).
            FutureBuilder<engine.RaceEstimates?>(
              future: _race,
              builder: (context, race) => HomeDataCards(
                vo2Notes: [
                  // Read after prepare, like [race].
                  if (race.data != null) ?services.live?.vo2TrendLine(),
                  ?race.data?.aerobicNote,
                ],
                load: _runs!,
                runs: _runs!,
                units: settings.units,
                now: services.now(),
                showSplits: false,
                showBest5k: false,
                onOpenRun: (r) => Navigator.of(context).pushNamed(
                  r.isFourByFour ? Routes.verdict : Routes.runDetail,
                  arguments: r.id,
                ),
                onTest: () => Navigator.of(context).pushNamed(
                  Routes.start,
                  arguments: laneUnlockApply(engine.IdentityLane.aerobic),
                ),
              ),
            ),
            FutureBuilder<ProgressSnapshot>(
              future: _snap,
              initialData: widget.snapshot,
              builder: (context, snap) {
                final ghost = snap.data?.ghost;
                final story = snap.data?.story;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (ghost != null) ...[
                      GhostCard(ghost: ghost),
                      const SizedBox(height: Space.x12),
                    ],
                    if (story != null) ...[
                      StoryButton(
                        story: story,
                        units: settings.units,
                        onTap: () => Navigator.of(context)
                            .pushNamed(Routes.weeklyStory, arguments: story),
                      ),
                      const SizedBox(height: Space.x12),
                    ],
                  ],
                );
              },
            ),
            FutureBuilder<engine.RaceEstimates?>(
              future: _race,
              builder: (context, snap) {
                final race = snap.data;
                if (race == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(bottom: Space.x24),
                  child: RaceEstimatesCard(
                    estimates: race,
                    showVo2: false,
                    note: services.live
                        ?.effortNote(
                          units: settings.units == Units.mi
                              ? engine.Units.mi
                              : engine.Units.km,
                        )
                        ?.line,
                  ),
                );
              },
            ),
            KeyedSubtree(
              key: _compareKey,
              child: _Disclosure(
                key: const ValueKey('compare-toggle'),
                title: 'HOW YOU COMPARE',
                open: _compare,
                onTap: () => setState(() => _compare = !_compare),
              ),
            ),
            if (_compare) ...[
              Text(
                'Your best qualifying run in the last 42 days, or an older '
                'one marked rough.',
                style: RunSoloType.body15.copyWith(color: t.inkSecondary),
              ),
              const SizedBox(height: Space.x12),
              for (final lane in engine.IdentityLane.values) ...[
                _LaneAnalysis(
                  lane: lane,
                  score: scores[lane],
                  age: age,
                  profileSex: settings.profileSex,
                ),
                const SizedBox(height: Space.x12),
              ],
              _Disclosure(
                key: const ValueKey('sources-toggle'),
                title: 'SOURCES',
                open: _sources,
                onTap: () => setState(() => _sources = !_sources),
              ),
              if (_sources) ...[
                Text(
                  engine.FriendFitnessNorms.caveat,
                  style: RunSoloType.body15.copyWith(color: t.inkSecondary),
                ),
                const SizedBox(height: Space.x8),
                Text(
                  'MID/LONG: ${engine.RacePercentileNorms.source}. '
                  'runrepeat.com/how-do-you-masure-up-the-runners-percentile-calculator',
                  style: RunSoloType.label13.copyWith(color: t.inkSecondary),
                ),
                const SizedBox(height: Space.x8),
                Text(
                  '${engine.FriendFitnessNorms.source}. '
                  'Kaminsky et al., Mayo Clinic Proceedings 2022;97:285-293, Table 3. doi.org/10.1016/j.mayocp.2021.08.020',
                  style: RunSoloType.label13.copyWith(color: t.inkSecondary),
                ),
              ],
            ],
            if (scores.isNotEmpty) ...[
              const SizedBox(height: Space.x16),
              OutlinedButton(
                key: const ValueKey('share-scores'),
                style: ledgerSecondary(t),
                onPressed: () => showShareCardSheet(
                  context,
                  data: scoresCardData(
                    scores,
                    sex: settings.profileSex,
                    age: age,
                  ),
                ),
                child: const Text('SHARE MY SCORES'),
              ),
            ],
            const SizedBox(height: Space.x16),
            Text(
              'Comparisons use published norms for your age band, never other '
              'runners. Names and routes are never shown, and your runs stay '
              'on your phone.',
              key: const ValueKey('pack-footnote'),
              textAlign: TextAlign.center,
              style: RunSoloType.label13.copyWith(color: t.inkSecondary),
            ),
          ],
        );
      },
    );
  }
}

/// Top pill switcher for Progress: OVERVIEW | BOARDS (count + unseen PB dot).
class _ProgressTabBar extends StatelessWidget {
  const _ProgressTabBar({
    required this.current,
    required this.boardCount,
    required this.hasUnseenPb,
    required this.onSelect,
  });

  final ProgressTab current;
  final int boardCount;
  final bool hasUnseenPb;
  final ValueChanged<ProgressTab> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    Widget segment({
      required Key key,
      required ProgressTab tab,
      required String label,
      bool showBadge = false,
    }) {
      final active = current == tab;
      final semanticLabel = showBadge && boardCount > 0
          ? '$label, $boardCount${hasUnseenPb ? ', new best' : ''}'
          : label;
      return Expanded(
        child: Semantics(
          button: true,
          selected: active,
          label: semanticLabel,
          excludeSemantics: true,
          child: InkWell(
            key: key,
            onTap: () => onSelect(tab),
            borderRadius: BorderRadius.circular(SupremeShapes.rPill),
            child: Ink(
              decoration: BoxDecoration(
                color: active ? t.inkPrimary : null,
                borderRadius: BorderRadius.circular(SupremeShapes.rPill),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          label,
                          maxLines: 1,
                          style: RunSoloType.label13.copyWith(
                            color: active ? t.bgBase : t.inkSecondary,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ),
                    ),
                    if (showBadge && boardCount > 0) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: active
                              ? t.bgBase.withValues(alpha: 0.18)
                              : t.inkPrimary.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(
                            SupremeShapes.rPill,
                          ),
                        ),
                        child: Text(
                          '$boardCount',
                          textScaler: MediaQuery.textScalerOf(context)
                              .clamp(maxScaleFactor: 1.2),
                          style: RunSoloType.micro11.copyWith(
                            color: active ? t.bgBase : t.inkSecondary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                    if (showBadge && hasUnseenPb) ...[
                      const SizedBox(width: 5),
                      Container(
                        key: const ValueKey('progress-boards-pb-dot'),
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: active ? HeroColour.lime : t.accentArc,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Material(
      key: const ValueKey('progress-tab-bar'),
      color: t.bgSunken,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SupremeShapes.rPill),
        side: const BorderSide(color: SupremePalette.line200),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          children: [
            segment(
              key: const ValueKey('progress-tab-overview'),
              tab: ProgressTab.overview,
              label: 'OVERVIEW',
            ),
            segment(
              key: const ValueKey('progress-tab-boards'),
              tab: ProgressTab.boards,
              label: 'BOARDS',
              showBadge: true,
            ),
          ],
        ),
      ),
    );
  }
}

/// Top 2 most recently completed boards shown on Overview with a one-tap jump
/// to the full BOARDS tab.
class _RecentBoardsPeek extends StatelessWidget {
  const _RecentBoardsPeek({
    required this.items,
    required this.totalCount,
    required this.units,
    required this.actual,
    required this.now,
    required this.pbSeen,
    required this.onSeeAll,
    required this.onOpenBoard,
  });

  final List<SortedBoardItem> items;
  final int totalCount;
  final Units units;
  final bool actual;
  final DateTime now;
  final Map<String, String> pbSeen;
  final VoidCallback onSeeAll;
  final ValueChanged<SortedBoardItem> onOpenBoard;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Column(
      key: const ValueKey('progress-recent-boards'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'RECENT BOARDS',
                style: RunSoloType.kicker.copyWith(
                  color: t.inkSecondary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            InkWell(
              key: const ValueKey('progress-see-all-boards'),
              onTap: onSeeAll,
              borderRadius: BorderRadius.circular(Radii.chip),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Space.x4),
                    child: Text(
                      'All $totalCount ${totalCount == 1 ? 'board' : 'boards'} →',
                      style: RunSoloType.label13.copyWith(
                        color: SupremePalette.run,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: Space.x8),
        Material(
          color: t.bgRaised,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(SupremeShapes.rMd),
            side: BorderSide(color: SupremeTheme.edge(context, t.lineHair)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) Divider(height: 1, color: t.lineHair),
                _PeekRow(
                  item: items[i],
                  units: units,
                  actual: actual,
                  now: now,
                  isNew:
                      items[i].board?.pb != null &&
                      items[i].isFresh(now) &&
                      !Boards.pbIsSeen(
                        pbSeen,
                        items[i].key,
                        items[i].board!.pb!.runId,
                        actual: actual,
                      ),
                  onTap: () => onOpenBoard(items[i]),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _PeekRow extends StatelessWidget {
  const _PeekRow({
    required this.item,
    required this.units,
    required this.actual,
    required this.now,
    required this.isNew,
    required this.onTap,
  });

  final SortedBoardItem item;
  final Units units;
  final bool actual;
  final DateTime now;
  final bool isNew;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final recency = boardRecencyLabel(item.lastDoneAt, now);
    final count = item.trail?.runs.length ?? item.board!.length;
    final unitNoun = item.category == BoardCategory.interval
        ? (count == 1 ? 'session' : 'sessions')
        : (count == 1 ? 'run' : 'runs');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        item.title,
                        style: RunSoloType.body15.copyWith(
                          color: t.inkPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: boardCategoryColor(t, item.category),
                          shape: BoxShape.circle,
                        ),
                      ),
                      if (isNew)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: t.accentArc,
                            borderRadius: BorderRadius.circular(
                              SupremeShapes.rPill,
                            ),
                          ),
                          child: Text(
                            'NEW',
                            style: RunSoloType.micro11.copyWith(
                              color: readableOn(t.accentArc),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$recency · $count $unitNoun',
                    style: RunSoloType.label13.copyWith(color: t.inkMuted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: Space.x12),
            Text(
              boardHeadlineValue(item, units, actual: actual),
              style: RunSoloType.heading26.copyWith(color: t.inkPrimary),
            ),
          ],
        ),
      ),
    );
  }
}

/// A section title that opens and closes what is under it.
class _Disclosure extends StatelessWidget {
  const _Disclosure({
    super.key,
    required this.title,
    required this.open,
    required this.onTap,
  });
  final String title;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Semantics(
      button: true,
      expanded: open,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: RunSoloType.heading19.copyWith(color: t.inkPrimary),
                ),
              ),
              LaneIcon(
                open ? LaneIcons.chevronUp : LaneIcons.chevronDown,
                color: t.inkSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LaneAnalysis extends StatelessWidget {
  const _LaneAnalysis({
    required this.lane,
    required this.score,
    required this.age,
    required this.profileSex,
  });
  final engine.IdentityLane lane;
  final engine.IdentityScore? score;
  final int? age;
  final ProfileSex profileSex;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final s = score;
    final age = this.age;
    final String contextLine;
    var needsProfile = false;
    String? estimate;
    var extrapolated = false;
    if (s == null) {
      contextLine = switch (lane) {
        engine.IdentityLane.aerobic => 'Your first qualifying session sets it.',
        engine.IdentityLane.speed => 'Log a clean interval session to unlock.',
        engine.IdentityLane.mid =>
          'Log a clean continuous 5K or 10K effort to unlock.',
        engine.IdentityLane.long => 'Log a 15K+ run to unlock.',
      };
    } else if (profileSex != ProfileSex.male &&
        profileSex != ProfileSex.female) {
      needsProfile = true;
      contextLine = 'Add your sex in Settings to see how you compare.';
    } else if (age == null) {
      needsProfile = true;
      contextLine = 'Add your birth year in Settings to see how you compare.';
    } else if ((lane == engine.IdentityLane.aerobic ||
            lane == engine.IdentityLane.speed) &&
        (age < 20 || age > 89)) {
      contextLine = 'Age comparison only covers 20 to 89.';
    } else {
      final female = profileSex == ProfileSex.female;
      if (lane == engine.IdentityLane.aerobic ||
          lane == engine.IdentityLane.speed) {
        final e = engine.FriendFitnessNorms.estimate(
          s.vdot,
          age,
          female: female,
        );
        estimate = e?.label;
        extrapolated = e?.extrapolated ?? false;
        contextLine =
            'Estimate, compared with US ${female ? 'women' : 'men'} '
            '${age ~/ 10 * 10} to ${age ~/ 10 * 10 + 9} tested on a lab treadmill.';
      } else {
        final e = engine.RacePercentileNorms.estimate(
          s.vdot,
          lane,
          s.source,
          female: female,
        );
        estimate = e?.label;
        extrapolated = e?.extrapolated ?? false;
        final distance = engine.RacePercentileNorms.referenceDistance(
          lane,
          s.source,
        );
        contextLine =
            'Estimate. Based on your run, we guessed your $distance time and '
            'compared it with ${female ? 'women' : 'men'} recreational '
            'finishers, all ages. Not a race result.';
      }
    }
    final number = IdentityDisplay.percentileNumber(estimate);
    final time = s == null ? null : IdentityDisplay.equivalentTime(s);
    final timeLabel = IdentityDisplay.equivalentLabel(lane);
    return Container(
      key: ValueKey('analysis-${lane.name}'),
      padding: const EdgeInsets.all(Space.x16),
      decoration: BoxDecoration(
        color: t.bgRaised,
        border:
            SupremeTheme.cardBorder(context) ??
            (onLedger(t) ? null : Border.all(color: t.lineHair)),
        borderRadius: BorderRadius.circular(
          onLedger(t) ? Ledger.radiusCard : Radii.card,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            lane.name.toUpperCase(),
            style: RunSoloType.micro11.copyWith(color: t.inkSecondary),
          ),
          const SizedBox(height: Space.x8),
          Text(
            s == null
                ? 'LOCKED'
                : estimate == null
                ? 'CAN\'T COMPARE YET'
                : '$number percentile',
            style: RunSoloType.heading19.copyWith(color: t.inkPrimary),
          ),
          const SizedBox(height: Space.x8),
          if (s != null && s.stale) ...[
            Text(
              'Rough: fitness index '
              '${(s.vdot * (1 - s.uncertaintyPct / 100)).toStringAsFixed(1)}'
              ' to '
              '${(s.vdot * (1 + s.uncertaintyPct / 100)).toStringAsFixed(1)}'
              ' (±${s.uncertaintyPct}%). '
              'Last measured ${Fmt.dayMonth(s.date)}.',
              key: ValueKey('analysis-${lane.name}-rough'),
              style: RunSoloType.body15.copyWith(color: t.inkSecondary),
            ),
          ],
          if (s != null) ...[
            Text(
              '${s.source == 'Cooper test' ? '12-minute test' : s.source} · ${Fmt.dayDate(s.date)} · fitness index ${s.vdot.toStringAsFixed(1)}',
              style: RunSoloType.body15.copyWith(color: t.inkPrimary),
            ),
          ],
          if (s != null && s.source != 'Cooper test')
            Text(
              'Scored at true pace: hills and heat taken out.',
              key: ValueKey('analysis-${lane.name}-truepace'),
              style: RunSoloType.body15.copyWith(color: t.inkSecondary),
            ),
          if (s != null &&
              (s.source == engine.TrailScore.longSource ||
                  s.source == 'trail run'))
            Text(
              '${engine.TrailScore.note}.',
              key: ValueKey('analysis-${lane.name}-trail'),
              style: RunSoloType.body15.copyWith(color: t.inkPrimary),
            ),
          if (time != null && timeLabel != null)
            Text(
              '$timeLabel $time',
              style: RunSoloType.body15.copyWith(color: t.inkPrimary),
            ),
          if (extrapolated && estimate != null)
            Text(
              '${(int.tryParse(number ?? '') ?? 50) > 50 ? 'Above' : 'Below'} '
              'the published table, so this is an estimate from the shape of '
              'the data.',
              key: ValueKey('analysis-${lane.name}-extrapolated'),
              style: RunSoloType.label13.copyWith(color: t.inkSecondary),
            ),
          if (needsProfile)
            InkWell(
              key: ValueKey('analysis-${lane.name}-profile'),
              onTap: () => Navigator.of(context).pushNamed(Routes.settings),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.x8),
                child: Text(
                  contextLine,
                  style: RunSoloType.body15.copyWith(
                    color: t.inkPrimary,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
            )
          else
            Text(
              contextLine,
              style: RunSoloType.body15.copyWith(color: t.inkSecondary),
            ),
          if (s != null)
            TextButton(
              onPressed: () =>
                  Navigator.of(context)
                      .pushNamed(Routes.runDetail, arguments: s.runId),
              child: const Text('VIEW SOURCE RUN'),
            ),
          if (lane == engine.IdentityLane.mid)
            TextButton(
              key: const ValueKey('analysis-mid-counted-runs'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const CountedRunsScreen(),
                ),
              ),
              child: const Text('COUNTED RUNS'),
            ),
        ],
      ),
    );
  }
}
