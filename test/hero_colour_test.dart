import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/theme/hero_colour.dart';
import 'package:run_solo/theme/lanes.dart';
import 'package:run_solo/theme/ledger_tokens.dart';
import 'package:run_solo/theme/pack_look.dart';

/// The colour fields of Home and the Progress pack card (direction A): white
/// type must read on each field, and the reward chip must beat the old
/// white-on-green (3.38:1).
void main() {
  Color over(Color field, Color overlay) => Color.alphaBlend(overlay, field);

  test('white type reads on every field (4.5:1)', () {
    expect(
      contrastRatio(HeroColour.onField, HeroColour.cobalt),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      contrastRatio(HeroColour.onField, HeroColour.teal),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      contrastRatio(HeroColour.onField, HeroColour.violet),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('the ghost numeral keeps white type at 4.5:1 where they overlap', () {
    final ghosted = over(HeroColour.cobalt, HeroColour.ghost);
    expect(
      contrastRatio(HeroColour.onField, ghosted),
      greaterThanOrEqualTo(4.5),
    );
    // And it is still there: lighter than the bare field.
    expect(ghosted, isNot(HeroColour.cobalt));
  });

  test('cobalt text on the white Start pill reads', () {
    expect(
      contrastRatio(HeroColour.cobalt, HeroColour.onField),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('violet text on the white level chip reads', () {
    expect(
      contrastRatio(PackLook.violet, PackLook.onViolet),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      contrastRatio(PackLook.onVioletSoft, PackLook.violet),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('the UP N LEVELS chip: ink on lime, not white on green', () {
    expect(
      contrastRatio(HeroColour.onLime, HeroColour.lime),
      greaterThanOrEqualTo(4.5),
    );
    // What it replaces: white on the AEROBIC lane green (2FA100).
    expect(
      contrastRatio(HeroColour.onField, const Color(0xFF2FA100)),
      lessThan(4.5),
    );
    // Lime and the YOU tag still stand out on violet and cobalt.
    expect(
      contrastRatio(HeroColour.lime, HeroColour.violet),
      greaterThanOrEqualTo(3),
    );
    expect(
      contrastRatio(HeroColour.lime, HeroColour.cobalt),
      greaterThanOrEqualTo(3),
    );
  });

  test('bars and outlines on a field are graphics (3:1)', () {
    for (final field in [
      HeroColour.cobalt,
      HeroColour.teal,
      HeroColour.violet,
    ]) {
      expect(
        contrastRatio(over(field, HeroColour.mark), field),
        greaterThanOrEqualTo(3),
        reason: '$field',
      );
    }
  });

  test('error text on the white worse-than-usual chip reads', () {
    expect(
      contrastRatio(Ledger.error, HeroColour.onField),
      greaterThanOrEqualTo(4.5),
    );
  });
}
