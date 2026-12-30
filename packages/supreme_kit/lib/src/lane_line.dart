import 'dart:ui';

/// A path that can be drawn in part: the "path extract" every lane animation
/// uses. A path of several contours is measured end to end, so a pair of
/// broken tracks draws on as one line.
class LaneLine {
  LaneLine(this.path) : _metrics = path.computeMetrics().toList();

  final Path path;
  final List<PathMetric> _metrics;

  late final double length = _metrics.fold<double>(
    0,
    (sum, m) => sum + m.length,
  );

  /// The piece from [from] to [to], as fractions of the whole length. What
  /// lies outside 0 to 1 is not there, so a segment can run in and out.
  Path cut(double from, double to) {
    if (from <= 0 && to >= 1) return path;
    final out = Path();
    final a = from.clamp(0.0, 1.0) * length;
    final b = to.clamp(0.0, 1.0) * length;
    if (b <= a) return out;
    var start = 0.0;
    for (final m in _metrics) {
      final end = start + m.length;
      if (b > start && a < end) {
        final lo = a > start ? a - start : 0.0;
        final hi = b < end ? b - start : m.length;
        out.addPath(m.extractPath(lo, hi), Offset.zero);
      }
      start = end;
    }
    return out;
  }
}

/// A lane's paint: square ends and sharp joins, as the icons are built.
Paint lanePaint(Color color, double width) => Paint()
  ..color = color
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeCap = StrokeCap.butt
  ..strokeJoin = StrokeJoin.miter
  ..strokeMiterLimit = 4;
