import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/theme/hero_colour.dart';
import 'package:run_solo/theme/lanes.dart';
import 'package:run_solo/theme/ledger_tokens.dart';
import 'package:run_solo/theme/pack_look.dart';
import 'package:run_solo/theme/visual_look.dart';
import 'package:run_solo/theme/zones.dart';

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

  // The pairs the widgets really draw, blended as the screen blends them.

  test('white type on the violet panel (axis labels, DOWN chip) reads', () {
    final panel = over(HeroColour.violet, HeroColour.panel);
    expect(contrastRatio(PackLook.onViolet, panel), greaterThanOrEqualTo(4.5));
    // The old 20% panel was 4.12:1.
    expect(
      contrastRatio(
        PackLook.onViolet,
        over(HeroColour.violet, PackLook.violetPanel),
      ),
      lessThan(4.5),
    );
  });

  test('histogram bars and the YOU bar stand out on the violet panel', () {
    final panel = over(HeroColour.violet, HeroColour.panel);
    expect(
      contrastRatio(over(panel, HeroColour.mark), panel),
      greaterThanOrEqualTo(3),
    );
    expect(contrastRatio(HeroColour.lime, panel), greaterThanOrEqualTo(3));
  });

  test('the neutral delta chip on cobalt reads (white on deep blue)', () {
    final look = RunVisualLook.onCobalt;
    expect(look.neutralSoft, HeroColour.chipNeutral);
    expect(look.ink, HeroColour.onField);
    expect(
      contrastRatio(look.ink, look.neutralSoft),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('lime reads on teal (milestone figure, new-best bar)', () {
    expect(
      contrastRatio(HeroColour.lime, HeroColour.teal),
      greaterThanOrEqualTo(3),
    );
  });

  test('the worse-than-usual chip: error type on white', () {
    final look = RunVisualLook.onCobalt;
    expect(contrastRatio(look.down, look.downSoft), greaterThanOrEqualTo(4.5));
  });

  test('lane dots are ringed in white against cobalt', () {
    // The kit rings each dot in look.surface; that ring is what separates a
    // lane colour (about 1.4:1 against cobalt on its own) from the field.
    expect(RunVisualLook.onCobalt.surface, HeroColour.onField);
    expect(
      contrastRatio(RunVisualLook.onCobalt.surface, HeroColour.cobalt),
      greaterThanOrEqualTo(3),
    );
  });

  test('zone colours read on the white backing of the zone belt', () {
    for (var z = 1; z <= 5; z++) {
      expect(
        contrastRatio(
          HrZones.distribution(z, Brightness.light),
          HeroColour.onField,
        ),
        greaterThanOrEqualTo(3),
        reason: 'Z$z on white',
      );
    }
  });

  // Progress Streak (cobalt) and Distance (teal): the pairs _Consistency and
  // _Distance really draw.
  test('Progress cards: white type, white bars, lime mark and ghost read', () {
    for (final field in [HeroColour.cobalt, HeroColour.teal]) {
      // Statement, labels, legend, tab label: white on the field.
      expect(
        contrastRatio(HeroColour.onField, field),
        greaterThanOrEqualTo(4.5),
        reason: 'white on $field',
      );
      // Marks: white bars and the dashed outline, the lime week / longest day.
      expect(contrastRatio(HeroColour.onField, field), greaterThanOrEqualTo(3));
      expect(
        contrastRatio(HeroColour.lime, field),
        greaterThanOrEqualTo(3),
        reason: 'lime on $field',
      );
      // The paused outline (white at markAlpha) and the missed stub (railAlpha,
      // decoration only) stay visible against the field.
      expect(
        contrastRatio(over(field, HeroColour.mark), field),
        greaterThanOrEqualTo(3),
      );
      expect(over(field, HeroColour.rail), isNot(field));
      // The ghost numeral behind the statement leaves white type at 4.5:1.
      expect(
        contrastRatio(HeroColour.onField, over(field, HeroColour.ghost)),
        greaterThanOrEqualTo(4.5),
        reason: 'ghost on $field',
      );
      // The selected tab: white label on the field fill.
      expect(
        contrastRatio(HeroColour.onField, field),
        greaterThanOrEqualTo(4.5),
      );
    }
  });
}
