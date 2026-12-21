import 'dart:async';

import 'package:flutter/material.dart';

import '../app/format.dart';
import '../app/routes.dart';
import '../app/services.dart';
import '../platform/gateway.dart';
import '../state/history_store.dart';
import '../theme/ledger_tokens.dart';
import '../theme/theme.dart';

/// Outcome of the recovery dialog.
enum RecoveryChoice { resume, finish, discard }

/// "Recovered your run from 10:47, resume or finish" (design brief §4.4).
/// Shown on app open when `recover()` returns an orphaned journal (plan
/// §3 B2: recovery happens on open only, never from the background).
///
/// Plan rule: offer Resume only when the journal is readable and under
/// 30 minutes old; older readable journals are finalised; an unreadable one
/// can only be discarded.
class RecoveryDialog extends StatelessWidget {
  const RecoveryDialog({
    super.key,
    required this.orphan,
    required this.now,
    this.remaining = 0,
  });
  final OrphanJournal orphan;
  final DateTime now;

  /// How many more orphans wait after this one ("1 of 2").
  final int remaining;

  static const Duration resumeWindow = Duration(minutes: 30);

  bool get canResume =>
      orphan.readable && orphan.lastLineAgeMs < resumeWindow.inMilliseconds;

  /// Checks for orphans and shows the dialog for the newest one. Returns true
  /// when the runner chose Resume and the record screen was pushed.
  static Future<bool> checkAndShow(BuildContext context) async {
    final services = AppServices.of(context);
    final orphans = await services.recorder.recover();
    // Journal ages are relative to this moment, not to when the runner answers.
    final recoveredAt = services.now();
    if (orphans.isEmpty || !context.mounted) return false;
    orphans.sort((a, b) => a.lastLineAgeMs.compareTo(b.lastLineAgeMs));
    final orphan = orphans.first;
    final choice = await showDialog<RecoveryChoice>(
      context: context,
      barrierDismissible: false,
      builder: (_) => RecoveryDialog(
        orphan: orphan,
        now: DateTime.now(),
        remaining: orphans.length - 1,
      ),
    );
    if (choice == null || !context.mounted) return false;
    switch (choice) {
      case RecoveryChoice.discard:
        // The journal's own times, before it goes: last line = end, and the
        // elapsed time before it = start.
        final end = recoveredAt.subtract(
          Duration(milliseconds: orphan.lastLineAgeMs),
        );
        final start = end.subtract(Duration(milliseconds: orphan.elapsedMs));
        await services.recorder.discardJournal(orphan.runId);
        // An unreadable journal has no times: elapsed is 0, so these are the
        // last write time (the contract clamps equal seconds).
        unawaited(
          services.runSignals?.recoveredDiscarded(orphan.runId, start, end),
        );
        return false;
      case RecoveryChoice.finish:
        await services.recorder.finalise(orphan.runId);
        if (orphan.readable) {
          unawaited(services.runSignals?.recoveredFinished(orphan.runId));
        }
        return false;
      case RecoveryChoice.resume:
        final result = await services.recorder.resumeRecovered(orphan.runId);
        if (!context.mounted) return false;
        final err = result.error;
        if (err == null || err == StartError.alreadyRunning) {
          await services.recording.attachResumed(orphan.mode);
          if (context.mounted) {
            await Navigator.of(context).pushNamed(Routes.recording);
          }
          return true;
        }
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(resumeErrorCopy(err))));
        return false;
    }
  }

  static String resumeErrorCopy(StartError e) => switch (e) {
    StartError.noSuchJournal => 'That run is gone. Nothing to resume.',
    StartError.fgsNotAllowed =>
      'Android would not restart recording. Open the app and try again.',
    StartError.noFinePermission ||
    StartError.approximateOnly ||
    StartError.locationOff => 'Precise location is needed to resume.',
    StartError.lowStorage => 'Not enough storage to resume.',
    StartError.notificationsDenied => 'Notifications are needed to resume.',
    StartError.alreadyRunning => 'A run is already recording.',
    StartError.replayUnavailable => 'Replay is not available in this build.',
    StartError.unsupportedSession =>
      'This version cannot run that session. The run is kept.',
    StartError.startFailed || StartError.resumeFailed =>
      'Could not resume right now. The run is kept; try again.',
  };

  // Presentation only: Ledger colours whoever opens it.
  @override
  Widget build(BuildContext context) => Theme(
    data: ledgerTheme(Theme.of(context)),
    child: Builder(builder: _dialog),
  );

  Widget _dialog(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final lastLine = now.subtract(Duration(milliseconds: orphan.lastLineAgeMs));
    // A journal from a newer app reports a placeholder mode: name no type.
    final mode = orphan.newer ? 'A run' : modeTitle(orphan.mode);
    final counter = remaining > 0 ? ' (1 of ${remaining + 1})' : '';
    final String body;
    if (!orphan.readable) {
      body =
          'A run from ${Fmt.hhmm(lastLine)} could not be read. '
          'Nothing of it can be saved.';
    } else if (canResume) {
      body =
          '$mode, ${Fmt.clock(orphan.elapsedMs)} recorded, last written '
          '${Fmt.hhmm(lastLine)}${orphan.endedPaused ? ', paused' : ''}. '
          'Resume it or finish it as it is.';
    } else {
      body =
          '$mode, ${Fmt.clock(orphan.elapsedMs)} recorded, last written '
          '${Fmt.hhmm(lastLine)}. Too long ago to resume; it will be saved '
          'as it is.';
    }
    Widget textButton(String label, RecoveryChoice choice) => SizedBox(
      height: 56,
      child: TextButton(
        // The receiver wins in ButtonStyle.merge: the size and display face
        // here, the shared pill for the rest.
        style: TextButton.styleFrom(
          minimumSize: const Size(96, 56),
          textStyle: RunSoloType.heading19,
        ).merge(dialogButton()),
        onPressed: () => Navigator.of(context).pop(choice),
        child: Text(label),
      ),
    );
    Widget filled(String label, RecoveryChoice choice) => SizedBox(
      height: 56,
      child: FilledButton(
        style: FilledButton.styleFrom(
          minimumSize: const Size(120, 56),
          textStyle: RunSoloType.title28.copyWith(fontSize: 23),
        ),
        onPressed: () => Navigator.of(context).pop(choice),
        child: Text(label),
      ),
    );
    return AlertDialog(
      title: Text(
        '${orphan.readable ? 'RECOVERED YOUR RUN' : 'UNREADABLE RUN'}$counter',
        style: RunSoloType.title28.copyWith(color: t.inkPrimary),
      ),
      content: Text(
        body,
        style: RunSoloType.body15.copyWith(color: t.inkSecondary),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(
        Space.x16,
        0,
        Space.x16,
        Space.x16,
      ),
      actions: [
        if (!orphan.readable)
          filled('DISCARD', RecoveryChoice.discard)
        else if (canResume) ...[
          textButton('FINISH', RecoveryChoice.finish),
          filled('RESUME', RecoveryChoice.resume),
        ] else
          filled('SAVE', RecoveryChoice.finish),
      ],
    );
  }
}
