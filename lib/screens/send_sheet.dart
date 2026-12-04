import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../app/services.dart';
import '../state/history_store.dart';
import '../state/intervals_icu.dart';
import '../state/send_runs.dart';
import '../theme/ledger_tokens.dart';
import '../theme/theme.dart';
import '../widgets/chrome.dart';
import 'watch_sheet.dart';

/// Privacy promise, one line, on every Send surface (founder 2 Oct).
const String kSendPrivacyLine =
    'Runs and sessions stay on your phone unless you choose to send them.';

/// The Send sheet on run detail: every target, what each does, and where the
/// run already went. Resolves true when something was sent (run detail then
/// refreshes its state line).
Future<bool?> showSendSheet(
  BuildContext context, {
  required String runId,
  required engine.RunSidecar sidecar,
}) {
  final ledger = ledgerTheme(Theme.of(context));
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: Ledger.bg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.sheet)),
    ),
    builder: (_) => Theme(
      data: ledger,
      child: SendSheet(runId: runId, sidecar: sidecar),
    ),
  );
}

class SendSheet extends StatefulWidget {
  const SendSheet({super.key, required this.runId, required this.sidecar});
  final String runId;
  final engine.RunSidecar sidecar;

  @override
  State<SendSheet> createState() => _SendSheetState();
}

class _SendSheetState extends State<SendSheet> {
  bool _busy = false;
  String? _error;
  bool _canInstall = false;
  ExportTarget? _installFor;

  /// This run's route as a course for a watch; null for an indoor run or
  /// before it is loaded.
  engine.SavedRoute? _watchRoute;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadWatchRoute);
  }

  Future<void> _loadWatchRoute() async {
    final services = AppServices.of(context);
    try {
      final detail = await services.history.load(widget.runId);
      if (detail == null) return;
      final r = detail.summary;
      final route = const engine.RouteImporter().fromRun(
        detail.run,
        name:
            r.customTitle ??
            (r.place != null ? '${r.place} run' : runIdentityTitle(r)),
      );
      if (mounted) setState(() => _watchRoute = route);
    } catch (_) {
      // No fixes, or too short to be a route: no watch block.
    }
  }

  Future<void> _share(ExportFormat format, {bool thenStrava = false}) async {
    final services = AppServices.of(context);
    setState(() {
      _busy = true;
      _error = null;
      _canInstall = false;
    });
    final r = await services.sender.sendManual(
      widget.runId,
      ShareFileTarget.targetId,
      format: format,
    );
    if (!mounted) return;
    if (!r.ok) {
      setState(() {
        _busy = false;
        _error = r.error;
      });
      return;
    }
    if (thenStrava) {
      final opened = await services.transfer.openUrl(
        Uri.parse(kStravaUploadUrl),
      );
      if (!mounted) return;
      if (!opened) {
        setState(() {
          _busy = false;
          _error = 'Could not open the browser';
        });
        return;
      }
    }
    Navigator.of(context).pop(true);
  }

  /// A service target: get it ready (permissions, install) from this tap,
  /// then send.
  Future<void> _sendTo(ExportTarget target) async {
    final services = AppServices.of(context);
    setState(() {
      _busy = true;
      _error = null;
      _canInstall = false;
    });
    final setup = await target.prepare();
    if (!mounted) return;
    if (!setup.isReady) {
      setState(() {
        _busy = false;
        _error = setup.message;
        _canInstall = setup.canInstall;
        _installFor = target;
      });
      return;
    }
    final r = await services.sender.sendManual(widget.runId, target.id);
    if (!mounted) return;
    if (!r.ok) {
      setState(() {
        _busy = false;
        _error = r.error;
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final services = AppServices.of(context);
    final settings = services.settings.settings;
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          Space.screenGutter,
          Space.x4,
          Space.screenGutter,
          Space.x24,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const RunSheetHeader(title: 'SEND THIS RUN'),
            const SizedBox(height: Space.x8),
            Text(
              kSendPrivacyLine,
              key: const ValueKey('send-privacy'),
              style: RunSoloType.body15.copyWith(color: t.inkSecondary),
            ),
            const SizedBox(height: Space.x16),
            for (final target in services.sender.targets.where(
              (t) => t.listed,
            )) ...[
              if (target.id == ShareFileTarget.targetId) ...[
                _Block(
                  label: target.label,
                  blurb: target.blurb,
                  state: sendStateLine(
                    target,
                    widget.sidecar.sends[target.id],
                    autoOn: target.isEnabled(settings),
                  ),
                  child: Wrap(
                    spacing: Space.x12,
                    runSpacing: Space.x8,
                    children: [
                      for (final f in ExportFormat.values)
                        _SheetButton(
                          key: ValueKey('send-${f.extension}'),
                          label: '${f.label} file',
                          onTap: _busy ? null : () => _share(f),
                        ),
                    ],
                  ),
                ),
                // Strava takes a file the runner uploads themselves.
                _Block(
                  label: 'Strava',
                  blurb: kStravaLine,
                  child: _SheetButton(
                    key: const ValueKey('send-strava'),
                    label: 'Open Strava upload page',
                    onTap: _busy
                        ? null
                        : () => _share(ExportFormat.tcx, thenStrava: true),
                  ),
                ),
              ] else if (target is IntervalsIcuTarget && !target.connected)
                _Block(
                  label: target.label,
                  blurb: 'Connect it in Settings, under Send runs to',
                  muted: true,
                )
              else
                _Block(
                  label: target.label,
                  blurb: target.blurb,
                  state: sendStateLine(
                    target,
                    widget.sidecar.sends[target.id],
                    autoOn: target.isEnabled(settings),
                  ),
                  child: _SheetButton(
                    key: ValueKey('send-${target.id}'),
                    label: 'Send to ${target.label}',
                    onTap: _busy ? null : () => _sendTo(target),
                  ),
                ),
            ],
            if (_watchRoute != null)
              _Block(
                label: 'Route to your watch',
                blurb: 'This run as a GPX course.',
                child: _SheetButton(
                  key: const ValueKey('send-watch-route'),
                  label: 'Send route to watch',
                  onTap: _busy
                      ? null
                      : () => showWatchRouteSheet(context, route: _watchRoute!),
                ),
              ),
            if (_error != null) ...[
              const SizedBox(height: Space.x12),
              Text(
                _error!,
                key: const ValueKey('send-error'),
                style: RunSoloType.body15.copyWith(color: t.semWarn),
              ),
              if (_canInstall && _installFor != null) ...[
                const SizedBox(height: Space.x8),
                _SheetButton(
                  key: const ValueKey('send-install'),
                  label: 'Open the Play Store',
                  onTap: () => _installFor!.openInstall(),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _Block extends StatelessWidget {
  const _Block({
    required this.label,
    required this.blurb,
    this.state,
    this.child,
    this.muted = false,
  });
  final String label;
  final String blurb;
  final String? state;
  final Widget? child;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: Space.x16),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: t.lineHair)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: RunSoloType.body17.copyWith(
              color: muted ? t.inkDisabled : t.inkPrimary,
            ),
          ),
          const SizedBox(height: Space.x4),
          Text(
            blurb,
            style: RunSoloType.label13.copyWith(
              color: muted ? t.inkMuted : t.inkSecondary,
            ),
          ),
          if (state != null) ...[
            const SizedBox(height: Space.x4),
            Text(
              state!,
              style: RunSoloType.label13.copyWith(color: t.inkSecondary),
            ),
          ],
          if (child != null) ...[const SizedBox(height: Space.x12), child!],
        ],
      ),
    );
  }
}

class _SheetButton extends StatelessWidget {
  const _SheetButton({super.key, required this.label, required this.onTap});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return OutlinedButton(
      onPressed: onTap,
      style:
          ledgerSecondary(t) ??
          OutlinedButton.styleFrom(
            minimumSize: const Size(0, 48),
            foregroundColor: t.inkPrimary,
            side: BorderSide(color: t.lineHair),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Radii.button),
            ),
          ),
      child: Text(label, style: RunSoloType.body15),
    );
  }
}
