import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../../theme/lanes.dart';
import '../../theme/ledger_tokens.dart';
import '../../theme/pack_look.dart';
import '../../theme/supreme.dart';
import '../../theme/theme.dart';

/// A flat lane-colour tile: the lane's name, a big number, a caption. [value]
/// null shows the lane as not set yet (a dash), still in its colour so week
/// one is not grey. Ink is picked for contrast on the fill.
class LaneBlock extends StatelessWidget {
  const LaneBlock({
    super.key,
    required this.lane,
    required this.value,
    required this.caption,
    this.onTap,
    this.change,
  });

  final engine.IdentityLane lane;
  final String? value;
  final String caption;
  final VoidCallback? onTap;

  /// Percentile points moved against a month ago; null or 0 shows nothing.
  final int? change;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final fill = t.laneFill(lane);
    return Semantics(
      button: onTap != null,
      label:
          '${lane.name}, ${value ?? 'not set yet'}'
          '${change == null || change == 0
              ? ''
              : change! > 0
              ? ', up $change'
              : ', down ${-change!}'}. $caption',
      excludeSemantics: true,
      child: Material(
        color: t.bgRaised,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SupremeShapes.rMd),
          side: BorderSide(color: SupremeTheme.edge(context, t.lineHair)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(height: 4, color: fill),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: fill,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            lane.name.toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: RunSoloType.kicker.copyWith(
                              fontSize: 11,
                              color: t.inkSecondary,
                            ),
                          ),
                        ),
                        if (change != null && change != 0)
                          DecoratedBox(
                            key: ValueKey('lane-change-${lane.name}'),
                            decoration: BoxDecoration(
                              color: t.bgSunken,
                              borderRadius: BorderRadius.circular(
                                SupremeShapes.rPill,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: Space.x8,
                                vertical: 2,
                              ),
                              child: Text(
                                change! > 0 ? '+$change' : '$change',
                                maxLines: 1,
                                style: RunSoloType.label13.copyWith(
                                  fontSize: 11,
                                  color: change! > 0
                                      ? t.semImproving
                                      : t.semSlower,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: Space.x4),
                    if (value != null)
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              value!,
                              maxLines: 1,
                              softWrap: false,
                              style: RunSoloType.display44.copyWith(
                                fontSize: 38,
                                color: t.inkPrimary,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'pct',
                              style: RunSoloType.micro11.copyWith(
                                color: t.inkMuted,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      const SizedBox(height: Space.x12),
                    const SizedBox(height: Space.x4),
                    Text(
                      value == null && onTap != null ? '$caption ›' : caption,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: RunSoloType.label13.copyWith(
                        color: value == null ? t.inkPrimary : t.inkSecondary,
                        fontSize: 12,
                        height: 1.25,
                        fontWeight: value == null
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The four scores as a calm 2x2 grid (Option A Progress redesign) so every
/// label, percentile, delta and caption breathes at 360 wide and 1.3x text.
class LaneBlockRow extends StatelessWidget {
  const LaneBlockRow({super.key, required this.blocks});

  final List<LaneBlock> blocks;

  Widget _pair(List<LaneBlock> pair) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < pair.length; i++) ...[
          if (i > 0) const SizedBox(width: Space.x12),
          Expanded(child: pair[i]),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (blocks.length <= 2) return _pair(blocks);
    return Column(
      children: [
        _pair(blocks.sublist(0, 2)),
        const SizedBox(height: Space.x12),
        _pair(blocks.sublist(2)),
      ],
    );
  }
}

/// A block on the light page washed in a lane colour, with that colour as a
/// 4 dp accent down the left edge. For anything that belongs to a lane but
/// should stay calm: next session, a coach card, a result card.
class LaneTintCard extends StatelessWidget {
  const LaneTintCard({
    super.key,
    required this.lane,
    required this.child,
    this.padding = const EdgeInsets.all(Space.x16),
  });

  final engine.IdentityLane lane;
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final fill = t.laneFill(lane);
    // Ledger: a plain card; the lane colour stays on the data.
    final ledger = onLedger(t);
    return Container(
      width: double.infinity,
      // Foreground: the child clip would otherwise paint over the stroke.
      foregroundDecoration: BoxDecoration(
        border: SupremeTheme.cardBorder(context),
        borderRadius: BorderRadius.circular(
          ledger ? Ledger.radiusCard : Radii.sheet,
        ),
      ),
      decoration: BoxDecoration(
        color: ledger
            ? t.bgRaised
            : Color.alphaBlend(
                fill.withValues(alpha: PackLook.laneTint),
                t.bgRaised,
              ),
        borderRadius: BorderRadius.circular(
          ledger ? Ledger.radiusCard : Radii.sheet,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      // A Stack, not IntrinsicHeight: a card can hold a LayoutBuilder (the
      // recent-bars chart), which cannot report intrinsic dimensions.
      child: Stack(
        children: [
          if (!ledger)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 6,
              child: ColoredBox(color: fill),
            ),
          Padding(
            padding: EdgeInsets.only(left: ledger ? 0 : 6),
            child: Padding(padding: padding, child: child),
          ),
        ],
      ),
    );
  }
}
