import 'package:flutter/material.dart';

import '../../theme/ledger_tokens.dart';

/// The hero that opens a result screen: Ledger's one pastel card. [builder]
/// gets the ink; text on the pastel uses the two hero inks and nothing else.
class ResultHeadBlock extends StatelessWidget {
  const ResultHeadBlock({
    super.key,
    required this.builder,
    this.padding = const EdgeInsets.all(Ledger.cardPad),
  });

  final Widget Function(BuildContext context, Color ink) builder;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Material(
    key: const ValueKey('result-hero'),
    color: Ledger.hero,
    borderRadius: BorderRadius.circular(Ledger.radiusHero),
    child: Container(
      width: double.infinity,
      padding: padding,
      child: builder(context, Ledger.heroInk),
    ),
  );
}
