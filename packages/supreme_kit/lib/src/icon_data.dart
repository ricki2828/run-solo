import 'dart:ui';

import 'package:flutter/foundation.dart' show immutable;

import 'lane_line.dart';

/// What a part of an icon is: the outer lane, the inner lane (it takes the
/// accent when the icon is on) or a small mark (ring, dot, tick).
enum IconPartKind { lane1, lane2, mark }

/// One stroke of an icon. [ops] is a flat list the generator writes:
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

/// A drawing: its parts in the order they draw on, and its view box.
@immutable
class SupremeIconData {
  const SupremeIconData(
    this.name, {
    required this.parts,
    this.left = 0,
    this.top = 0,
    this.width = 24,
    this.height = 24,
    this.stroke = 1.6,
  });

  final String name;
  final List<IconPart> parts;
  final double left;
  final double top;
  final double width;
  final double height;
  final double stroke;

  static final Map<SupremeIconData, List<LaneLine>> _lines = {};

  /// The parts as measured lines, built once per drawing.
  List<LaneLine> get lines => _lines.putIfAbsent(
    this,
    () => [for (final part in parts) LaneLine(part.toPath())],
  );
}
