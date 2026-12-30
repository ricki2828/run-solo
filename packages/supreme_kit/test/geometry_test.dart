import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/widgets.dart' show Matrix4;
import 'package:flutter_test/flutter_test.dart';
import 'package:supreme_kit/src/lane_line.dart';
import 'package:supreme_kit/supreme_kit.dart';

import 'support/kit.dart';

/// The generated paths against the construction rules, and the codegen.
void main() {
  // Skia measures a curve in straight pieces up to half a unit off it, and
  // may cut one half of an arc finer than the other. At 24 units that reads
  // 2.5% short and puts a middle 0.08 out; measured large, both are true.
  const big = 100.0;
  PathMetric measured(Path path) => path
      .transform(Matrix4.diagonal3Values(big, big, 1).storage)
      .computeMetrics()
      .toList()
      .single;
  Offset middle(Path path) {
    final m = measured(path);
    return m.getTangentForOffset(m.length / 2)!.position / big;
  }

  void near(Offset got, Offset want, String reason, [double within = 0.05]) =>
      expect((got - want).distance, lessThan(within), reason: reason);

  group('arc mapping', () {
    // Quarter and three-quarter turns of radius 4 from (8, 12) to (12, 8):
    // the circle is round (12, 12) or (8, 8), so the middles are known.
    final d = 4 / math.sqrt2;
    final cases = [
      (0.0, 1.0, Offset(12 - d, 12 - d)),
      (1.0, 0.0, Offset(12 + d, 12 + d)),
      (0.0, 0.0, Offset(8 + d, 8 + d)),
      (1.0, 1.0, Offset(8 - d, 8 - d)),
    ];
    for (final (large, sweep, mid) in cases) {
      test('large $large, sweep $sweep', () {
        final part = IconPart(IconPartKind.lane1, [
          0, 8, 12, 2, 4, large, sweep, 12, 8, //
        ]);
        final path = part.toPath();
        final m = path.computeMetrics().toList().single;
        near(m.getTangentForOffset(0)!.position, const Offset(8, 12), 'start');
        near(
          m.getTangentForOffset(m.length)!.position,
          const Offset(12, 8),
          'end',
        );
        near(middle(path), mid, 'middle');
        final turn = large == 1 ? 1.5 * math.pi : 0.5 * math.pi;
        expect(measured(path).length / big, closeTo(4 * turn, 0.01));
      });
    }

    test('every arc of every drawing bends the way its master says', () {
      // The error grows with the radius, so the limit is a share of it. Skia
      // finds an arc's centre in 32-bit floats, scaled to radius 1, as
      // sqrt(1/d - 1/4) times the chord, with d its length squared. On a half
      // circle d is 4 and the root should be 0: d wrong in its last bit or
      // two moves the centre sqrt(2^-23) to 2 * sqrt(2^-23) of the radius,
      // 0.00035 to 0.0007. (Radius 31 in noWorkouts: 0.0107 units.) The
      // limit is about three times that. The mistake this test is for, a
      // wrong flag, moves the middle by 0.022 of the radius on the flattest
      // arc of the set, eleven times the limit, and by far more on most.
      const slack = 1 / 500;
      var arcs = 0;
      for (final icon in [...LaneIcons.values, ...LaneIcons.spots]) {
        for (final part in icon.parts) {
          for (final (from, arc) in _arcs(part.ops)) {
            arcs++;
            final [_, r, large, sweep, x, y] = arc;
            final path = IconPart(part.kind, [
              0, from.dx, from.dy, ...arc, //
            ]).toPath();
            near(
              middle(path),
              _arcMiddle(from, Offset(x, y), r, large == 1, sweep == 1),
              '${icon.name}: arc from $from',
              r * slack,
            );
          }
        }
      }
      expect(arcs, greaterThan(50));
    });
  });

  test('a solid is a closed shape, filled where it should be', () {
    // Points inside it, and points that must stay empty.
    const solids = [
      (
        LaneIcons.pauseSolid,
        [Offset(7.6, 12), Offset(16.4, 12)],
        Offset(12, 12),
      ),
      (LaneIcons.stopSolid, [Offset(6, 12), Offset(18, 18)], Offset(4, 12)),
      (LaneIcons.playSolid, [Offset(7, 6), Offset(18, 12)], Offset(18, 6)),
      (LaneIcons.heartSolid, [Offset(5, 8), Offset(12, 18)], Offset(12, 4)),
      (LaneIcons.muteSolid, [Offset(8, 12), Offset(18.6, 12)], Offset(14, 12)),
      (LaneIcons.skipSolid, [Offset(6, 12), Offset(19, 6)], Offset(16.5, 12)),
    ];
    for (final (icon, filled, empty) in solids) {
      bool holds(Offset p) =>
          icon.parts.any((part) => part.toPath().contains(p));
      for (final p in filled) {
        expect(holds(p), isTrue, reason: '${icon.name} at $p');
      }
      expect(holds(empty), isFalse, reason: icon.name);
    }
    for (final icon in LaneIcons.values) {
      for (final part in icon.parts) {
        if (part.kind != IconPartKind.fill) continue;
        final end = part.ops.sublist(part.ops.length - 2);
        expect(end, part.ops.sublist(1, 3), reason: icon.name);
      }
    }
  });

  test('icons stay inside the 2-unit padding', () {
    for (final icon in LaneIcons.values) {
      expect((icon.width, icon.height, icon.stroke), (24, 24, 1.6));
      for (final line in [...icon.lines, ...?icon.large?.lines]) {
        for (final m in line.path.computeMetrics()) {
          for (var d = 0.0; d <= m.length; d += 0.2) {
            final p = m.getTangentForOffset(d)!.position;
            final reason = '${icon.name} at $p';
            expect(p.dx, inInclusiveRange(1.99, 22.01), reason: reason);
            expect(p.dy, inInclusiveRange(1.99, 22.01), reason: reason);
          }
        }
      }
    }
  });

  test('the lanes of a pair run 3.0 apart', () {
    // Not the dials (concentric bends, below) nor progress (a lane a bar).
    const others = ['pace', 'history', 'progress'];
    for (final (icon, _) in approved) {
      if (others.contains(icon.name)) continue;
      List<(Offset, Offset)> straights(IconPartKind kind) => [
        for (final part in icon.parts)
          if (part.kind == kind) ..._straights(part.ops),
      ];
      final gaps = [
        for (final a in straights(IconPartKind.lane1))
          for (final b in straights(IconPartKind.lane2)) ?_gap(a, b),
      ];
      expect(gaps, isNotEmpty, reason: icon.name);
      expect(gaps.reduce(math.min), closeTo(3, 0.01), reason: icon.name);
    }
    for (final icon in [LaneIcons.pace, LaneIcons.history]) {
      final outer = _arcs(icon.parts[0].ops).first.$2[1];
      final inner = _arcs(icon.parts[1].ops).first.$2[1];
      expect(outer - inner, closeTo(3, 0.001), reason: icon.name);
    }
  });

  test('names are unique and every icon has the approved set', () {
    final names = [for (final i in LaneIcons.values) i.name];
    expect(names.toSet(), hasLength(names.length));
    for (final (icon, _) in approved) {
      expect(names, contains(icon.name));
    }
    expect(LaneIcons.spots, contains(LaneIcons.spot));
  });

  test('a cut measures broken lanes end to end', () {
    // The top track of settings: two pieces either side of its knob.
    final line = LaneLine(LaneIcons.settings.parts.first.toPath());
    double length(Path p) =>
        p.computeMetrics().fold<double>(0, (sum, m) => sum + m.length);
    expect(line.path.computeMetrics().length, 2);
    expect(length(line.cut(0, 0.5)), closeTo(line.length / 2, 0.01));
    expect(length(line.cut(0.6, 0.9)), closeTo(line.length * 0.3, 0.01));
    expect(length(line.cut(-0.2, 0)), 0);
    expect(length(line.cut(1, 1.2)), 0);
    expect(line.cut(0, 1), same(line.path));
  });

  test('draw-on: outer lane first, the next 60 ms later, 320 ms each', () {
    const draw = LaneDraw();
    expect(draw.total(2), const Duration(milliseconds: 380));
    double at(int part, double ms) => draw.part(part, 2, ms / 380);
    expect(at(0, 0), 0);
    expect(at(0, 30), greaterThan(0));
    expect(at(1, 59), 0);
    expect(at(1, 90), closeTo(at(0, 30), 1e-6));
    expect(at(0, 320), closeTo(1, 1e-6));
    expect(at(1, 320), lessThan(1));
    expect(at(1, 380), 1);
  });

  test('icons.g.dart is what the masters generate', () {
    final run = Process.runSync('python3', ['tool/gen_icons.py', '--check']);
    expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
  });
}

/// (start, op) for each arc in a part's op list.
Iterable<(Offset, List<double>)> _arcs(List<double> ops) sync* {
  var at = Offset.zero;
  var i = 0;
  while (i < ops.length) {
    if (ops[i] == 2) {
      yield (at, ops.sublist(i, i + 6));
      at = Offset(ops[i + 4], ops[i + 5]);
      i += 6;
    } else {
      at = Offset(ops[i + 1], ops[i + 2]);
      i += 3;
    }
  }
}

Iterable<(Offset, Offset)> _straights(List<double> ops) sync* {
  var at = Offset.zero;
  var i = 0;
  while (i < ops.length) {
    final arc = ops[i] == 2;
    final to = arc
        ? Offset(ops[i + 4], ops[i + 5])
        : Offset(ops[i + 1], ops[i + 2]);
    if (ops[i] == 1) yield (at, to);
    at = to;
    i += arc ? 6 : 3;
  }
}

/// The middle of an SVG arc, from the chord alone: it lies on the chord's
/// perpendicular bisector, to the left of travel (y down) for sweep 1, at the
/// far side of the circle for a large arc.
Offset _arcMiddle(Offset a, Offset b, double r, bool large, bool sweep) {
  final chord = b - a;
  final half = chord.distance / 2;
  final radius = math.max(r, half);
  final h = math.sqrt(math.max(0, radius * radius - half * half));
  final rise = large ? radius + h : radius - h;
  final left = Offset(chord.dy, -chord.dx) / chord.distance;
  return (a + b) / 2 + left * (sweep ? rise : -rise);
}

/// How far apart two parallel straights are where they run side by side;
/// null where they do not.
double? _gap((Offset, Offset) s, (Offset, Offset) t) {
  final a = s.$2 - s.$1;
  final b = t.$2 - t.$1;
  if (a.distance < 0.5 || b.distance < 0.5) return null;
  final u = a / a.distance;
  double cross(Offset p) => u.dx * p.dy - u.dy * p.dx;
  double along(Offset p) => u.dx * p.dx + u.dy * p.dy;
  if (cross(b).abs() / b.distance > 0.002) return null;
  final p = along(t.$1 - s.$1);
  final q = along(t.$2 - s.$1);
  final overlap =
      math.min(math.max(p, q), a.distance) - math.max(math.min(p, q), 0);
  if (overlap < 0.3) return null;
  return cross(t.$1 - s.$1).abs();
}
