import 'package:flutter/material.dart';

import '../theme/ledger_tokens.dart';
import '../theme/theme.dart';
import 'chrome.dart';

/// A dialog title as shown: upper case, and never broken after a hyphen (a
/// word joiner; the display face has no non-breaking hyphen glyph).
String ledgerDialogTitle(String title) =>
    title.toUpperCase().replaceAll('-', '-⁠');

/// The Ledger dialog: a display-face title, the caller's body and filled
/// buttons. Title and button words show in upper case; screen readers get
/// them as written. It carries the Ledger theme itself, so any screen can
/// open it.
class LedgerDialog extends StatelessWidget {
  const LedgerDialog({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
  });
  final String title;
  final Widget content;

  /// Usually [LedgerDialogButton]s.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Theme(
    data: ledgerTheme(Theme.of(context)),
    child: Builder(
      builder: (context) {
        final t = Theme.of(context).extension<RunSoloTokens>()!;
        return AlertDialog(
          backgroundColor: t.bgRaised,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Radii.sheet),
          ),
          title: Text(
            ledgerDialogTitle(title),
            semanticsLabel: title,
            style: RunSoloType.title28.copyWith(color: t.inkPrimary),
          ),
          // A long body on a short phone scrolls; it must never be clipped.
          scrollable: true,
          content: content,
          // Long labels stack: keep the filled steps apart.
          actionsOverflowButtonSpacing: Space.x8,
          actions: actions,
        );
      },
    ),
  );
}

/// A filled dialog button. [destructive] takes the danger colour.
class LedgerDialogButton extends StatelessWidget {
  const LedgerDialogButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.destructive = false,
  });
  final String label;
  final VoidCallback? onPressed;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return TextButton(
      style: ledgerDialogButton(
        t,
        foreground: destructive ? t.semDanger : null,
      ),
      onPressed: onPressed,
      child: Text(label.toUpperCase(), semanticsLabel: label),
    );
  }
}
