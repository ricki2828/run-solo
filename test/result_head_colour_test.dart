import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/theme/hero_colour.dart';
import 'package:run_solo/theme/lanes.dart';

/// The pairs the run detail and goal result heads really draw.
void main() {
  Color over(Color field, Color overlay) => Color.alphaBlend(overlay, field);

  test('white type reads on the teal and cobalt heads (4.5:1)', () {
    for (final field in [HeroColour.teal, HeroColour.cobalt]) {
      expect(
        contrastRatio(HeroColour.onField, field),
        greaterThanOrEqualTo(4.5),
        reason: 'white on $field',
      );
    }
  });

  test('ghost numeral keeps white type at 4.5:1 where they overlap', () {
    for (final field in [HeroColour.teal, HeroColour.cobalt]) {
      expect(
        contrastRatio(HeroColour.onField, over(field, HeroColour.ghost)),
        greaterThanOrEqualTo(4.5),
        reason: 'ghost on $field',
      );
    }
  });

  test('ink on the lime chip (GOAL REACHED, NEW BEST) reads', () {
    expect(
      contrastRatio(HeroColour.onLime, HeroColour.lime),
      greaterThanOrEqualTo(4.5),
    );
    // And the chip itself stands out from both fields (graphic, 3:1).
    for (final field in [HeroColour.teal, HeroColour.cobalt]) {
      expect(
        contrastRatio(HeroColour.lime, field),
        greaterThanOrEqualTo(3),
        reason: 'lime on $field',
      );
    }
  });

  test('a quiet verdict (NO VERDICT, INDOOR RUN) is large text at 3:1', () {
    expect(
      contrastRatio(over(HeroColour.teal, HeroColour.mark), HeroColour.teal),
      greaterThanOrEqualTo(3),
    );
  });
}
