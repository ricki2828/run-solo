import 'package:flutter/material.dart';

import '../state/progress_snapshot.dart';
import '../state/quests/quest_build.dart';
import '../theme/supreme.dart';
import '../widgets/chrome.dart';
import 'score_analysis.dart';

export 'score_analysis.dart' show ProgressTab;

/// Progress (Option A two-surface redesign): top OVERVIEW | BOARDS switcher.
/// Overview pairs Age-Band Standing, Cobalt Streak & Teal Last Week compact
/// tiles (tap-to-sheet for full charts), 2x2 Four Scores, Quests, Recent
/// Boards peek, VO2/Paces/Race Times and How You Compare. Boards lists all
/// earned boards (incl. Trails) ordered by last done.
class ProgressScreen extends StatelessWidget {
  const ProgressScreen({
    super.key,
    this.snapshot,
    this.questBoard,
    this.initialTab = ProgressTab.overview,
  });

  /// Goldens and tests pass a fixture; production builds one from history.
  final ProgressSnapshot? snapshot;

  /// Goldens pass a fixed QUESTS board.
  final QuestBoard? questBoard;

  /// Which top surface opens first; defaults to [ProgressTab.overview].
  final ProgressTab initialTab;

  @override
  Widget build(BuildContext context) => SupremeSurface(
    child: Scaffold(
      appBar: const RunAppBar(title: 'PROGRESS'),
      body: SafeArea(
        child: ScoreAnalysis(
          snapshot: snapshot,
          questBoard: questBoard,
          initialTab: initialTab,
        ),
      ),
    ),
  );
}
