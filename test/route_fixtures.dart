import 'dart:math' as math;

import 'package:run_engine/run_engine.dart' as engine;

/// Follow a route: routes for the app tests, drawn from the same start as the
/// fake recorder's scripted track (-33.8688, 151.2093, heading north), so a
/// route and a run share a map.
const double routeLat0 = -33.8688;
const double routeLon0 = 151.2093;

List<engine.RoutePoint> routePoints({
  double lengthM = 3000,
  double stepM = 10,
  double? Function(double distM)? ele,
}) => [
  for (var d = 0.0; d <= lengthM; d += stepM)
    engine.RoutePoint(
      routeLat0 + d / 111320,
      routeLon0 + math.sin(d / 24) * 0.0002,
      ele?.call(d),
    ),
];

/// A saved route 3 km long (about 100 m of climb when [climb] is true).
engine.SavedRoute testRoute({
  String id = 'route-1',
  String name = 'Hill loop',
  double lengthM = 3000,
  bool climb = true,
  engine.RouteSource source = engine.RouteSource.gpx,
}) => engine.RouteBuilder.build(
  id: id,
  name: name,
  raw: routePoints(
    lengthM: lengthM,
    ele: climb ? (d) => 20 + d * lengthM.sign * 100 / lengthM : null,
  ),
  source: source,
  createdAt: DateTime.utc(2026, 10, 1, 8),
);

/// GPX text for a route file the runner picked.
String gpxText({String name = 'Hill loop', double lengthM = 3000}) {
  final b = StringBuffer(
    '<?xml version="1.0"?><gpx version="1.1" creator="test"><rte><name>$name</name>',
  );
  for (final p in routePoints(
    lengthM: lengthM,
    ele: (d) => 20 + d * 100 / lengthM,
  )) {
    b.write('<rtept lat="${p.lat}" lon="${p.lon}"><ele>${p.ele}</ele></rtept>');
  }
  b.write('</rte></gpx>');
  return b.toString();
}

/// [run] with its samples bent round an uneven loop as long as the run, so
/// a map shows a real shape and not the generator's straight line.
engine.RunFile onLoop(engine.RunFile run) {
  final length = run.samples.last.distM;
  final r = length / (2 * math.pi);
  final lonScale = 111320 * math.cos(routeLat0 * math.pi / 180);
  engine.Sample bend(engine.Sample s) {
    final a = s.distM / length * 2 * math.pi;
    final wobble = 1 + 0.18 * math.sin(3 * a);
    return s.copyWith(
      lat: routeLat0 + r * wobble * math.sin(a) / 111320,
      lon: routeLon0 + r * (1 - wobble * math.cos(a)) / lonScale,
    );
  }

  return run.copyWith(
    samples: [for (final s in run.samples) s.hasFix ? bend(s) : s],
  );
}

/// A followed route for a run file (schema 7): the planned line arcs away
/// from the line the run actually took, so the two read apart on a map, and the run was off it for [off] (run-time spans, ms).
engine.RunFile withFollowedRoute(
  engine.RunFile run, {
  String id = 'route-1',
  String name = 'Hill loop',
  List<(int, int)> off = const [(60000, 110000), (200000, 250000)],
}) {
  final fixes = [
    for (var i = 0; i < run.samples.length; i += 12)
      if (run.samples[i].hasFix) run.samples[i],
  ];
  return run.copyWith(
    route: engine.FollowedRoute(
      id: id,
      name: name,
      points: [
        for (var i = 0; i < fixes.length; i++)
          engine.RouteVertex(
            // An arc bulging away from the line run, meeting it at both ends.
            fixes[i].lat! + math.sin(i / (fixes.length - 1) * math.pi) * 0.0025,
            fixes[i].lon!,
            20 + i * 0.5,
          ),
      ],
      offRoute: [for (final (a, b) in off) engine.Span(a, b)],
    ),
  );
}
