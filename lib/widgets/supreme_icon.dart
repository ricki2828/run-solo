import 'package:flutter/material.dart';

/// The system's outline icons with a light fill, drawn from the 24 x 24 SVG
/// paths (no SVG package). Add a glyph when a screen needs it.
enum SupremeGlyph {
  home,
  history,
  progress,
  settings,
  route,
  heart,
  swap,
  check,
  chevron,
  checkDone,
  playRing,
  minusRing,
  ring,
}

/// Colour and size follow the surrounding [IconTheme], like [Icon].
class SupremeIcon extends StatelessWidget {
  const SupremeIcon(this.glyph, {super.key, this.size, this.color});
  final SupremeGlyph glyph;
  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final s = size ?? theme.size ?? 24;
    return CustomPaint(
      size: Size.square(s),
      painter: _GlyphPainter(glyph, color ?? theme.color!),
    );
  }
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.glyph, this.color);
  final SupremeGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final tint = Paint()..color = color.withValues(alpha: color.a * 0.18);
    const c = Offset(12, 12);
    const r15 = Radius.circular(1.5);
    switch (glyph) {
      case SupremeGlyph.home:
        canvas.drawPath(
          Path()
            ..moveTo(4.5, 11.2)
            ..lineTo(12, 4.8)
            ..lineTo(19.5, 11.2)
            ..lineTo(19.5, 19)
            ..arcToPoint(const Offset(18, 20.5), radius: r15)
            ..lineTo(6, 20.5)
            ..arcToPoint(const Offset(4.5, 19), radius: r15)
            ..close(),
          tint,
        );
        canvas.drawPath(
          Path()
            ..moveTo(3.5, 11.5)
            ..lineTo(12, 4.5)
            ..lineTo(20.5, 11.5)
            ..moveTo(5.5, 10.2)
            ..lineTo(5.5, 19)
            ..arcToPoint(const Offset(7, 20.5), radius: r15, clockwise: false)
            ..lineTo(17, 20.5)
            ..arcToPoint(const Offset(18.5, 19), radius: r15, clockwise: false)
            ..lineTo(18.5, 10.2)
            ..moveTo(10, 20.5)
            ..lineTo(10, 15.5)
            ..arcToPoint(
              const Offset(14, 15.5),
              radius: const Radius.circular(2),
            )
            ..lineTo(14, 20.5),
          line,
        );
      case SupremeGlyph.history:
        canvas.drawCircle(c, 8.5, tint);
        canvas.drawCircle(c, 8.5, line);
        canvas.drawPath(
          Path()
            ..moveTo(12, 7.5)
            ..lineTo(12, 12.3)
            ..lineTo(15.2, 14.3),
          line,
        );
      case SupremeGlyph.progress:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(3.5, 4.5, 17, 15),
            const Radius.circular(3.5),
          ),
          tint,
        );
        canvas.drawPath(
          Path()
            ..moveTo(4, 18.5)
            ..lineTo(20, 18.5)
            ..moveTo(5, 14.5)
            ..lineTo(9.5, 10)
            ..lineTo(13, 13)
            ..lineTo(19, 6.5)
            ..moveTo(15.5, 6.5)
            ..lineTo(19, 6.5)
            ..lineTo(19, 10),
          line,
        );
      case SupremeGlyph.settings:
        canvas.drawCircle(c, 7.5, tint);
        canvas.drawCircle(c, 3.2, line);
        const ticks = [
          (Offset(12, 3.2), Offset(12, 5.3)),
          (Offset(12, 18.7), Offset(12, 20.8)),
          (Offset(4.4, 7.6), Offset(6.2, 8.7)),
          (Offset(17.8, 15.3), Offset(19.6, 16.4)),
          (Offset(4.4, 16.4), Offset(6.2, 15.3)),
          (Offset(17.8, 8.7), Offset(19.6, 7.6)),
        ];
        for (final (a, b) in ticks) {
          canvas.drawLine(a, b, line);
        }
        // The cog's rim: dashes of 3.2 with gaps of 4.35 round r = 7.2.
        final rim = Rect.fromCircle(center: c, radius: 7.2);
        for (var i = 0; i < 6; i++) {
          canvas.drawArc(rim, i * 7.55 / 7.2, 3.2 / 7.2, false, line);
        }
      case SupremeGlyph.route:
        const from = Offset(6, 18);
        const to = Offset(18, 6);
        const r3 = Radius.circular(3);
        for (final end in [from, to]) {
          canvas.drawCircle(end, 2.6, tint);
          canvas.drawCircle(end, 2.3, line);
        }
        canvas.drawPath(
          Path()
            ..moveTo(8.3, 18)
            ..lineTo(12.5, 18)
            ..arcToPoint(const Offset(12.5, 12), radius: r3, clockwise: false)
            ..lineTo(11.5, 12)
            ..arcToPoint(const Offset(11.5, 6), radius: r3)
            ..lineTo(15.7, 6),
          line,
        );
      case SupremeGlyph.heart:
        const lobe = Radius.circular(4.3);
        final heart = Path()
          ..moveTo(12, 20)
          ..cubicTo(12, 20, 4.5, 15.3, 4.5, 9.7)
          ..arcToPoint(const Offset(12, 6.8), radius: lobe)
          ..arcToPoint(const Offset(19.5, 9.7), radius: lobe)
          ..cubicTo(19.5, 15.3, 12, 20, 12, 20)
          ..close();
        canvas.drawPath(heart, tint);
        canvas.drawPath(heart, line);
      case SupremeGlyph.swap:
        canvas.drawPath(
          Path()
            ..moveTo(5, 8.5)
            ..lineTo(18.5, 8.5)
            ..moveTo(15.2, 5.2)
            ..lineTo(18.8, 8.5)
            ..lineTo(15.2, 11.8)
            ..moveTo(19, 15.5)
            ..lineTo(5.5, 15.5)
            ..moveTo(8.8, 12.2)
            ..lineTo(5.2, 15.5)
            ..lineTo(8.8, 18.8),
          line,
        );
      case SupremeGlyph.check:
        canvas.drawPath(
          Path()
            ..moveTo(5.5, 12.6)
            ..lineTo(10, 17)
            ..lineTo(18.5, 7.5),
          line,
        );
      case SupremeGlyph.chevron:
        canvas.drawPath(
          Path()
            ..moveTo(10, 7.5)
            ..lineTo(14.5, 12)
            ..lineTo(10, 16.5),
          line,
        );
      case SupremeGlyph.checkDone:
        canvas.drawCircle(c, 8.5, tint);
        canvas.drawCircle(c, 8.5, line);
        canvas.drawPath(
          Path()
            ..moveTo(8.3, 12.2)
            ..lineTo(10.8, 14.8)
            ..lineTo(15.8, 9.5),
          line,
        );
      case SupremeGlyph.playRing:
        canvas.drawCircle(c, 8.5, tint);
        canvas.drawCircle(c, 8.5, line);
        canvas.drawPath(
          Path()
            ..moveTo(10.4, 8.9)
            ..lineTo(15, 12)
            ..lineTo(10.4, 15.1)
            ..close(),
          Paint.from(line)..style = PaintingStyle.fill,
        );
      case SupremeGlyph.minusRing:
        canvas.drawCircle(c, 8.5, tint);
        canvas.drawCircle(c, 8.5, line);
        canvas.drawLine(const Offset(8.5, 12), const Offset(15.5, 12), line);
      case SupremeGlyph.ring:
        canvas.drawCircle(c, 8.5, line);
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.glyph != glyph || old.color != color;
}
