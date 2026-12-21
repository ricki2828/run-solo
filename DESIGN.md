---
version: alpha
name: Run Supreme
description: Light, flat, numeral-led running app. Saira Extra Condensed numerals on warm off-white Ledger cards; colour is data; motion confirms.
colors:
  bg: "#F6F5F1"
  card: "#FFFFFF"
  card2: "#ECEDF1"
  divider: "#E1E3E8"
  text: "#14161B"
  text2: "#4A4F5C"
  text3: "#626878"
  success: "#1B7A44"
  warning: "#8A6100"
  error: "#C42B2B"
  hero: "#D5E0FF"
  hero-ink: "#0D111A"
  hero-ink-muted: "#3A4663"
typography:
  display:
    fontFamily: Saira Extra Condensed
    fontWeight: 800
  ui:
    fontFamily: Schibsted Grotesk
  body-17:
    fontFamily: Schibsted Grotesk
    fontSize: 17px
    fontWeight: 400
  body-15:
    fontFamily: Schibsted Grotesk
    fontSize: 15px
    fontWeight: 400
  label-13:
    fontFamily: Schibsted Grotesk
    fontSize: 13px
    fontWeight: 500
  micro-11:
    fontFamily: Schibsted Grotesk
    fontSize: 11px
    fontWeight: 500
rounded:
  card: 20px
  hero: 24px
  button: 16px
  chip: 8px
spacing:
  screen-side: 20px
  screen-side-narrow: 16px
  card-gap: 12px
  card-pad: 18px
  hero-pad: 22px
  row-min: 56px
---

<!-- Promoted from design-plans/run-supreme-design-md-draft.md (Design-10x phase 2). Hand-checked against
lib/theme/{ledger_tokens,typography,motion,theme}.dart and docs/design/ledger-spec.md; NOT run through
the @google/design.md linter. HR-zone and run-type colours, dark Aurora tokens and display sizes are
omitted on purpose (no single governing source / scaled at runtime). Do not encode the Ledger-vs-
runSoloTheme split (four tab screens vs pushed screens) as intent: spec v2 says all light screens
are Ledger. -->

## Overview
Run Supreme is a recording and progress app for runners. Everyday screens are light and calm so runners can live in it; heat and drama are reserved for moments (a verdict, a PB, the live run). Numbers are the hero.

## Colors
Cards are white on the warm `bg` and carry a soft two-layer shadow, because white on `bg` is only 1.09:1. Text tiers are `text`, `text2`, `text3`; all pass 4.5:1 on `bg`, `card` and `card2`. The one pastel is `hero`; text on it uses `hero-ink` and `hero-ink-muted`, never `text`. HR zones always run green low to red high (Z1 blue, Z2 green, Z3 yellow, Z4 orange, Z5 red) everywhere, including in-run. Each score keeps its own colour; a no-HR day uses its run-type colour, never grey.

## Themes
The app ships one theme: light (`themeMode` is forced light). Only the live record screen builds a dark theme, where a full-screen zone-colour flood carries its own foreground. Do not check or quote contrast for dark app chrome.

## Typography
Numerals and statements use `display` (Saira Extra Condensed); everything else uses `ui` (Schibsted Grotesk). Numbers are always tabular; do not enable tabular figures on prose, because Schibsted's tnum widens punctuation. Display never goes below 28 px. In-run labels never go below 16 sp for captions and 17 sp for metric labels.

## Layout
Screen side padding is `screen-side`, dropping to `screen-side-narrow` under 380 px width. Cards sit `card-gap` apart. Goldens are judged at 360 x 800 in three variants: default, text scale 1.3, reduced motion; any overflow fails.

## Elevation & Depth
Borderless cards on `bg` with the card shadow. No outlines on Ledger surfaces; selection is filled ink.

## Shapes
Cards `card`, the hero `hero`, buttons `button`, chips and tags `chip`.

## Components
Selection grammar is one: selected = filled ink fill with `card` text; unselected = `card` fill with `text2`. Primary buttons are ink-filled, 64 px tall. A secondary button is `card2` with no outline. One pastel hero per screen. Rank/PB chips are 36 dp inside a 56 dp hit area. Every tappable card, chip and tab is a `Pressable`; selection moves by one gliding pill, never by a swap.

## Motion
Motion confirms, it never decorates; nothing loops while recording. Everything that moves does so by transform or opacity on its own repaint layer, never by animating layout, blur or a large `Opacity` subtree. Every animation honours reduced motion (the OS setting and the in-app one both arrive as `disableAnimations`) and lands on the exact settled state the static design shows, so goldens judge the settled frame.

Tokens (`lib/theme/motion.dart`): durations `instant` 80, `quick` 160, `base` 240, `slow` 400, `reveal` 520, `stagger` 50 ms; curves `standard` (0.2, 0, 0, 1), `emphasized` (0.05, 0.7, 0.1, 1), `exit`; springs `tap` (mass 1, stiffness 500, damping 30) for direct manipulation and `sheet` (1, 300, 26) for sheets and glides. Open: `Ledger.standard` (270 ms) still differs from `MotionDurations.base` (240 ms); `MotionDurations` is the owner until that is settled.

Stage 4A primitives (shipped): `Pressable` (press scale 0.97 on the tap spring, selection-click haptic, keeps the no-splash theme), `GlideSelector` (one pill that glides under chips and segments; no caller at present: the pack segments are gone and the bottom nav keeps its own 220 ms pill), `RollingText` / `RollingCell` (digits roll to a new value, staggered left to right, 450 ms a digit; settled = one plain `Text`), `OdometerDistance` (live run only), `FadeTransition` for tab and hero page changes, `RepaintBoundary` round the animated number blocks.

Stage 4B payoff moments (Design-10x, phase 2):
- **Trophy flight.** On the Boards tab only, the card's PB figure flies into the board detail hero on one `Hero` tag (`board-pb-<key>`), scaled by a `FittedBox` so it is never re-laid out mid-flight, across a 320 ms fade-through route. Reduced motion: no transition, so no flight. Other entry points (verdict chips) keep the stock push.
- **Spark draw-in.** The last-8 bars on a card grow from the baseline once, left to right (320 ms a bar, 40 ms apart), painted on one repaint layer.
- **Count-ups.** The weekly story's kilometres roll up from zero and its seven day bars grow by a bottom-anchored `scaleY`; the verdict's subline delta ("22 s/km faster") holds at zero until the reveal beat, then rolls; the Boards "new best" strip rolls once. Cards on the Boards list roll only when their value changes.
- **Collapsing header.** On Home the title scales from 1.0 to 0.72 (left-anchored) over the first 64 dp of scroll, and the hero text trails the scroll at 0.15x, 12 dp at most. The slot keeps its height: nothing is laid out per scroll frame.

Cyan (the Arc) is earned: only FASTER, PB and plan-week-done. One moment per screen.

## Do's and Don'ts
- Don't use a race-bib/results-sheet look, a survey-map logbook look, or a dark Home with an ambient glow (rejected, Oct 2026).
- Don't make a 'colour only in charts' screen: light screens must still show colour at first glance.
- Don't draw interlocking rings in the logo (IOC register); the mark is five open lanes only.
