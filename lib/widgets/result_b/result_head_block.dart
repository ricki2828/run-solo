import 'package:flutter/material.dart';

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

  /// Room the run line leaves on the right so it clears the close button.
  static const double closeInset = 40;

  @override
  Widget build(BuildContext context) => Material(
    key: const ValueKey('result-hero'),
    color: Ledger.hero,
    borderRadius: BorderRadius.circular(Ledger.radiusHero),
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
              constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
            ),
          ),
      ],
    ),
  );
}
