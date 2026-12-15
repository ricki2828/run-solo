import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/theme/hero_colour.dart';
import 'package:run_solo/theme/lanes.dart';
import 'package:run_solo/theme/ledger_tokens.dart';
import 'package:run_solo/theme/tokens.dart';
import 'package:run_solo/theme/zones.dart';

/// Record screen in colour (design A, 15-Dec-2026): the live heart-rate
/// capsule (white, ink type) and the teal finish screen. Every text pair the
/// screens draw is pinned at 4.5:1; marks at 3:1.
void main() {
  test('capsule text reads on white (ink, light warn, light grey)', () {
    const white = HeroColour.onField;
    expect(contrastRatio(Ledger.heroInk, white), greaterThanOrEqualTo(4.5));
    // "lost" and the "--" placeholder.
    expect(
      contrastRatio(NightSessionLight.semWarn, white),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      contrastRatio(NightSessionLight.inkSecondary, white),
      greaterThanOrEqualTo(4.5),
    );
    // The heart mark beside the bpm (a graphic, 3:1).
    expect(
      contrastRatio(NightSessionLight.hrZone, white),
      greaterThanOrEqualTo(3),
    );
  });

  test('the capsule is the same on every zone: it never touches zone ink', () {
    // The capsule carries its own ground, so no zone fill is under its text.
    // Edge of the capsule against each zone fill, recorded not required
    // (a container edge, not a mark): Z3 gold is the weakest at ~2.9.
    for (var z = 1; z <= HrZones.count; z++) {
      final edge = contrastRatio(HeroColour.onField, HrZones.background(z));
      expect(edge, greaterThan(2.5), reason: 'zone $z capsule edge');
    }
  });

  test('zone-body text is unchanged: Z1-Z5 foregrounds still read', () {
    for (var z = 1; z <= HrZones.count; z++) {
      final fill = HrZones.background(z);
      final fg = (z >= 2 && z <= 4) ? HrZones.floodInk : HeroColour.onField;
      expect(
        contrastRatio(fg, fill),
        greaterThanOrEqualTo(4.5),
        reason: 'zone $z body text',
      );
    }
  });

  test('finish screen: white on teal, teal on the white SAVE pill', () {
    expect(
      contrastRatio(HeroColour.onField, HeroColour.teal),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      contrastRatio(HeroColour.teal, HeroColour.onField),
      greaterThanOrEqualTo(4.5),
    );
    // The RESUME outline (white, 2 px) is a mark.
    expect(
      contrastRatio(HeroColour.onField, HeroColour.teal),
      greaterThanOrEqualTo(3),
    );
  });

  test('finish error: light-theme danger on its white card', () {
    expect(
      contrastRatio(NightSessionLight.semDanger, HeroColour.onField),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('the old finish Discard (error red on teal) would fail', () {
    // Why Discard is white and underlined: this is what it replaced.
    expect(
      contrastRatio(NightSession.semDanger, HeroColour.teal),
      lessThan(4.5),
    );
  });
}
