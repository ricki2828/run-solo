import 'dart:ui';

import 'package:flutter/foundation.dart' show immutable;

import 'lane_line.dart';

/// What a part of an icon is: the outer lane, the inner lane (it takes the
/// accent when the icon is on), a small mark (ring, dot, tick), or a solid
/// shape, for signs that must read at arm's length.
enum IconPartKind { lane1, lane2, mark, fill }

/// One stroke, or solid shape, of an icon. [ops] is a flat list the generator writes:
/// `0 x y` moveTo, `1 x y` lineTo, `2 r large clockwise x y` arcToPoint.
@immutable
class IconPart {
  const IconPart(this.kind, this.ops, {this.zone = 0});

  final IconPartKind kind;
  final List<double> ops;

  /// 1 to 5 on a spot drawing's zone lanes, else 0.
  final int zone;

  Path toPath() {
    final path = Path();
    var i = 0;
    while (i < ops.length) {
      switch (ops[i].toInt()) {
        case 0:
          path.moveTo(ops[i + 1], ops[i + 2]);
          i += 3;
        case 1:
          path.lineTo(ops[i + 1], ops[i + 2]);
          i += 3;
        case 2:
          // SVG's sweep flag 1 is a positive angle with y down, which is
          // clockwise on screen: the same thing Flutter calls clockwise.
          path.arcToPoint(
            Offset(ops[i + 4], ops[i + 5]),
            radius: Radius.circular(ops[i + 1]),
            largeArc: ops[i + 2] == 1,
            clockwise: ops[i + 3] == 1,
          );
          i += 6;
        default:
          throw StateError('icon op ${ops[i]} at $i');
      }
    }
    return path;
  }
}

/// Which form of a sign to draw: by size, or always one of the two.
enum LaneIconForm { auto, plain, large }

/// A drawing: its parts in the order they draw on, and its view box.
@immutable
class LaneIconData {
  const LaneIconData(
    this.name, {
    required this.parts,
    this.left = 0,
    this.top = 0,
    this.width = 24,
    this.height = 24,
    this.stroke = 1.6,
    this.large,
  });

  final String name;
  final List<IconPart> parts;
  final double left;
  final double top;
  final double width;
  final double height;
  final double stroke;

  /// A sign's two-lane form for [largeFrom] and up, if it has one.
  final LaneIconData? large;

  /// Smaller, two lanes in a sign crowd each other and it stops reading.
  static const double largeFrom = 48;

  /// The drawing to use at [size].
  LaneIconData at(double size, [LaneIconForm form = LaneIconForm.auto]) =>
      switch (form) {
        LaneIconForm.auto => size >= largeFrom ? large ?? this : this,
        LaneIconForm.plain => this,
        LaneIconForm.large => large ?? this,
      };

  /// Whether [part] takes the accent when the icon is on: the inner lane, or
  /// all of a sign that has only one lane.
  bool isLive(IconPart part) =>
      part.kind == IconPartKind.lane2 ||
      !parts.any((p) => p.kind == IconPartKind.lane2);

  static final Map<LaneIconData, List<LaneLine>> _lines = {};

  /// The parts as measured lines, built once per drawing.
  List<LaneLine> get lines => _lines.putIfAbsent(
    this,
    () => [for (final part in parts) LaneLine(part.toPath())],
  );
}
