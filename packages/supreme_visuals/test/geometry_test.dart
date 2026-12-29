import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:supreme_visuals/supreme_visuals.dart';

/// The visuals' arithmetic: every figure a painter draws comes from these,
/// so a golden only has to show the look.
void main() {
  group('columnHeights', () {
    test('the tallest of the values and the usual fills the plot', () {
      expect(columnHeights([2, 4], 100), [50, 100]);
      // A usual above every bar sets the scale.
      expect(columnHeights([2, 4], 100, usual: 8), [25, 50]);
    });

    test('a short day still shows; a rest day is zero', () {
      expect(columnHeights([0.1, 0, 10], 100), [3, 0, 100]);
    });

    test('nothing at all: all zero (the ghost rails), never NaN', () {
      expect(columnHeights([0, 0, 0], 100), [0, 0, 0]);
      expect(columnHeights(const [], 100), isEmpty);
    });

    test('the usual line sits on the bars\' scale', () {
      expect(usualLineHeight([2, 4], 100, 8), 100);
      expect(usualLineHeight([2, 8], 100, 4), 50);
      expect(usualLineHeight([2, 8], 100, null), isNull);
    });
  });

  group('beltSpans', () {
    test('shares in proportion, a gap between, zero shares left out', () {
      final s = beltSpans([1, 0, 3], 103, gap: 3);
      expect(s.map((e) => e.$1), [0, 2]);
      expect(s[0].$2, 0);
      expect(s[0].$3, closeTo(25, 1e-9));
      expect(s[1].$2, closeTo(28, 1e-9));
      expect(s[1].$3, closeTo(103, 1e-9));
    });

    test('no weight: no spans (the muted rail)', () {
      expect(beltSpans([0, 0], 100), isEmpty);
      expect(beltSpans(const [], 100), isEmpty);
    });
  });

  group('fitTrace', () {
    test('keeps the shape: one scale for x and y, centred', () {
      final pts = fitTrace(
        const [Offset(0, 0), Offset(10, 0), Offset(10, 5)],
        const Size(100, 100),
        pad: 0,
      );
      // 10 wide fills 100; 5 high becomes 50, centred vertically.
      expect(pts[0], const Offset(0, 25));
      expect(pts[1], const Offset(100, 25));
      expect(pts[2], const Offset(100, 75));
    });

    test('one place: every point at the centre', () {
      expect(
        fitTrace(const [Offset(3, 3), Offset(3, 3)], const Size(40, 20)),
        const [Offset(20, 10), Offset(20, 10)],
      );
    });
  });

  group('skylineRects', () {
    test('widths in proportion, bottoms on the floor, a floor level', () {
      const c = Color(0xFF000000);
      final r = skylineRects(
        const [
          SkylineBlock(width: 1, level: 1, color: c),
          SkylineBlock(width: 3, level: 0, color: c),
        ],
        const Size(43, 50),
        gap: 3,
        minLevel: 0.2,
      );
      expect(r[0], const Rect.fromLTWH(0, 0, 10, 50));
      expect(r[1], const Rect.fromLTWH(13, 40, 30, 10));
    });
  });

  group('trackX', () {
    test('in range, and clamped to the ends', () {
      expect(trackX(50, 0, 100, 200), 100);
      expect(trackX(-5, 0, 100, 200), 0);
      expect(trackX(500, 0, 100, 200), 200);
      expect(trackX(1, 1, 1, 200), 100);
    });
  });

  group('duelFractions', () {
    test('close times still show their gap; the larger fills the track', () {
      final (now, then) = duelFractions(1383, 1421);
      expect(then, 1);
      expect(now, closeTo((1383 - 1106.4) / (1421 - 1106.4), 1e-9));
      expect(now, lessThan(0.9));
    });

    test('alone, Now fills the track and Then stays null', () {
      expect(duelFractions(1383, null), (1.0, null));
    });
  });

  group('laneLabelSides', () {
    test('a label touching the last one above goes below', () {
      // 72 is 12 from 60: under 10 wide labels + 5 gap, so below; 79 clears
      // 60 above.
      expect(laneLabelSides([60, 72, 79, 95], [10, 10, 10, 10], 200, gap: 5), [
        true,
        false,
        true,
        true,
      ]);
      expect(laneLabelSides([10, 50, 90], [10, 10, 10], 200), [
        true,
        true,
        true,
      ]);
    });

    test('touching on both sides: null (the labels go in a key)', () {
      expect(laneLabelSides([50, 52, 54], [10, 10, 10], 200), isNull);
    });

    test('labels are pulled in from the rail ends before the check', () {
      // Two 40-wide labels at 195 and 199 both sit centred at 180: clash.
      expect(laneLabelCentre(199, 40, 200), 180);
      expect(laneLabelCentre(2, 40, 200), 20);
      expect(laneLabelSides([150, 195, 199], [40, 40, 40], 200), isNull);
    });
  });

  group('deltaTone and signed', () {
    test('higher is better unless told otherwise; a deadband is neutral', () {
      expect(deltaTone(12), DeltaTone.better);
      expect(deltaTone(-38, lowerIsBetter: true), DeltaTone.better);
      expect(deltaTone(5, lowerIsBetter: true), DeltaTone.worse);
      expect(deltaTone(1, deadband: 2), DeltaTone.neutral);
    });

    test('a true minus sign, and no sign on zero', () {
      expect(signed('12%', 12), '+12%');
      expect(signed('0:38', -38), '−0:38');
      expect(signed('0%', 0), '0%');
    });
  });

  // Bad data never draws nonsense or throws: NaN and infinity count as
  // nothing, a figure of zero or less has no bar.
  group('bad data', () {
    const nan = double.nan, inf = double.infinity;

    test('columns: NaN and infinity are no bar; a NaN usual is no line', () {
      expect(columnHeights([nan, 2, inf, 4], 100), [0, 50, 0, 100]);
      expect(columnHeights([2, 4], 100, usual: nan), [50, 100]);
      expect(usualLineHeight([2, 4], 100, nan), isNull);
      expect(usualLineHeight([nan], 100, 2), 100);
    });

    test('duel: a Now of zero, below or NaN is no bar, not a full one', () {
      expect(duelFractions(0, 1421), (0.0, 1.0));
      expect(duelFractions(-3, null), (0.0, null));
      expect(duelFractions(nan, 1421), (0.0, 1.0));
      expect(duelFractions(1383, nan), (1.0, 0.0));
      expect(duelFractions(inf, 1421), (0.0, 1.0));
    });

    test('band: a NaN value or scale stays on the track', () {
      expect(trackX(nan, 0, 100, 200), 0);
      expect(trackX(50, nan, 100, 200), 100);
      expect(trackX(50, 0, inf, 200), 100);
    });

    test('trace: points that are not numbers are left out', () {
      final pts = fitTrace(const [
        Offset(0, 0),
        Offset(nan, 5),
        Offset(10, 0),
        Offset(5, inf),
      ], const Size(40, 20));
      expect(pts, hasLength(2));
      expect(pts.every((p) => p.dx.isFinite && p.dy.isFinite), isTrue);
    });

    test('belt: a NaN or infinite share has no weight', () {
      expect(beltSpans([1, inf, nan], 100), [(0, 0.0, 100.0)]);
    });

    test('pack: NaN bars are empty, the rest still scale', () {
      expect(packHeights([2, nan, 4], 100), [50, 0, 100]);
      expect(packHeights([nan, nan], 100), [0, 0]);
    });

    test('lanes: a NaN value sits at the rail start', () {
      expect(laneX(nan, 200), 7);
      expect(laneX(50, 200), 100);
    });
  });

  group('lane dots', () {
    test('dots with room keep their exact places', () {
      final xs = laneDots([10, 50, 90], 280);
      for (final (i, v) in [10.0, 50.0, 90.0].indexed) {
        expect(xs[i], closeTo(laneX(v, 280), 1e-9));
      }
    });

    test('80 and 85 on a phone no longer overlap, and barely move', () {
      final xs = laneDots([85, 80, 70, 60], 280);
      expect(xs[0] - xs[1], greaterThanOrEqualTo(20 - 1e-9));
      expect(xs[1], greaterThan(xs[2]));
      for (final (i, v) in [85.0, 80.0, 70.0, 60.0].indexed) {
        expect((xs[i] - laneX(v, 280)).abs(), lessThan(5));
      }
    });

    test('ties, both ends and a rail too short all stay on it', () {
      for (final values in [
        [50.0, 50.0, 50.0, 50.0],
        [100.0, 100.0, 99.0, 98.0],
        [0.0, 0.0, 1.0, 2.0],
      ]) {
        for (final width in [280.0, 60.0, 20.0]) {
          final xs = laneDots(values, width);
          final sorted = [...xs]..sort();
          expect(sorted.first, greaterThanOrEqualTo(7 - 1e-9));
          expect(sorted.last, lessThanOrEqualTo(width - 7 + 1e-9));
          final gap = width == 280 ? 20.0 : (width - 14) / 3;
          for (var i = 1; i < sorted.length; i++) {
            expect(sorted[i] - sorted[i - 1], closeTo(gap, 1e-6));
          }
        }
      }
      expect(laneDots(const [], 100), isEmpty);
    });

    test('sliding in, no dot ever passes another', () {
      for (final values in [
        [85.0, 80.0, 70.0, 60.0],
        [60.0, 85.0, 70.0, 80.0],
        [10.0, 95.0, 50.0, 50.0],
      ]) {
        final xs = laneDots(values, 280);
        final order = [0, 1, 2, 3]..sort((a, b) => xs[a].compareTo(xs[b]));
        for (final moment in [false, true]) {
          for (var k = 0; k <= 100; k++) {
            final at = laneSlide(xs, k / 100, from: 7, moment: moment);
            for (var i = 1; i < 4; i++) {
              expect(
                at[order[i]],
                greaterThanOrEqualTo(at[order[i - 1]] - 1e-9),
                reason: '$values moment $moment at $k %',
              );
            }
          }
          final end = laneSlide(xs, 1, from: 7, moment: moment);
          for (var i = 0; i < 4; i++) {
            expect(end[i], closeTo(xs[i], 1e-9));
          }
        }
      }
    });
  });

  test('a route stamp is at most 60 points, ending on the last', () {
    final long = [for (var i = 0; i < 500; i++) Offset(i.toDouble(), 0)];
    final capped = capRoute(long);
    expect(capped, hasLength(60));
    expect(capped.first, long.first);
    expect(capped.last, long.last);
    expect(capRoute(long.take(10).toList()), hasLength(10));
  });

  test('skyline: a NaN level is the floor; a bad width is left out', () {
    const c = Color(0xFF000000);
    final rects = skylineRects(const [
      SkylineBlock(width: 1, level: double.nan, color: c),
      SkylineBlock(width: double.infinity, level: 1, color: c),
      SkylineBlock(width: double.nan, level: 1, color: c),
      SkylineBlock(width: 1, level: 1, color: c),
    ], const Size(103, 100));
    expect(rects, hasLength(2));
    expect(rects.first.height, closeTo(12, 1e-9));
    expect(rects.every((r) => r.isFinite), isTrue);
  });
}
