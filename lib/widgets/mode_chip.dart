import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:run_engine/run_engine.dart' as engine;
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIcons;

import '../platform/gateway.dart';
import '../theme/ledger_tokens.dart';
import '../theme/supreme.dart';
import '../theme/theme.dart';
import 'structure_glyph.dart';

/// A tile's [base] height at the text setting: it grows with the text, or a
/// 13 sp subtitle runs out of tile.
double tileHeight(BuildContext context, double base) =>
    base * _textGrowth(context);

double _textGrowth(BuildContext context) =>
    math.max(1.0, MediaQuery.textScalerOf(context).scale(14) / 14);

/// The run types at Start and Home, in the founder's order (26-Sep, plan
/// §G): FREE · TRAIL · LAPS · GOAL · INTERVALS, then TESTS as a run type alongside
/// them (founder 28-Sep: tests are their own run type, not an eyebrow at
/// the bottom). INTERVALS shows the last-used session and its glyph (A8);
/// GOAL shows the picked goal. Four across only from [rowMinWidth];
/// narrower it wraps into rows of two, so no chip text drops below 13 sp
/// (founder readability rule).
class ModeChipRow extends StatelessWidget {
  const ModeChipRow({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.session,
    this.goal = false,
    this.goalLabel = 'Distance or time',
    this.onGoal,
    this.onTests,
    this.testsSelected = false,
    this.testsLabel = '12-minute test · Bronco',
    this.auroraList = false,
    this.compactTiles = false,
  });
  final RecordMode selected;
  final ValueChanged<RecordMode> onSelect;

  /// The last-used Intervals session (name + glyph on the chip).
  final engine.SessionSpec session;

  /// GOAL is the picked chip (then no mode chip is).
  final bool goal;

  /// The picked goal, under the GOAL title.
  final String goalLabel;

  /// Picks GOAL; null hides its chip.
  final VoidCallback? onGoal;

  /// Picks TESTS; null hides its chip.
  final VoidCallback? onTests;

  /// TESTS is the picked chip (Start, when a test mode is showing).
  final bool testsSelected;

  /// The picked test, under the TESTS title.
  final String testsLabel;
  final bool auroraList;

  /// Smaller Home grid tiles; Start keeps its regular size.
  final bool compactTiles;

  /// Below this width choices wrap two per row, including TESTS on its own.
  static const double rowMinWidth = 480;

  static const List<RecordMode> offered = [
    RecordMode.free,
    RecordMode.trail,
    RecordMode.treadmill,
    RecordMode.laps,
    RecordMode.intervals,
  ];

  Widget _mode(RunSoloTokens t, RecordMode m) => ModeChip(
    title: switch (m) {
      RecordMode.intervals => 'INTERVALS',
      RecordMode.laps => 'LAPS',
      RecordMode.free => 'FREE',
      RecordMode.trail => 'TRAIL',
      RecordMode.treadmill => 'TREADMILL',
      RecordMode.cooper => 'TEST',
    },
    subtitle: switch (m) {
      RecordMode.intervals => session.name,
      RecordMode.laps => 'LAP by hand',
      RecordMode.free => 'Just run',
      RecordMode.trail => 'Hills, dirt, climbs',
      RecordMode.treadmill => 'Time and heart rate',
      RecordMode.cooper => '12 minutes',
    },
    selected: !goal && selected == m,
    compact: auroraList || compactTiles,
    typeColor: switch (m) {
      RecordMode.free || RecordMode.treadmill => t.typeFree,
      RecordMode.trail => t.typeTrail,
      RecordMode.laps => t.typeLaps,
      RecordMode.intervals => t.typeIntervals,
      RecordMode.cooper => t.typeTests,
    },
    glyph: m == RecordMode.intervals && session.steps.isNotEmpty
        ? session
        : null,
    onTap: () => onSelect(m),
  );

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final chips = <Widget>[
      _mode(t, RecordMode.free),
      _mode(t, RecordMode.trail),
      _mode(t, RecordMode.treadmill),
      _mode(t, RecordMode.laps),
      if (onGoal != null)
        ModeChip(
          key: const ValueKey('goal-chip'),
          title: 'GOAL',
          compact: auroraList || compactTiles,
          typeColor: t.typeGoal,
          subtitle: goalLabel,
          selected: goal,
          onTap: onGoal!,
        ),
      _mode(t, RecordMode.intervals),
      if (onTests != null)
        ModeChip(
          key: const ValueKey('tests-chip'),
          title: 'TESTS',
          compact: auroraList || compactTiles,
          typeColor: t.typeTests,
          subtitle: testsLabel,
          selected: testsSelected,
          onTap: onTests!,
        ),
    ];
    if (auroraList) {
      // Start's grid: two compact tiles per row, so all six fit above START.
      return Column(
        children: [
          for (var i = 0; i < chips.length; i += 2) ...[
            if (i > 0) const SizedBox(height: Space.x8),
            Row(
              children: [
                Expanded(child: chips[i]),
                const SizedBox(width: Space.x8),
                Expanded(
                  child: i + 1 < chips.length
                      ? chips[i + 1]
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ],
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, c) {
        Widget row(List<Widget> items) => Row(
          children: [
            for (final (i, w) in items.indexed) ...[
              if (i > 0) const SizedBox(width: Space.x8),
              Expanded(child: w),
            ],
          ],
        );
        if (c.maxWidth >= rowMinWidth || chips.length < 4) return row(chips);
        return Column(
          children: [
            for (var start = 0; start < chips.length; start += 2) ...[
              if (start > 0) const SizedBox(height: Space.x8),
              row(chips.sublist(start, (start + 2).clamp(0, chips.length))),
            ],
          ],
        );
      },
    );
  }
}

/// 96 dp mode chip; neutral selected border, labelled colour and check.
class ModeChip extends StatelessWidget {
  const ModeChip({
    super.key,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.glyph,
    this.typeColor,
    this.compact = false,
  });

  /// Structure glyph under the subtitle (the INTERVALS chip, A8).
  final engine.SessionSpec? glyph;
  final String title;
  final String subtitle;
  final Color? typeColor;
  final bool compact;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final stroke = SupremeTheme.edgeWidth(context, picked: selected);
    // A compact tile at larger text: two subtitle lines, not an ellipsis.
    final wraps = compact && _textGrowth(context) > 1;
    return Semantics(
      button: true,
      selected: selected,
      label: '$title, $subtitle',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: MotionDurations.quick,
          curve: MotionCurves.standard,
          // Grows with the text setting, or a 13 sp subtitle runs out of tile.
          // Larger text: a compact tile lets its subtitle wrap to a second
          // line, and has the room for it.
          height: tileHeight(context, compact ? 76 : 96) + (wraps ? 20 : 0),
          padding: EdgeInsets.all(Space.x12 + 2 - stroke),
          decoration: BoxDecoration(
            color: t.bgRaised,
            borderRadius: SupremeTheme.card(context, Radii.card),
            // The picked tile is outlined in ink; the others carry the
            // system's hairline (nothing on a plain Ledger page).
            border: Border.all(
              color: selected
                  ? t.inkPrimary
                  : SupremeTheme.edge(
                      context,
                      onLedger(t) ? Colors.transparent : t.lineHair,
                    ),
              width: stroke,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                children: [
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        title,
                        softWrap: false,
                        style: RunSoloType.title28.copyWith(
                          fontSize: compact ? 23 : 28,
                          color: typeColor ?? t.inkPrimary,
                        ),
                      ),
                    ),
                  ),
                  if (selected) ...[
                    const SizedBox(width: Space.x4),
                    LaneIcon(
                      LaneIcons.check,
                      size: 18,
                      color: typeColor ?? t.inkPrimary,
                    ),
                  ],
                ],
              ),
              const SizedBox(height: Space.x4),
              // 13 sp at any width (founder rule): a long session name
              // ellipsises, it never shrinks.
              Text(
                subtitle,
                maxLines: (compact && !wraps) || (glyph != null && !compact)
                    ? 1
                    : 2,
                overflow: TextOverflow.ellipsis,
                style: RunSoloType.label13.copyWith(
                  color: t.inkSecondary,
                  height: 1.2,
                ),
              ),
              if (glyph != null && !compact) ...[
                const SizedBox(height: Space.x4),
                StructureGlyph(spec: glyph!, height: 12),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
