import 'package:flutter/material.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIcons;

import '../../theme/hero_colour.dart';
import '../../theme/ledger_tokens.dart';
import '../../theme/supreme.dart';
import '../../theme/theme.dart';

/// The hero that opens a result screen: Ledger's one pastel card. [builder]
/// gets the ink; text on the pastel uses the two hero inks and nothing else.
class ResultHeadBlock extends StatelessWidget {
  const ResultHeadBlock({
    super.key,
    required this.builder,
    this.padding = const EdgeInsets.all(Ledger.cardPad),
    this.onClose,
    this.fill = Ledger.hero,
    this.ink = Ledger.heroInk,
    this.ghost,
  });

  /// The field. Ledger's pastel by default; a result in colour passes teal
  /// (done) or cobalt (effort still ahead) with white [ink].
  final Color fill;

  /// What [builder] receives, and the close button's colour.
  final Color ink;

  /// A short numeral or word ghosted behind the corner of the card: decoration
  /// only, out of semantics, and it does not grow with the text size.
  final String? ghost;

  final Widget Function(BuildContext context, Color ink) builder;
  final EdgeInsetsGeometry padding;

  /// Shows a close button inside the card, top right.
  final VoidCallback? onClose;

  /// The close button's tap target.
  static const double closeSize = 56;

  @override
  Widget build(BuildContext context) => Material(
    key: const ValueKey('result-hero'),
    color: fill,
    clipBehavior: ghost == null ? Clip.none : Clip.antiAlias,
    shape: SupremeTheme.heroShape(context, Ledger.radiusHero),
    child: Stack(
      children: [
        if (ghost case final ghost?)
          Positioned(
            right: -Space.x16,
            bottom: -Space.x32,
            child: ExcludeSemantics(
              child: Text(
                ghost,
                key: const ValueKey('result-ghost'),
                softWrap: false,
                textScaler: TextScaler.noScaling,
                style: RunSoloType.display96.copyWith(
                  fontSize: 220,
                  color: HeroColour.ghost,
                ),
              ),
            ),
          ),
        Container(
          width: double.infinity,
          padding: padding,
          child: builder(context, ink),
        ),
        if (onClose != null)
          Positioned(
            top: 0,
            right: 0,
            child: IconButton(
              onPressed: onClose,
              icon: const LaneIcon(LaneIcons.close),
              color: ink,
              tooltip: 'Close',
              iconSize: 24,
              constraints: const BoxConstraints(
                minWidth: closeSize,
                minHeight: closeSize,
              ),
            ),
          ),
      ],
    ),
  );
}

/// The hero's first line. With a close button it keeps clear of it: inset on
/// the right, and tall enough that what follows starts below the tap target.
class ResultRunLine extends StatelessWidget {
  const ResultRunLine({super.key, required this.close, required this.child});
  final bool close;
  final Widget child;

  @override
  Widget build(BuildContext context) => close
      ? Container(
          constraints: const BoxConstraints(
            minHeight: ResultHeadBlock.closeSize - Ledger.cardPad,
          ),
          padding: const EdgeInsets.only(
            right: ResultHeadBlock.closeSize - Ledger.cardPad + 2,
          ),
          child: child,
        )
      : child;
}
