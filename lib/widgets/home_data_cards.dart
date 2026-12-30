/// Home's figures cards: the last run's pace by km, the VO2 and 5K tiles, and
/// the training paces. Every figure is one the app already holds; a card with
/// nothing real to show is not there.
library;

import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:supreme_visuals/supreme_visuals.dart'
    show FirstVisible, Odometer;

import '../app/format.dart';
import '../app/services.dart';
import '../platform/gateway.dart';
import '../screens/run_detail_screen.dart' show splitBarsOf, splitUnitsOf;
import '../state/boards.dart';
import '../state/history_store.dart';
import '../state/max_hr.dart';
import '../theme/ledger_tokens.dart';
import '../theme/supreme.dart';
import '../theme/theme.dart';
import 'run_type_color.dart';
import 'splits_bars.dart';

class HomeDataCards extends StatefulWidget {
  const HomeDataCards({
    super.key,
    required this.load,
    required this.runs,
    required this.units,
    required this.now,
    required this.onOpenRun,
    this.onOpenProgress,
    this.onTest,
    this.vo2Notes = const [],
    this.showSplits = true,
    this.showBest5k = true,
  });

  /// A fitness figure older than this asks for a new test.
  static const int staleTestDays = 84;

  /// Home's current load: a new one means read again.
  final Object load;
  final Future<List<RunSummary>> runs;
  final Units units;
  final DateTime now;
  final void Function(RunSummary run) onOpenRun;
  final VoidCallback? onOpenProgress;

  /// Opens the test picker.
  final VoidCallback? onTest;

  /// Lines under the VO2 tile's source: the trend and the aerobic note.
  final List<String> vo2Notes;

  /// Progress Option A hides duplicate last-run splits and standalone 5K best.
  final bool showSplits;
  final bool showBest5k;

  @override
  State<HomeDataCards> createState() => _HomeDataCardsState();
}

/// What the cards show; a null part has no card.
class _Figures {
  const _Figures({this.last, this.vo2, this.boards, this.paces});
  final RunDetail? last;
  final engine.FitnessHero? vo2;

  /// For the 5K tile, which follows the boards' switch.
  final Boards? boards;
  final engine.TargetPaces? paces;
}

class _HomeDataCardsState extends State<HomeDataCards> {
  Future<_Figures>? _figures;

  // The last run as read, kept while its file and sidecar are unchanged.
  String? _detailKey;
  Future<RunDetail?>? _detail;

  Future<RunDetail?> _load(RunStore history, String id) async {
    final key = '$id:${await history.changeKey(id)}';
    if (key != _detailKey) {
      _detailKey = key;
      _detail = history.load(id);
    }
    try {
      return await _detail;
    } catch (_) {
      _detailKey = null; // Read again next time.
      rethrow;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _figures ??= _read();
  }

  @override
  void didUpdateWidget(HomeDataCards old) {
    super.didUpdateWidget(old);
    if (!identical(old.load, widget.load)) _figures = _read();
  }

  /// Each part on its own: one failed read costs only its card.
  Future<_Figures> _read() async {
    final services = AppServices.of(context);
    Future<T?> part<T>(Future<T?> Function() read) async {
      try {
        return await read();
      } catch (_) {
        return null;
      }
    }

    final last = await part(() async {
      RunSummary? latest;
      for (final r in await widget.runs) {
        if (r.missing) continue;
        if (latest == null || r.start.isAfter(latest.start)) latest = r;
      }
      // Only runs that run detail charts by km: a session has reps.
      if (latest == null ||
          (latest.mode != RecordMode.free && latest.mode != RecordMode.trail)) {
        return null;
      }
      return _load(services.history, latest.id);
    });
    final live = services.live;
    final vo2 = await part(() async {
      await live?.prepare();
      return live?.vo2Hero();
    });
    final paces = await part(() async {
      await live?.prepare();
      return services.currentTargetPaces();
    });
    final boards = await part(() async => services.history.boards());
    return _Figures(last: last, vo2: vo2, boards: boards, paces: paces);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_Figures>(
    future: _figures,
    builder: (context, snap) {
      final f = snap.data;
      if (f == null) return const SizedBox.shrink();
      // The 5K tile follows the boards' switch, which sits below it.
      return ListenableBuilder(
        listenable: AppServices.of(context).settings,
        builder: (context, _) {
          final cards = <Widget>[
            if (widget.showSplits) ?_splits(context, f.last),
            ?_tiles(context, f),
            ?_paces(context, f.paces),
          ];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            // Spacing goes after each card, so no cards means no gap at all.
            children: [
              for (final c in cards) ...[c, const SizedBox(height: Space.x16)],
            ],
          );
        },
      );
    },
  );

  Widget? _splits(BuildContext context, RunDetail? d) {
    if (d == null) return null;
    final services = AppServices.of(context);
    final unit = splitUnitsOf(d);
    final bars = splitBarsOf(
      d.analysis.freeRun,
      unit,
      widget.units,
      run: d.run,
      // Zones from a made-up max HR are not the runner's.
      zones: services.maxHr.source == MaxHrSource.fallback
          ? null
          : services.hrZones,
    );
    if (bars.where((b) => b.paceSecPerKm != null).length < 2) return null;
    return _Card(
      key: const ValueKey('home-last-splits'),
      onTap: () => widget.onOpenRun(d.summary),
      child: SplitsBars(
        title: unit == Units.mi
            ? 'LAST RUN · PACE PER MILE'
            : 'LAST RUN · PACE PER KM',
        units: widget.units,
        noHrColor: (t) => runTypeColor(d.summary, t),
        bars: bars,
      ),
    );
  }

  /// The figure is too old to lean on: ask for a new test.
  bool _wantsTest(engine.FitnessHero v) =>
      widget.onTest != null &&
      widget.now.difference(v.asOf).inDays > HomeDataCards.staleTestDays;

  Widget _testNudge(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return InkWell(
      key: const ValueKey('home-vo2-test'),
      onTap: widget.onTest,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            'Run a test to update ›',
            style: RunSoloType.body15.copyWith(
              color: t.inkPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  Widget? _tiles(BuildContext context, _Figures f) {
    final tiles = <Widget>[
      if (f.vo2 case final v?)
        _Tile(
          key: const ValueKey('home-vo2-tile'),
          kicker: 'VO2 EST.',
          // Whole numbers, as everywhere else the estimate shows; a stale
          // one says it is rough, as the race card does.
          value: '${v.stale ? '~' : ''}${v.vo2.round()}',
          lines: [
            '${v.stale ? 'Rough, from' : 'From'} your '
                '${v.carriedFrom(widget.now)}',
            ...widget.vo2Notes,
          ],
          action: _wantsTest(v) ? _testNudge(context) : null,
          onTap: widget.onOpenProgress,
        ),
      if (widget.showBest5k) ?_best5k(f.boards),
    ];
    if (tiles.isEmpty) return null;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, tile) in tiles.indexed) ...[
            if (i > 0) const SizedBox(width: Ledger.cardGap),
            Expanded(child: tile),
          ],
        ],
      ),
    );
  }

  /// The 5K board's best, as the boards' switch ranks it, and how far it beat
  /// the best standing before it.
  Widget? _best5k(Boards? boards) {
    final settings = AppServices.of(context).settings.settings;
    final offered = boards?.offers('be:5000', settings.units) ?? false;
    final actual = offered && settings.boardsActual;
    final board = boards?.ranked(
      actual: actual,
      units: settings.units,
    )['be:5000'];
    final pb = board?.pb;
    if (board == null || pb == null) return null;
    final best = board.rankValue(pb);
    double? before;
    for (final r in board.ranked) {
      if (!r.date.isBefore(pb.date)) continue;
      final v = board.rankValue(r);
      if (before == null || v < before) before = v;
    }
    final gain = before == null ? 0 : (before - best).round();
    final day = pb.date.toLocal();
    final year = day.year == widget.now.year ? '' : ' ${day.year}';
    return _Tile(
      key: const ValueKey('home-5k-tile'),
      kicker: '5K BEST',
      value: Fmt.clock((best * 1000).round()),
      lines: [
        '${actual
                ? 'Actual time, '
                : best == pb.metric
                ? ''
                : 'True time, '}'
            '${Fmt.dayMonth(day)}$year',
        if (pb.byClock) 'Start to finish, no clean GPS 5K',
        if (gain > 0)
          '${gain < 60 ? '$gain s' : Fmt.clock(gain * 1000)} quicker than before',
      ],
      onTap: widget.onOpenProgress,
    );
  }

  /// No test nudge here: paces come from the same figure as the VO2 tile,
  /// so the tile is there whenever this card is, and asks once.
  Widget? _paces(BuildContext context, engine.TargetPaces? paces) {
    if (paces == null) return null;
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final services = AppServices.of(context);
    final zones = services.maxHr.source == MaxHrSource.fallback
        ? null
        : services.hrZones;
    return _Card(
      key: const ValueKey('home-paces'),
      // The figures roll when the card first comes into view, not at launch.
      child: FirstVisible(
        builder: (context, seen) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'TRAINING PACES',
              style: RunSoloType.kicker.copyWith(color: t.inkSecondary),
            ),
            for (final i in engine.PaceIntensity.values)
              if (paces[i] case final p?) ...[
                const SizedBox(height: Space.x12),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: Space.x8,
                  children: [
                    Text(
                      i.label,
                      style: RunSoloType.body15.copyWith(
                        color: t.inkPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    // The figures roll up from 0 once, when the card first
                    // shows, then rest as plain text.
                    Odometer(
                      Fmt.paceUnit(p.trueSecPerKm, widget.units),
                      play: seen,
                      style: RunSoloType.body15.copyWith(
                        color: t.inkPrimary,
                        fontWeight: FontWeight.w700,
                        fontFeatures: RunSoloType.tabular,
                      ),
                    ),
                  ],
                ),
                Text(
                  engine.TargetPaces.effortLine(i, zones),
                  style: RunSoloType.label13.copyWith(color: t.inkSecondary),
                ),
              ],
            const SizedBox(height: Space.x12),
            Text(
              // Flat, cool-day figures; easy is a ceiling.
              '${paces.sourceLine}. Flat, cool day; easy can be slower.',
              style: RunSoloType.label13.copyWith(color: t.inkMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({super.key, required this.child, this.onTap});
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Material(
      color: t.bgRaised,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Ledger.radiusCard),
        side: SupremeTheme.maybeOf(context) == null
            ? BorderSide.none
            : const BorderSide(color: SupremePalette.line200),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(Ledger.cardPad),
          child: child,
        ),
      ),
    );
  }
}

/// A kicker, one big figure and a line or two on where it came from.
class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.kicker,
    required this.value,
    required this.lines,
    this.action,
    this.onTap,
  });
  final String kicker;
  final String value;
  final List<String> lines;

  /// A tappable row of its own under the lines.
  final Widget? action;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return _Card(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            kicker,
            style: RunSoloType.kicker.copyWith(color: t.inkSecondary),
          ),
          const SizedBox(height: Space.x4),
          Text(value, style: RunSoloType.title28.copyWith(color: t.inkPrimary)),
          for (final line in lines) ...[
            const SizedBox(height: Space.x4),
            Text(
              line,
              style: RunSoloType.label13.copyWith(color: t.inkSecondary),
            ),
          ],
          ?action,
        ],
      ),
    );
  }
}
