import 'package:flutter/widgets.dart';

import '../app/routes.dart';
import '../platform/gateway.dart';

/// Whether a `runsupreme://` link may be applied now. One pure predicate:
/// a link is blocked unless the recorder is idle (recording, paused or
/// finalising all block), and while a recording, verdict or lap-fix screen is
/// anywhere in the stack (a Moment, run detail or dialog over a verdict still
/// leaves the verdict in it). [routeNames] are the stack's route names, null
/// for unnamed routes.
bool deepLinkBlocked({
  required RecorderState state,
  required Iterable<String?> routeNames,
}) {
  if (state != RecorderState.idle) return true;
  const guarded = {
    Routes.recording,
    Routes.verdict,
    Routes.verdictJustFinished,
    Routes.fixLaps,
  };
  return routeNames.any(guarded.contains);
}

/// Keeps each navigator's route stack so [deepLinkBlocked] can see all of it,
/// not only the top route. Attach to `MaterialApp.navigatorObservers`.
class RouteStackObserver extends NavigatorObserver {
  final Expando<List<Route<dynamic>>> _stacks = Expando('route stack');

  List<Route<dynamic>> _mine() {
    final n = navigator;
    if (n == null) return <Route<dynamic>>[];
    return _stacks[n] ??= <Route<dynamic>>[];
  }

  /// Route names of [nav]'s current stack, bottom first.
  List<String?> namesOf(NavigatorState nav) => [
    for (final r in _stacks[nav] ?? const <Route<dynamic>>[]) r.settings.name,
  ];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _mine().add(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _mine().remove(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _mine().remove(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final stack = _mine();
    final i = oldRoute == null ? -1 : stack.indexOf(oldRoute);
    if (newRoute == null) {
      if (i >= 0) stack.removeAt(i);
    } else if (i >= 0) {
      stack[i] = newRoute;
    } else {
      stack.add(newRoute);
    }
  }
}

/// The app's one observer (see `RunSoloApp`).
final RouteStackObserver routeStack = RouteStackObserver();
