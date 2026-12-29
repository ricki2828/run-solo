/// The seam between run detail and `google_maps_flutter` (plan §18.3 W9).
/// `GoogleMap` is a platform view that renders nothing under `flutter_test`,
/// so screens ask a [MapSurfaceFactory] for a widget and tests get the fake.
/// [MapSurfaceFactory.buildLive] is the follow-the-runner map for the record
/// screen's MAP view; the recorder never sees it.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../platform/gateway.dart' show RecordMode;
import '../state/live_route.dart';
import '../theme/theme.dart';
import 'retrace_tracker.dart';
import 'route_builder.dart';

/// Present at build time when the release job injects the Maps key
/// (`--dart-define=RUN_SOLO_MAPS_API_KEY=…`, the same value the manifest
/// placeholder gets). Empty in CI and on dev builds: the route-shape
/// fallback draws instead and nothing can crash.
const String kMapsApiKey = String.fromEnvironment('RUN_SOLO_MAPS_API_KEY');

/// The casing under the live route on every in-run map: white, so the run's
/// own colour reads on a light road map, a dark night one and Topo alike.
const Color kLiveRouteCasing = LiveRouteInk.casing;

abstract class MapSurfaceFactory {
  /// Whether a Google map can be shown at all (key present, GMS on device).
  bool get available;

  /// Whether Google's map can be asked for (key present).
  bool get googleAvailable;

  /// 4:3 lite-mode bitmap with the route, or the interactive full-screen map
  /// when [interactive]. Implementations must never throw: a failed load
  /// renders [MapFailedCard] with the route still drawn on our own canvas.
  /// [terrain]: Google's terrain map (contours) instead of the Night Session
  /// style, for Free and Trail runs' detail.
  ///
  /// [plan] is the route the run followed (the run file's `route`): drawn
  /// under the run's own line in a muted Bone, the run in [routeColor] (the
  /// run type's colour) on top.
  Widget build(
    BuildContext context,
    RouteGeometry route, {
    bool interactive = false,
    ValueChanged<int?>? onLapTap,
    bool terrain = false,
    List<GeoPoint>? plan,
    Color? routeColor,
  });

  /// The record screen's MAP view: the interactive map following the last
  /// point of [track] (north-up, recentring about 8 s after a pan), the
  /// route so far in [color] and a marker at the current position. Never
  /// throws; a failed load draws the route on our own canvas instead.
  ///
  /// [plan] is a route being followed (Follow a route): drawn under the
  /// track in a muted Bone, the track stays the run type's colour on top.
  /// [terrain] asks for Google's terrain map (contours) instead of the
  /// Night Session style (Free and Trail runs).
  ///
  /// [retrace] is the recorder's own retrace state (native, shared with the
  /// run screen and the voice); null when the run has none.
  Widget buildLive(
    BuildContext context, {
    required LiveRouteTrack track,
    required Color color,
    List<GeoPoint>? plan,
    bool terrain = false,
    RetraceInput? retrace,
  });

  /// Home's recent-run card background (non-interactive). Shows a cached
  /// snapshot of the map with the route drawn on it, or the [RouteShape]
  /// instantly while that is not available (not yet rendered, no key, no
  /// GMS, offline, blank snapshot). Never throws, never a blank box and
  /// never a failure caption.
  ///
  /// [routeColor] is the run-type colour the route is drawn in over the map.
  /// [terrain] marks a Free or Trail run: the only runs that can get the
  /// offline Topo map on their card.
  Widget buildCard(
    BuildContext context,
    RouteGeometry route, {
    required String runId,
    Color? routeColor,
    bool terrain = false,
  });

  /// Whether [build] for this run would put a Google map on screen (and so
  /// needs Play services). False when the offline Topo map takes it.
  bool needsGoogle(RouteGeometry route, {bool terrain = false});

  /// Drop cached card images of runs that no longer exist. [liveRunIds] is
  /// every run id in History; an empty set deletes nothing.
  Future<void> pruneCards(Set<String> liveRunIds);
}

/// Test / no-GMS stand-in: draws the route shape on a canvas.
class FakeMapSurfaceFactory implements MapSurfaceFactory {
  const FakeMapSurfaceFactory({this.available = false, this.failLoad = false});

  @override
  final bool available;

  @override
  bool get googleAvailable => available;

  /// Simulate "map failed to load" (missing key / SHA mismatch, W9).
  final bool failLoad;

  @override
  Widget build(
    BuildContext context,
    RouteGeometry route, {
    bool interactive = false,
    ValueChanged<int?>? onLapTap,
    bool terrain = false,
    List<GeoPoint>? plan,
    Color? routeColor,
  }) {
    if (failLoad) return MapFailedCard(route: route);
    return _terrainMark(
      terrain,
      RouteShape(
        route: route,
        plan: plan,
        color: plan == null ? null : routeColor,
        key: const ValueKey('fake-map'),
      ),
    );
  }

  @override
  Widget buildLive(
    BuildContext context, {
    required LiveRouteTrack track,
    required Color color,
    List<GeoPoint>? plan,
    bool terrain = false,
    RetraceInput? retrace,
  }) => ListenableBuilder(
    listenable: track,
    builder: (context, _) {
      final route = liveRouteGeometry(track.points, plan: plan);
      return failLoad
          ? MapFailedCard(route: route)
          : _terrainMark(
              terrain,
              RouteShape(
                route: route,
                color: plan == null ? null : color,
                plan: plan,
                key: const ValueKey('fake-live-map'),
              ),
            );
    },
  );

  @override
  Widget buildCard(
    BuildContext context,
    RouteGeometry route, {
    required String runId,
    Color? routeColor,
    bool terrain = false,
  }) => RouteShape(
    route: route,
    color: routeColor,
    card: true,
    key: const ValueKey('fake-card-map'),
  );

  @override
  bool needsGoogle(RouteGeometry route, {bool terrain = false}) => true;

  @override
  Future<void> pruneCards(Set<String> liveRunIds) async {}
}

/// Whether [maps] draws a real map under [route] on this phone, rather than
/// the stand-in shape: Google's (key and Play services, [gms]), or an offline
/// one that covers the whole route.
bool drawsRealMap(
  MapSurfaceFactory maps,
  RouteGeometry route, {
  required bool terrain,
  required bool gms,
}) =>
    maps.available &&
    (!maps.needsGoogle(route, terrain: terrain) ||
        (gms && maps.googleAvailable));

/// Tests: the fake map's terrain request, as a key above the shape
/// (`fake-terrain`); the real map is a platform view tests cannot look into.
Widget _terrainMark(bool terrain, Widget child) => terrain
    ? KeyedSubtree(key: const ValueKey('fake-terrain'), child: child)
    : child;

/// Free and Trail runs show Google's terrain map (contours), in the live map
/// and on run detail; every other run type keeps the Night Session style.
bool usesTerrainMap(RecordMode mode) =>
    mode == RecordMode.free || mode == RecordMode.trail;

/// The track as drawable geometry (a start dot, the finish dot is the
/// runner's current position). Empty until two points exist, unless a [plan]
/// (a route being followed) gives the canvas something to fit.
RouteGeometry liveRouteGeometry(List<GeoPoint> points, {List<GeoPoint>? plan}) {
  final extra = plan != null && plan.length > 1 ? plan : const <GeoPoint>[];
  if (points.length < 2) {
    return RouteGeometry(
      points: const [],
      markers: const [],
      bounds: extra.isEmpty ? null : RouteBuilder.boundsOf(extra),
    );
  }
  return RouteGeometry(
    points: points,
    markers: [
      RouteMarker(point: points.first, kind: RouteMarkerKind.start),
      RouteMarker(point: points.last, kind: RouteMarkerKind.finish),
    ],
    bounds: RouteBuilder.boundsOf([...points, ...extra]),
  );
}

/// The route drawn on our own canvas: fallback for no key / no GMS / load
/// failure, and the whole map surface in tests.
class RouteShape extends StatelessWidget {
  const RouteShape({
    super.key,
    required this.route,
    this.caption,
    this.color,
    this.overlay = false,
    this.plan,
    this.card = false,
    this.drawn = 1,
  });
  final RouteGeometry route;
  final String? caption;

  /// How much of the run's line is drawn so far, 0 to 1 (the after-run
  /// reveal). Below 1 only the start marker shows.
  final double drawn;

  /// Home-card look: square corners (the card clips), a lane-colour wash with
  /// a soft radial glow and dot grid for ground (texture, never contours), a bolder route with a soft glow, and
  /// ringed start and finish dots.
  final bool card;

  /// A route being followed (Follow a route), drawn under [route] in a muted
  /// Bone.
  final List<GeoPoint>? plan;

  /// Route colour; defaults to the primary ink.
  final Color? color;

  /// Drawn over a map image: transparent background and a dark casing under
  /// the route so it stays the brightest thing on the card.
  final bool overlay;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Semantics(
      label: 'Route map, ${route.markers.length} markers',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(card ? 0 : Radii.card),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: overlay || card ? null : t.bgRaised,
            gradient: card && !overlay
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color.alphaBlend(
                        (color ?? t.inkPrimary).withValues(alpha: 0.26),
                        t.bgRaised,
                      ),
                      Color.alphaBlend(
                        (color ?? t.inkPrimary).withValues(alpha: 0.10),
                        t.bgRaised,
                      ),
                    ],
                  )
                : null,
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (card && !overlay)
                CustomPaint(painter: _GroundPainter(color ?? t.inkPrimary)),
              CustomPaint(
                painter: _RoutePainter(
                  card: card,
                  route: route,
                  plan: plan,
                  planInk: t.inkSecondary,
                  ink: color ?? t.inkPrimary,
                  muted: t.inkMuted,
                  ground: t.bgBase,
                  casing: overlay,
                  drawn: drawn,
                ),
              ),
              if (caption != null)
                Positioned(
                  left: Space.x12,
                  bottom: Space.x8,
                  child: Text(
                    caption!,
                    style: RunSoloType.micro11.copyWith(color: t.inkSecondary),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Sent up the tree when a map card has failed, so the owner can swap the
/// card for a one-line message with Retry (run detail does).
class MapFailedNotification extends Notification {
  const MapFailedNotification();
}

/// "Map failed to load" over the route shape (addendum A4 failed state).
/// Tells its ancestors with a [MapFailedNotification]; an owner that listens
/// replaces the whole card, one that does not keeps this drawing.
class MapFailedCard extends StatefulWidget {
  const MapFailedCard({super.key, required this.route});
  final RouteGeometry route;

  @override
  State<MapFailedCard> createState() => _MapFailedCardState();
}

class _MapFailedCardState extends State<MapFailedCard> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) const MapFailedNotification().dispatch(context);
    });
  }

  @override
  Widget build(BuildContext context) =>
      RouteShape(route: widget.route, caption: 'Map failed to load');
}

class _RoutePainter extends CustomPainter {
  _RoutePainter({
    required this.route,
    this.plan,
    this.planInk,
    required this.ink,
    required this.muted,
    required this.ground,
    this.casing = false,
    this.card = false,
    this.drawn = 1,
  });
  final bool card;
  final double drawn;
  final RouteGeometry route;
  final List<GeoPoint>? plan;
  final Color? planInk;
  final bool casing;
  final Color ink;
  final Color muted;
  final Color ground;

  @override
  void paint(Canvas canvas, Size size) {
    final b = route.bounds;
    final hasPlan = plan != null && plan!.length > 1;
    if (b == null || (route.isEmpty && !hasPlan)) return;
    const pad = 24.0;
    final w = size.width - 2 * pad;
    final h = size.height - 2 * pad;
    final spanLon = (b.east - b.west);
    final spanLat = (b.north - b.south);
    // Keep aspect: metres per degree differ by cos(lat).
    final cosLat = math.cos(b.centre.lat * math.pi / 180);
    final k = math.min(w / (spanLon * cosLat), h / spanLat);
    Offset map(GeoPoint p) => Offset(
      pad + (p.lon - b.west) * k * cosLat + (w - spanLon * k * cosLat) / 2,
      pad + (b.north - p.lat) * k + (h - spanLat * k) / 2,
    );
    if (hasPlan) {
      final p0 = map(plan!.first);
      final planPath = Path()..moveTo(p0.dx, p0.dy);
      for (final p in plan!.skip(1)) {
        final o = map(p);
        planPath.lineTo(o.dx, o.dy);
      }
      canvas.drawPath(
        planPath,
        Paint()
          ..color = ground.withValues(alpha: 0.7)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 8
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawPath(
        planPath,
        Paint()
          ..color = planInk ?? muted
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
    }
    if (route.isEmpty) return;
    final first = map(route.points.first);
    var path = Path()..moveTo(first.dx, first.dy);
    for (final p in route.points.skip(1)) {
      final o = map(p);
      path.lineTo(o.dx, o.dy);
    }
    if (drawn < 1) {
      final part = Path();
      for (final metric in path.computeMetrics()) {
        part.addPath(metric.extractPath(0, metric.length * drawn), Offset.zero);
      }
      path = part;
    }
    if (card) {
      canvas.drawPath(
        path,
        Paint()
          ..color = ink.withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 12
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
      );
    }
    if (casing) {
      canvas.drawPath(
        path,
        Paint()
          ..color = ground.withValues(alpha: 0.7)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 8
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = card ? 5 : 4
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    for (final m in route.markers) {
      if (drawn < 1 && m.kind != RouteMarkerKind.start) continue;
      final o = map(m.point);
      switch (m.kind) {
        case RouteMarkerKind.start:
          if (card) {
            canvas.drawCircle(o, 8, Paint()..color = ground);
          }
          canvas.drawCircle(o, card ? 5.5 : 5, Paint()..color = ink);
        case RouteMarkerKind.finish:
          final r = card ? 7.0 : 5.0;
          canvas.drawCircle(o, r, Paint()..color = ground);
          canvas.drawCircle(
            o,
            r,
            Paint()
              ..color = ink
              ..style = PaintingStyle.stroke
              ..strokeWidth = card ? 3 : 2,
          );
        case RouteMarkerKind.work:
        case RouteMarkerKind.recovery:
        case RouteMarkerKind.lap:
          final fill = m.kind == RouteMarkerKind.recovery ? muted : ink;
          canvas.drawCircle(o, 11, Paint()..color = ground);
          canvas.drawCircle(
            o,
            11,
            Paint()
              ..color = fill
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2,
          );
          final tp = TextPainter(
            text: TextSpan(
              text: m.label,
              style: RunSoloType.micro11.copyWith(color: fill),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          tp.paint(canvas, o - Offset(tp.width / 2, tp.height / 2));
      }
    }
  }

  @override
  bool shouldRepaint(_RoutePainter old) =>
      old.drawn != drawn ||
      old.route != route ||
      old.plan != plan ||
      old.ink != ink ||
      old.casing != casing ||
      old.card != card;
}

/// Ground for a card with no map yet: a soft radial wash and a fine dot grid
/// in the run colour. Deliberately texture, not terrain: it carries no
/// contour lines, which a runner would read as real hills.
class _GroundPainter extends CustomPainter {
  _GroundPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width * 0.6, size.height * 0.45);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          colors: [color.withValues(alpha: 0.14), color.withValues(alpha: 0)],
        ).createShader(Rect.fromCircle(center: c, radius: size.width * 0.7)),
    );
    final dot = Paint()..color = color.withValues(alpha: 0.22);
    const gap = 14.0;
    for (var y = gap / 2; y < size.height; y += gap) {
      for (var x = gap / 2; x < size.width; x += gap) {
        canvas.drawCircle(Offset(x, y), 0.9, dot);
      }
    }
  }

  @override
  bool shouldRepaint(_GroundPainter old) => old.color != color;
}
