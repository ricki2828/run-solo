/// Follow a route: choose one on Start (Free, Trail and Goal runs). A sheet
/// with the routes kept on the phone, "Import a GPX or TCX file" and "Run a
/// past route again". Imported files are read on the phone and only the
/// simplified route is kept; nothing is sent anywhere.
library;

import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIcons;

import '../app/format.dart';
import '../app/services.dart';
import '../platform/gateway.dart' show Units;
import '../platform/transfer_gateway.dart' show RouteFileTooBig;
import '../state/history_store.dart';
import '../state/route_library.dart';
import '../theme/ledger_tokens.dart';
import '../theme/supreme.dart';
import '../theme/theme.dart';
import '../widgets/chrome.dart';
import '../widgets/route_preview.dart';
import 'watch_sheet.dart';

/// Said once under the route on Start and in the sheet: the turn cues are the
/// route's shape, not map data.
const String kTurnHintsLine =
    'Turn hints come from the route shape, not trail data.';

/// "6.20 km · 180 m climb · from a file".
String routeSubtitle(engine.SavedRoute r, Units units) {
  final parts = <String>[
    Fmt.distance(r.distanceM, units),
    if (r.climbM != null) '${Fmt.elevation(r.climbM, units)} climb',
    switch (r.source) {
      engine.RouteSource.run => 'from a past run',
      engine.RouteSource.gpx => 'GPX file',
      engine.RouteSource.tcx => 'TCX file',
    },
  ];
  return parts.join(' · ');
}

/// Resolves the chosen route, or null when the sheet was closed.
Future<engine.SavedRoute?> showFollowRouteSheet(
  BuildContext context, {
  String? selectedId,
}) {
  final t = Theme.of(context).extension<RunSoloTokens>()!;
  return showModalBottomSheet<engine.SavedRoute>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: t.bgBase,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.sheet)),
    ),
    builder: (_) => FollowRouteSheet(selectedId: selectedId),
  );
}

class FollowRouteSheet extends StatefulWidget {
  const FollowRouteSheet({super.key, this.selectedId});
  final String? selectedId;

  @override
  State<FollowRouteSheet> createState() => _FollowRouteSheetState();
}

class _FollowRouteSheetState extends State<FollowRouteSheet> {
  bool _busy = false;
  bool _pastRuns = false;
  String? _error;
  List<RunSummary>? _runs;

  Future<void> _import() async {
    final services = AppServices.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final picked = await services.transfer.pickRouteFile();
      if (picked == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      final route = await services.routes.importText(
        picked.text,
        fallbackName: _nameOf(picked.name),
      );
      if (mounted) Navigator.of(context).pop(route);
    } on engine.ImportFormatException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _importMessage(e);
        });
      }
    } on RouteFileTooBig catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    } on RouteLibraryFull catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Could not read that file. Pick a GPX or TCX route.';
        });
      }
    }
  }

  /// "Hill loop.gpx" -> "Hill loop".
  static String _nameOf(String file) {
    final dot = file.lastIndexOf('.');
    final base = dot > 0 ? file.substring(0, dot) : file;
    return base.trim().isEmpty ? 'Imported route' : base.trim();
  }

  static String _importMessage(engine.ImportFormatException e) {
    final m = e.message;
    if (m.contains('shorter')) {
      return 'That route is under 200 m. Pick a longer one.';
    }
    if (m.contains('longer')) {
      return 'That route is over 300 km. Pick a shorter one.';
    }
    return 'That is not a route Run Supreme can follow. Pick a GPX or TCX '
        'file with a route or a track in it.';
  }

  Future<void> _showPastRuns() async {
    final services = AppServices.of(context);
    setState(() {
      _pastRuns = true;
      _error = null;
    });
    final all = await services.history.list();
    if (!mounted) return;
    setState(() {
      // Outdoor runs with a fix and a route worth following, newest first.
      _runs = [
        for (final r in all)
          if (!r.missing && r.startPoint != null && r.distanceM >= 200) r,
      ].take(30).toList();
    });
  }

  Future<void> _useRun(RunSummary r) async {
    final services = AppServices.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final detail = await services.history.load(r.id);
      if (detail == null) throw StateError('run gone');
      final name =
          r.customTitle ??
          (r.place != null ? '${r.place} run' : runIdentityTitle(r));
      // A run that followed a route keeps the planned line: run that, not
      // the (wobblier) line it actually ran.
      final followed = detail.run.route;
      final route = followed != null
          ? await services.routes.addFromFollowed(followed)
          : await services.routes.addFromRun(detail.run, name: name);
      if (mounted) Navigator.of(context).pop(route);
    } on RouteLibraryFull catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'That run has no route to follow.';
        });
      }
    }
  }

  Future<void> _delete(engine.SavedRoute r) async {
    final services = AppServices.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete "${r.name}"?'),
        content: const Text('The route leaves this phone. Your runs stay.'),
        actions: [
          TextButton(
            style: dialogButton(),
            key: const ValueKey('route-delete-cancel'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('KEEP'),
          ),
          TextButton(
            style: dialogButton(DialogAction.destructive),
            key: const ValueKey('route-delete-confirm'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('DELETE'),
          ),
        ],
      ),
    );
    if (ok == true) await services.routes.remove(r.id);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final services = AppServices.of(context);
    final units = services.settings.settings.units;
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
            RunSheetHeader(
              title: _pastRuns ? 'RUN A PAST ROUTE' : 'FOLLOW A ROUTE',
            ),
            const SizedBox(height: Space.x8),
            Text(
              'Route files stay on your phone. Run Supreme shows how far is '
              'left and tells you when you leave the route.',
              key: const ValueKey('follow-privacy'),
              style: RunSoloType.body15.copyWith(color: t.inkSecondary),
            ),
            const SizedBox(height: Space.x16),
            if (_pastRuns)
              ..._pastRunsBody(t, units)
            else
              ..._libraryBody(t, units, services),
            if (_error != null) ...[
              const SizedBox(height: Space.x12),
              Text(
                _error!,
                key: const ValueKey('follow-error'),
                style: RunSoloType.body15.copyWith(color: t.semWarn),
              ),
            ],
            const SizedBox(height: Space.x16),
            Text(
              kTurnHintsLine,
              key: const ValueKey('follow-turn-hints'),
              style: RunSoloType.label13.copyWith(color: t.inkSecondary),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _libraryBody(
    RunSoloTokens t,
    Units units,
    AppServices services,
  ) {
    return [
      _SheetButton(
        key: const ValueKey('follow-import'),
        label: 'Import a GPX or TCX file',
        onTap: _busy ? null : _import,
      ),
      const SizedBox(height: Space.x8),
      _SheetButton(
        key: const ValueKey('follow-past-run'),
        label: 'Run a past route again',
        onTap: _busy ? null : _showPastRuns,
      ),
      const SizedBox(height: Space.x16),
      ListenableBuilder(
        listenable: services.routes,
        builder: (context, _) {
          final routes = services.routes.routes;
          if (routes.isEmpty) {
            return Text(
              'No saved routes. Import a GPX or TCX file, or run a past route again to save one.',
              key: const ValueKey('follow-empty'),
              style: RunSoloType.body15.copyWith(color: t.inkMuted),
            );
          }
          return Column(
            key: const ValueKey('follow-list'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'SAVED ROUTES',
                style: RunSoloType.micro11.copyWith(color: t.inkSecondary),
              ),
              for (final r in routes)
                _RouteTile(
                  route: r,
                  subtitle: routeSubtitle(r, units),
                  selected: r.id == widget.selectedId,
                  onTap: () => Navigator.of(context).pop(r),
                  onDelete: () => _delete(r),
                ),
            ],
          );
        },
      ),
    ];
  }

  List<Widget> _pastRunsBody(RunSoloTokens t, Units units) {
    final runs = _runs;
    return [
      if (runs == null)
        Text(
          'Looking through your runs…',
          style: RunSoloType.body15.copyWith(color: t.inkMuted),
        )
      else if (runs.isEmpty)
        Text(
          'No outdoor runs with a route yet.',
          key: const ValueKey('follow-no-runs'),
          style: RunSoloType.body15.copyWith(color: t.inkMuted),
        )
      else
        for (final r in runs)
          InkWell(
            key: ValueKey('past-run-${r.id}'),
            onTap: _busy ? null : () => _useRun(r),
            child: Container(
              constraints: const BoxConstraints(minHeight: 56),
              padding: const EdgeInsets.symmetric(vertical: Space.x8),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: t.lineHair)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    runIdentityTitle(r),
                    style: RunSoloType.body17.copyWith(color: t.inkPrimary),
                  ),
                  Text(
                    '${runWhereWhen(r)} · ${Fmt.distance(r.distanceM, units)}',
                    style: RunSoloType.label13.copyWith(color: t.inkSecondary),
                  ),
                ],
              ),
            ),
          ),
      const SizedBox(height: Space.x12),
      _SheetButton(
        key: const ValueKey('follow-back'),
        label: 'Back to routes',
        onTap: _busy ? null : () => setState(() => _pastRuns = false),
      ),
    ];
  }
}

class _RouteTile extends StatelessWidget {
  const _RouteTile({
    required this.route,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    required this.onDelete,
  });
  final engine.SavedRoute route;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: t.lineHair)),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              key: ValueKey('route-${route.id}'),
              onTap: onTap,
              child: Container(
                constraints: const BoxConstraints(minHeight: 56),
                padding: const EdgeInsets.symmetric(vertical: Space.x8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      selected ? '${route.name} · chosen' : route.name,
                      style: RunSoloType.body17.copyWith(color: t.inkPrimary),
                    ),
                    Text(
                      subtitle,
                      style: RunSoloType.label13.copyWith(
                        color: t.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            key: ValueKey('route-watch-${route.id}'),
            tooltip: 'Send to watch',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () => showWatchRouteSheet(context, route: route),
            icon: LaneIcon(LaneIcons.watch, color: t.inkSecondary),
          ),
          IconButton(
            key: ValueKey('route-delete-${route.id}'),
            tooltip: 'Delete route',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: onDelete,
            icon: LaneIcon(LaneIcons.delete, color: t.inkSecondary),
          ),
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

/// Start's route tile under the run type. Three looks:
///  * routes saved, none picked: a card that says "Repeat a route" and how
///    many there are (a cyan-free accent edge on Trail, where it matters);
///  * a route picked: its map, name, distance and climb, with Change and a
///    clear button;
///  * nothing saved yet: the old quiet row, which still opens the import.
class FollowRouteRow extends StatelessWidget {
  const FollowRouteRow({
    super.key,
    required this.route,
    required this.units,
    required this.onChoose,
    required this.onClear,
    this.savedCount = 0,
    this.accent,
  });
  final engine.SavedRoute? route;
  final Units units;
  final VoidCallback onChoose;
  final VoidCallback onClear;

  /// How many routes are on the phone, for the hint on the empty tile.
  final int savedCount;

  /// Trail's colour: outlines the empty tile so it is hard to miss.
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final r = route;
    if (r != null) return _picked(context, t, r);
    if (savedCount > 0) return _offer(context, t);
    return _quiet(t);
  }

  Widget _quiet(RunSoloTokens t) => InkWell(
    key: const ValueKey('follow-route-row'),
    onTap: onChoose,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Follow a route',
              style: RunSoloType.body17.copyWith(color: t.inkPrimary),
            ),
          ),
          Text(
            'Choose ›',
            style: RunSoloType.body15.copyWith(color: t.inkPrimary),
          ),
        ],
      ),
    ),
  );

  Widget _offer(BuildContext context, RunSoloTokens t) {
    final edge = accent ?? t.inkSecondary;
    return Material(
      color: t.bgRaised,
      shape: RoundedRectangleBorder(
        borderRadius: SupremeTheme.card(context, Radii.card),
        side: SupremeTheme.maybeOf(context) != null
            ? const BorderSide(color: SupremePalette.line200)
            : onLedger(t)
            ? BorderSide.none
            : BorderSide(color: edge, width: accent == null ? 1 : 2),
      ),
      child: InkWell(
        key: const ValueKey('follow-route-row'),
        customBorder: RoundedRectangleBorder(
          borderRadius: SupremeTheme.card(context, Radii.card),
        ),
        onTap: onChoose,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 72),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.x16,
              vertical: Space.x12,
            ),
            child: Row(
              children: [
                LaneIcon(
                  LaneIcons.route,
                  size: 28,
                  color: accent ?? t.inkPrimary,
                ),
                const SizedBox(width: Space.x12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Repeat a route',
                        key: const ValueKey('follow-route-title'),
                        style: RunSoloType.heading19.copyWith(
                          color: t.inkPrimary,
                        ),
                      ),
                      Text(
                        savedCount == 1
                            ? 'Pick your saved route'
                            : 'Pick one of your $savedCount routes',
                        key: const ValueKey('follow-route-hint'),
                        style: RunSoloType.label13.copyWith(
                          color: t.inkSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  'Choose ›',
                  style: RunSoloType.body15.copyWith(color: t.inkPrimary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _picked(BuildContext context, RunSoloTokens t, engine.SavedRoute r) {
    return Container(
      decoration: BoxDecoration(
        color: t.bgRaised,
        borderRadius: SupremeTheme.card(context, Radii.card),
        border:
            SupremeTheme.cardBorder(context) ??
            (onLedger(t) ? null : Border.all(color: t.lineHair)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const ValueKey('follow-route-row'),
            onTap: onChoose,
            child: RoutePreview(
              key: const ValueKey('follow-route-preview'),
              route: r,
              ground: t.bgSunken,
              line: t.inkPrimary,
              start: t.semImproving,
              radius: 0,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              Space.x16,
              Space.x8,
              Space.x4,
              Space.x4,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        r.name,
                        key: const ValueKey('follow-route-name'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RunSoloType.heading19.copyWith(
                          color: t.inkPrimary,
                        ),
                      ),
                      Text(
                        routeSubtitle(r, units),
                        key: const ValueKey('follow-route-sub'),
                        style: RunSoloType.label13.copyWith(
                          color: t.inkSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  key: const ValueKey('follow-route-change'),
                  onPressed: onChoose,
                  style: TextButton.styleFrom(
                    foregroundColor: t.inkPrimary,
                    minimumSize: const Size(48, 48),
                  ),
                  child: const Text('Change'),
                ),
                IconButton(
                  key: const ValueKey('follow-route-clear'),
                  tooltip: 'Stop following this route',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: onClear,
                  icon: LaneIcon(LaneIcons.close, color: t.inkSecondary),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              Space.x16,
              0,
              Space.x16,
              Space.x12,
            ),
            child: Text(
              kTurnHintsLine,
              key: const ValueKey('follow-route-hints'),
              style: RunSoloType.label13.copyWith(color: t.inkSecondary),
            ),
          ),
        ],
      ),
    );
  }
}
