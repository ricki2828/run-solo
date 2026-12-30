/// Personal leaderboards in the app (LB3; design addendum A10.2, A10.3):
/// the engine's LB2 fold over the index entries, and the rank / PB chips a
/// result screen shows. One fold for every screen (verdict, Laps / Free
/// summary, 12-minute test, the event result, the Boards tab).
library;

import 'package:flutter/foundation.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../app/format.dart';
import '../platform/gateway.dart';
import 'run_index.dart';

/// One A10.3 chip: which board, what it says, and whether it is a PB (Arc,
/// fires M5) or a hairline rank / first entry.
@immutable
class BoardChip {
  const BoardChip({
    required this.boardKey,
    required this.label,
    required this.pb,
    this.pending = false,
  });
  final String boardKey;
  final String label;
  final bool pb;

  /// The best-effort boards are still being built (this run's, or others'
  /// after an engine bump): a hairline "Checking your boards" that never
  /// claims a PB until they are complete (#71 review P1).
  final bool pending;

  static const String pendingLabel = 'Checking your boards';

  @override
  String toString() => '${pb ? 'PB ' : ''}${pending ? '… ' : ''}$label';
}

/// Where one run's board value came from (LB3d): the detail's "From km
/// 2.1 to 7.1 of a 7.4 km Free run" line under the hero, and the test
/// board's "2.80 km in 12 minutes".
@immutable
class BoardSource {
  const BoardSource({required this.totalM, this.sessionName, this.cooperM});

  /// The whole run's distance.
  final double totalM;
  final String? sessionName;

  /// A valid test's distance (C1), for the Cooper board's provenance.
  final double? cooperM;
}

class Boards {
  Boards._(
    this._inputs,
    this._names, {
    required this.pendingIds,
    required this.sources,
  }) : byKey = engine.Leaderboards.fold(_inputs.values);

  /// The boards over [entries] (the index, or the memory store's
  /// equivalent). [updating]: some entry has no derived data yet, so the
  /// best-effort boards may be missing runs ("Updating your boards").
  factory Boards.fold(Iterable<RunIndexEntry> entries) {
    final list = entries.toList();
    final names = <String, String>{};
    for (final e in list) {
      final k = e.comparisonKey;
      if (k == null) continue;
      final name =
          e.row?.session?.name ?? engine.SessionCatalogue.ownerOfKey(k)?.name;
      if (name != null) names[k] = name;
    }
    return Boards._(
      {for (final e in list) e.id: e.boardInput()},
      names,
      pendingIds: {
        for (final e in list)
          if (!(e.derived?.isCurrent ?? false) && !e.derivedFailed) e.id,
      },
      sources: {
        for (final e in list)
          e.id: BoardSource(
            totalM: e.distanceM,
            sessionName: e.row?.session?.name,
            cooperM: e.row?.cooper?.valid == true
                ? e.row!.cooper!.testDistanceM
                : null,
          ),
      },
    );
  }

  static final Boards empty = Boards._(
    const {},
    const {},
    pendingIds: {},
    sources: const {},
  );

  final Map<String, engine.BoardInput> _inputs;

  /// Interval comparison key → the session's name, for labels.
  final Map<String, String> _names;

  /// Runs whose derived data (best efforts) is not built yet.
  final Set<String> pendingIds;

  /// Provenance per run id, for the board detail's hero line.
  final Map<String, BoardSource> sources;

  /// The input one run folded in with: the detail reads its best-effort
  /// window offsets for the "From km …" line.
  engine.BoardInput? inputOf(String runId) => _inputs[runId];

  /// Where [runId]'s value came from.
  BoardSource? sourceOf(String runId) => sources[runId];

  /// Some run has no derived data yet, so the best-effort boards may be
  /// missing runs ("Updating your boards").
  bool get updating => pendingIds.isNotEmpty;

  /// [runId]'s own best efforts are not built yet.
  bool pendingFor(String runId) => pendingIds.contains(runId);
  final Map<String, engine.Leaderboard> byKey;

  bool get isEmpty => byKey.isEmpty;

  /// The same boards ranked on the clock. Only the board screens read it
  /// (their switch); chips, PBs and Home stay on [byKey].
  late final Map<String, engine.Leaderboard> byActual =
      engine.Leaderboards.fold(_inputs.values, trueRanked: false);

  /// The boards as the switch has them. A board whose two figures print the
  /// same stays on its True Pace ranking.
  Map<String, engine.Leaderboard> ranked({
    required bool actual,
    required Units units,
  }) => !actual
      ? byKey
      : {
          for (final e in byKey.entries)
            e.key: e.value.hasTwinsIn(_engineUnits(units))
                ? byActual[e.key]!
                : e.value,
        };

  static engine.Units _engineUnits(Units units) =>
      units == Units.mi ? engine.Units.mi : engine.Units.km;

  /// [key]'s board offers the switch, printed in [units].
  bool offers(String key, Units units) =>
      byKey[key]?.hasTwinsIn(_engineUnits(units)) ?? false;

  /// Switching changes a value on some board.
  bool hasTwins(Units units) => byKey.keys.any((k) => offers(k, units));

  /// A11.6 "PB seen", per figure: on Actual the best can be another run. A
  /// best seen on True Pace counts as seen on Actual too.
  static bool pbIsSeen(
    Map<String, String> seen,
    String key,
    String runId, {
    required bool actual,
  }) => seen[key] == runId || (actual && seen[pbKey(key, true)] == runId);

  static String pbKey(String key, bool actual) => actual ? '$key|actual' : key;

  /// The companion's `pb`: `half`, `10k` or `5k` (the longest that applies)
  /// with that best effort's own time in seconds (it can be a stretch inside
  /// a longer run). Only when all of these hold, so the coach and the result
  /// screen's own PB chip never disagree:
  /// - the effort is strictly faster, on the clock, than the same distance in
  ///   every earlier run, and there is an earlier effort (a first 10K is not
  ///   a PB);
  /// - the chip's rule says PB too: first on that `be:*` board as it stood
  ///   that day, on True Pace (heat and hills out);
  /// - not a Trail run (the wire has no trail PB); interval sessions (a goal
  ///   run apart) and Cooper tests do not count, either way;
  /// - the effort ran without a stop of [maxPbPauseMs] or more inside it (a
  ///   goal run bridged over a long pause is not a continuous time);
  /// - no run on or before this one still has its best efforts being built:
  ///   an unbuilt run could hold a faster time, so a PB cannot be told yet.
  ({String wire, int seconds})? companionPb(String runId) {
    final run = _inputs[runId];
    if (run == null) return null;
    // Only runs on or before this one can change how it stood that day: an
    // unbuilt later run, or an index entry that never gets built, must not
    // silence it.
    final waiting = pendingIds.any((id) {
      final d = _inputs[id]?.date;
      return d == null || !d.isAfter(run.date);
    });
    return pbOf(run, _inputs.values, waiting: waiting);
  }

  /// [companionPb] over plain inputs; [waiting] = some run on or before
  /// [run] has no best efforts yet.
  @visibleForTesting
  static ({String wire, int seconds})? pbOf(
    engine.BoardInput run,
    Iterable<engine.BoardInput> all, {
    required bool waiting,
  }) {
    if (!_pbKind(run) || run.mode == engine.RunMode.trail || waiting) {
      return null;
    }
    final before = [
      for (final i in all)
        if (i.runId != run.runId && i.date.isBefore(run.date) && _pbKind(i)) i,
    ];
    final then = engine.Leaderboards.fold(
      all.where((i) => !i.date.isAfter(run.date)),
    );
    for (final (d, wire) in [
      (engine.BestEffortDistance.half, 'half'),
      (engine.BestEffortDistance.k10, '10k'),
      (engine.BestEffortDistance.k5, '5k'),
    ]) {
      final mineMs = _effortMs(run, d);
      if (mineMs == null || (run.efforts[d]?.pausedMs ?? 0) >= maxPbPauseMs) {
        continue;
      }
      final prior = [for (final i in before) ?_effortMs(i, d)];
      if (prior.isEmpty || !prior.every((ms) => mineMs < ms)) continue;
      final board = then[d.key];
      if (board == null || board.length < 2 || board.rankOf(run.runId) != 1) {
        continue;
      }
      return (wire: wire, seconds: (mineMs / 1000).round());
    }
    return null;
  }

  /// [i]'s time over [d] as its board has it, so the coach's pb and the chip
  /// never disagree: an event run's 5K is the board's entry (GPS effort, the
  /// elapsed time, or the official time), started or tagged as one; every
  /// other run's is its effort.
  static int? _effortMs(engine.BoardInput i, engine.BestEffortDistance d) {
    if (d == engine.BestEffortDistance.k5 && i.isEvent) {
      final m = engine.Leaderboards.event5kS(i);
      return m == null ? null : (m * 1000).round();
    }
    return i.efforts[d]?.elapsedMs;
  }

  /// A pause this long inside the effort rules the companion pb out.
  static const int maxPbPauseMs = 15000;

  static bool _pbKind(engine.BoardInput i) => switch (i.mode) {
    engine.RunMode.cooper => false,
    // A goal run, and an event run (K1: its 5K is on the 5K board, so the
    // coach's pb and the chip agree).
    engine.RunMode.intervals =>
      i.comparisonKey != null &&
          (engine.ComparisonKey.isGoal(i.comparisonKey!) ||
              engine.ComparisonKey.isParkrun(i.comparisonKey!)),
    _ => true,
  };

  /// A10.3 chips for [runId], ranked as each board stood that day (runs up
  /// to and including it), so an old best stays a best:
  /// - PB chips first, longest distance first, at most two;
  /// - without a PB, one chip for the run's main board: the rank, or
  ///   "First … on your board" for a board's first entry.
  List<BoardChip> chipsFor(
    String runId, {
    required Units units,
    required engine.EventNames names,
  }) {
    final run = _inputs[runId];
    if (run == null) return const [];
    final then = engine.Leaderboards.fold(
      _inputs.values.where((i) => !i.date.isAfter(run.date)),
    );
    // While any best efforts are missing, the be:* boards are incomplete:
    // a new run could outrank runs that are not on them yet (#71 P1-2), and
    // this run may not be on them at all (P1-1). No be:* chip until then.
    final waiting = updating;
    final mine =
        engine.Leaderboards.membership(run).keys
            .where(
              (k) =>
                  !waiting ||
                  !k.startsWith(engine.ComparisonKey.reservedBoardPrefix),
            )
            .toList()
          ..sort((a, b) => _order(run, a).compareTo(_order(run, b)));
    bool isPb(String k) {
      final b = then[k]!;
      if (b.length < 2) return false;
      if (b.rankOf(runId) == 1) return true;
      // The 4x4's New best keeps its old meaning (#71 P3): the best of the
      // 365 days up to the run, as the verdict's bestIn365Days has it.
      if (k != engine.ComparisonKey.norwegian4x4) return false;
      final from = run.date.subtract(const Duration(days: 365));
      final year = engine.Leaderboards.fold(
        _inputs.values.where(
          (i) => !i.date.isAfter(run.date) && !i.date.isBefore(from),
        ),
      )[k];
      return year != null && year.length >= 2 && year.rankOf(runId) == 1;
    }

    final pbs = [
      for (final k in mine)
        if (isPb(k))
          BoardChip(
            boardKey: k,
            label: _pbLabel(k, then[k]!, units, names),
            pb: true,
          ),
    ];
    if (pbs.isNotEmpty) return pbs.take(2).toList();
    if (mine.isEmpty) {
      return waiting
          ? const [
              BoardChip(
                boardKey: '',
                label: BoardChip.pendingLabel,
                pb: false,
                pending: true,
              ),
            ]
          : const [];
    }
    final k = mine.first;
    final board = then[k]!;
    return [
      BoardChip(
        boardKey: k,
        label: board.length == 1
            ? 'First ${_one(k, names, units: units)} on your board'
            : '#${board.rankOf(runId)} of ${board.length} '
                  '${_many(k, names, units: units)} · ${_keep(_gap(k, board, runId, units))}',
        pb: false,
      ),
    ];
  }

  /// Whether [runId] leads any board it shares with an earlier run. Unlike
  /// the chips it does not wait for every other run to be built: a missing
  /// one can only make this true too often, never miss a best.
  bool mayBeBest(String runId) {
    final run = _inputs[runId];
    if (run == null) return false;
    final then = engine.Leaderboards.fold(
      _inputs.values.where((i) => !i.date.isAfter(run.date)),
    );
    return engine.Leaderboards.membership(run).keys
        .any((k) => then[k]!.length >= 2 && then[k]!.rankOf(runId) == 1);
  }

  /// A run's main board first: its own session or test board, the event
  /// course, then best efforts, longest first.
  static int _order(engine.BoardInput run, String key) {
    if (key == run.comparisonKey) return -1 << 40; // before any distance
    return -(engine.Leaderboards.metresOf(key) ?? 0).round();
  }

  /// Dynamic target label for a custom goal board key (`goal:d<m>` /
  /// `goal:t<s>`) in [units], e.g. `8km`, `12.3km`, `8.04km`, `800m`, `5 mi`,
  /// `45 min`, `45m 30s`. Returns null for non-goal or malformed keys.
  static String? goalTargetLabel(String key, Units units) {
    if (!engine.ComparisonKey.isGoal(key)) return null;
    final body = key.substring(engine.ComparisonKey.goalPrefix.length);
    if (body.length < 2) return null;
    final kind = body[0];
    final raw = double.tryParse(body.substring(1));
    if (raw == null || !raw.isFinite || raw <= 0) return null;
    if (kind == 'd') {
      if (units == Units.mi) {
        final miles = raw / engine.PaceFormat.metresPerMile;
        if (miles < 0.1) return '${raw.round()}m';
        return '${_trimDistance(miles)} mi';
      }
      if (raw.round() < 1000) return '${raw.round()}m';
      return '${_trimDistance(raw / 1000)}km';
    }
    if (kind == 't') {
      final secs = raw.round();
      if (secs < 60) return '${secs}s';
      final mins = secs ~/ 60;
      final rem = secs % 60;
      if (rem == 0) return '$mins min';
      return '${mins}m ${rem}s';
    }
    return null;
  }

  /// Keeps whole numbers clean (`8`), tenths clean (`12.3`), and preserves
  /// hundredths (`8.04`) when two distinct custom distances would otherwise
  /// collide at 1 decimal place.
  static String _trimDistance(double v) {
    final tenths = (v * 10).round() / 10;
    final s = (v - tenths).abs() <= 0.005
        ? tenths.toStringAsFixed(1)
        : v.toStringAsFixed(2);
    if (s.endsWith('.00')) return s.substring(0, s.length - 3);
    if (s.endsWith('.0')) return s.substring(0, s.length - 2);
    if (s.contains('.') && s.endsWith('0')) return s.substring(0, s.length - 1);
    return s;
  }

  String _one(String key, engine.EventNames names, {required Units units}) =>
      switch (key) {
        _ when key == engine.ComparisonKey.cooper => 'test',
        _ when engine.BestTimeWindow.ofKey(key) != null =>
          '${engine.BestTimeWindow.ofKey(key)!.seconds ~/ 60} min',
        _ when engine.ComparisonKey.isGoal(key) =>
          goalTargetLabel(key, units) ?? 'goal',
        _ when engine.ComparisonKey.isParkrun(key) => names.parkrun,
        _ => switch (engine.BestEffortDistance.ofKey(key)) {
          engine.BestEffortDistance.km1 => '1 km',
          engine.BestEffortDistance.mile => 'mile',
          engine.BestEffortDistance.k5 => '5K',
          engine.BestEffortDistance.k10 => '10K',
          engine.BestEffortDistance.half => 'half marathon',
          engine.BestEffortDistance.marathon => 'marathon',
          null => _names[key] ?? 'session',
        },
      };

  String _many(String key, engine.EventNames names, {required Units units}) =>
      switch (key) {
        _ when key == engine.ComparisonKey.cooper => 'tests',
        _ when engine.BestTimeWindow.ofKey(key) != null =>
          '${engine.BestTimeWindow.ofKey(key)!.seconds ~/ 60} min runs',
        _ when engine.ComparisonKey.isGoal(key) => switch (goalTargetLabel(
          key,
          units,
        )) {
          final label? => '$label runs',
          null => 'goals',
        },
        _ when engine.ComparisonKey.isParkrun(key) => names.parkrunPlural,
        _ => switch (engine.BestEffortDistance.ofKey(key)) {
          engine.BestEffortDistance.km1 => '1 km runs',
          engine.BestEffortDistance.mile => 'miles',
          engine.BestEffortDistance.k5 => '5Ks',
          engine.BestEffortDistance.k10 => '10Ks',
          engine.BestEffortDistance.half => 'half marathons',
          engine.BestEffortDistance.marathon => 'marathons',
          null => _sessionPlural(_names[key]),
        },
      };

  /// A10.3's "Norwegian 4x4s": a name ending in a digit takes an s, one
  /// ending in s stands as it is ("Yasso 800s"), anything else is "…
  /// sessions" ("8 × 400 m sessions").
  static String _sessionPlural(String? name) {
    if (name == null) return 'sessions';
    final last = name.codeUnitAt(name.length - 1);
    if (last >= 0x30 && last <= 0x39) return '${name}s';
    if (name.endsWith('s')) return name;
    return '$name sessions';
  }

  /// Keeps "21 s/km off your best" on one line: a no-break space before
  /// the unit and a word joiner after the slash.
  static String _keep(String s) =>
      s.replaceAll(' s/', '\u00A0s/\u2060').replaceAll(' s off', '\u00A0s off');

  /// The board's value as a runner reads it: a time, a pace, or the VO2
  /// estimate (which says so).
  static String value(engine.Leaderboard b, double metric, Units units) =>
      switch (b.kind) {
        engine.BoardKind.bestEffort ||
        engine.BoardKind.course ||
        engine.BoardKind.goalDistance => Fmt.clock((metric * 1000).round()),
        engine.BoardKind.distanceInTime => Fmt.distance(metric, units),
        engine.BoardKind.interval => Fmt.paceUnit(metric, units),
        engine.BoardKind.cooper => 'VO2 est. ${metric.round()}',
      };

  /// The average pace a time on a distance board works out to, "5:20/km":
  /// [metric] seconds over the board's own distance, in [units]. Null where
  /// a pace says nothing new or cannot be told: interval boards already are
  /// a pace, time-goal and Cooper boards have no fixed distance.
  static String? avgPace(engine.Leaderboard b, double metric, Units units) {
    final timeBoard =
        b.kind == engine.BoardKind.bestEffort ||
        b.kind == engine.BoardKind.course ||
        b.kind == engine.BoardKind.goalDistance;
    final m = b.metres;
    if (!timeBoard || m == null || !metric.isFinite) return null;
    // The whole seconds [value] prints, so the pace never contradicts them.
    return paceOver(((metric * 1000).round() ~/ 1000).toDouble(), m, units);
  }

  /// "5:20/km" for [seconds] over [metres], in [units]; null without both.
  static String? paceOver(double seconds, double metres, Units units) =>
      seconds <= 0 || metres <= 0 || !seconds.isFinite
      ? null
      : Fmt.paceUnit(seconds / (metres / 1000), units);

  /// A board's display title for the Boards overview and detail (LB3c / P3):
  /// standard boards stay clean ("5K", "Norwegian 4x4", "30 min"), while custom
  /// goal boards carry their dynamic target ("8km board", "45 min board").
  /// A course board reads as the event name here; the overview substitutes the
  /// course's own label (CourseLabels).
  String titleOf(String key, engine.EventNames names, {required Units units}) {
    if (engine.ComparisonKey.isGoal(key)) {
      final label = goalTargetLabel(key, units);
      return label == null ? 'Goal board' : '$label board';
    }
    return _one(key, names, units: units);
  }

  String _pbLabel(
    String key,
    engine.Leaderboard b,
    Units units,
    engine.EventNames names,
  ) => key == engine.ComparisonKey.cooper
      ? 'New best test · ${value(b, b.rankValue(b.pb!), units)}'
      : 'New best ${_one(key, names, units: units)} · ${value(b, b.rankValue(b.pb!), units)}';

  static String _gap(
    String key,
    engine.Leaderboard b,
    String runId,
    Units units,
  ) {
    final mine = b.rankValue(b.ranked.firstWhere((r) => r.runId == runId));
    final best = b.rankValue(b.pb!);
    return switch (b.kind) {
      engine.BoardKind.distanceInTime => () {
        final m = best - mine;
        return m < 10
            ? 'level with your best'
            : '${Fmt.distance(m, units)} short of your best';
      }(),
      engine.BoardKind.bestEffort ||
      engine.BoardKind.course ||
      engine.BoardKind.goalDistance => () {
        final s = (mine - best).round();
        if (s <= 0) return 'level with your best';
        return s < 60
            ? '$s s off your best'
            : '${Fmt.clock(s * 1000)} off your best';
      }(),
      engine.BoardKind.interval => () {
        final n = Fmt.deltaSecondsVsLast(mine, best, units).abs();
        return n == 0
            ? 'level with your best'
            : '$n s/${units == Units.mi ? 'mi' : 'km'} off your best';
      }(),
      engine.BoardKind.cooper => () {
        final d = ((best - mine) * 10).round() / 10;
        return d <= 0
            ? 'level with your best'
            : 'VO2 est. ${d.toStringAsFixed(1)} below your best';
      }(),
    };
  }
}
