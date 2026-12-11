import 'package:flutter/material.dart';

import '../../theme/supreme.dart';
import '../../theme/ledger_tokens.dart';

/// The hero that opens a result screen: Ledger's one pastel card. [builder]
/// gets the ink; text on the pastel uses the two hero inks and nothing else.
class ResultHeadBlock extends StatelessWidget {
  const ResultHeadBlock({
    super.key,
    required this.builder,
    this.padding = const EdgeInsets.all(Ledger.cardPad),
    this.onClose,
  });

  final Widget Function(BuildContext context, Color ink) builder;
  final EdgeInsetsGeometry padding;

  /// Shows a close button inside the card, top right.
  final VoidCallback? onClose;

  /// The close button's tap target.
  static const double closeSize = 56;

  @override
  Widget build(BuildContext context) => Material(
    key: const ValueKey('result-hero'),
    color: Ledger.hero,
    shape: SupremeTheme.heroShape(context, Ledger.radiusHero),
    child: Stack(
      children: [
        Container(
          width: double.infinity,
          padding: padding,
          child: builder(context, Ledger.heroInk),
        ),
        if (onClose != null)
          Positioned(
            top: 0,
            right: 0,
            child: IconButton(
              onPressed: onClose,
              icon: const Icon(Icons.close),
              color: Ledger.heroInk,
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
