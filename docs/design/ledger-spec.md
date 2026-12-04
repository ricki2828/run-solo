# Ledger design spec (shared: Run Supreme, Gym Supreme, Health Supreme)

Version 1, 3 Dec 2026. This file is byte-identical in all three repos. Change it in one place, then copy it to the other two in the same week.

Ledger in one line: a near-black canvas, borderless dark cards, ONE pastel hero tile per screen, condensed display numerals, uppercase kickers, tabular display numerals, and quick 270 ms motion. Colour carries data (zones, deltas); everything else is greyscale.

## 1. Colour tokens

### Surfaces and text
| Token | Hex | Use |
|---|---|---|
| `bg` | `#0D0F13` | Screen canvas. |
| `card` | `#161921` | Every card. No outline, no shadow. |
| `card2` | `#1E222D` | Raised or pressed element inside a card: stepper wells, secondary buttons, segmented-control track, chips. |
| `divider` | `#2A2F3B` | 1 px row dividers inside a card. Decorative only, never text. |
| `text` | `#F3F5F8` | Titles, numerals, row labels. |
| `text2` | `#B4BAC7` | Secondary text: row values, sub-lines, units. |
| `text3` | `#8C93A4` | Tertiary text: kickers, timestamps, captions. |
| `success` | `#5CE092` | Positive deltas, "Connected", Done chips. |
| `warning` | `#D9A21B` | Stale data, "rough" estimates. Same hex as zone 3. |
| `error` | `#FF6B6B` | Errors, destructive actions. |

Neon's mockups used `#586073` for faint text. It is dropped: 2.79:1 on `card` fails AA.

### Contrast (WCAG 2.1; AA = 4.5:1 for body text, 3:1 for text 24 px+ or bold 18.7 px+ and for graphics)
| Text | on `bg` | on `card` | on `card2` |
|---|---|---|---|
| `text` | 17.56 | 16.09 | 14.55 |
| `text2` | 9.85 | 9.03 | 8.16 |
| `text3` | 6.23 | 5.71 | 5.16 |
| `success` | 11.45 | 10.49 | 9.48 |
| `warning` | 8.34 | 7.64 | 6.91 |
| `error` | 6.91 | 6.33 | 5.72 |
All pass AA for body text. `divider` (1.31:1 on `card`) is decoration only and must never carry meaning on its own.

### Pastel heroes: one per screen
Each app owns one pastel. A screen shows at most ONE hero tile, in its app's pastel. Text on a hero uses that hero's `ink` and `inkMuted`, never `text`.
| App | Token | `hero` | `ink` | `inkMuted` | ink on hero | inkMuted on hero |
|---|---|---|---|---|---|---|
| Run Supreme | `heroRun` | `#D5E0FF` (periwinkle) | `#0D111A` | `#3A4663` | 14.33 | 7.13 |
| Gym Supreme | `heroGym` | `#F6CBE0` (blush) | `#160E14` | `#5C3D4D` | 13.13 | 6.52 |
| Health Supreme | `heroHealth` | `#DFD6FA` (lavender) | `#13101D` | `#4A4068` | 13.52 | 6.80 |

Screens that carry a hero:
- Run: Home (rotating: next session, last run, lane scores, race estimates), live run (current rep), run detail (verdict).
- Gym: live set (the active set; does NOT rotate mid-set), rest (time left), post-workout summary (verdict), progress (top lift).
- Health: Today (rotating: Health Age, sleep, recovery), session detail (verdict).
Settings, history and list screens have no hero.

### Zone ramp: data only
| Zone | Hex | Label on the colour | Ratio | Graphic vs `card` |
|---|---|---|---|---|
| Z1 | `#2F6DB5` | white `#FFFFFF` | 5.28 | 3.33 |
| Z2 | `#2E9E5B` | `bg` | 5.62 | 5.15 |
| Z3 | `#D9A21B` | `bg` | 8.34 | 7.64 |
| Z4 | `#E86A1C` | `bg` | 5.95 | 5.45 |
| Z5 | `#D6283B` | white `#FFFFFF` | 4.97 | 3.54 |
Use these for heart-rate zones, intensity and any 1-5 scale (charts, bars, chips). Never as a background for a screen, card or button. Every app, every sport (hockey included), uses this ramp; no per-screen zone colours.
Exception: Run live screens (during a run): the zone ramp may fill the screen. Ricki 4-Dec.

### Workout-type colours: Gym data only (decided 3 Dec)
Gym keeps its workout-type colours, but ONLY on chips, chart bars, body-map fills and legend dots. Never as a screen, card, hero or button background: the hero stays `heroGym`. Run and Health don't use them.
| Type | Token | Hex | vs `card` | vs `card2` | Label on the colour (`bg`) |
|---|---|---|---|---|---|
| Push | `typePush` | `#FF6EC7` | 6.95 | 6.28 | 7.59 |
| Pull | `typePull` | `#6FA0FF` | 6.82 | 6.16 | 7.44 |
| Legs | `typeLegs` | `#8CFF5C` | 13.87 | 12.54 | 15.14 |
| Core | `typeCore` | `#FFB78F` | 10.39 | 9.40 | 11.35 |
| Engine | `typeEngine` | `#B866FF` | 5.34 | 4.83 | 5.83 |
Engine changes for dark: today's `#6D3FE0` is 2.88:1 on `card`, which fails even the 3:1 graphics minimum. `#B866FF` (not the lighter `#9A7CFF`) because the five types must also stay at least 90 apart in RGB from each other and from PB cyan; `#9A7CFF` was 56 from Pull. All five pass AA as text on `card` and `card2`; text on a type-coloured chip uses `bg`.

## 2. Type

### Fonts (bundled; both under the SIL Open Font License 1.1, so they can ship in the APK; keep the OFL text in assets)
- **Display: Saira Extra Condensed** 500/700/800. Numerals, screen titles, button labels. Tabular figures on (`tnum`), so timers don't jitter.
- **Body: Schibsted Grotesk** (variable). Everything else. No `tnum` in body text: Schibsted's tabular set widens `,` `.` `:` ("90 . 4 kg"). Tabular figures are for display numerals only; a number that must align or tick (timer, stat, table value) uses a display style.
Run and Gym bundle both today. Health switches from Barlow Condensed and Manrope to these two (decided 3 Dec).

### Scale (logical px, at textScale 1.0)
| Style | Font | Size / line height | Weight | Case, tracking |
|---|---|---|---|---|
| `displayXL` | Saira EC | 96 / 88 | 800 | as data |
| `displayL` | Saira EC | 64 / 60 | 800 | as data |
| `displayM` | Saira EC | 44 / 44 | 700 | as data |
| `displayS` | Saira EC | 30 / 32 | 700 | as data |
| `title` | Saira EC | 28 / 30 | 800 | UPPERCASE, 0.5 px |
| `kicker` | Schibsted | 12 / 16 | 700 | UPPERCASE, 1.2 px |
| `bodyL` | Schibsted | 17 / 24 | 600 | sentence |
| `body` | Schibsted | 15 / 21 | 400 or 600 | sentence |
| `caption` | Schibsted | 13 / 18 | 500 | sentence |
| `button` | Saira EC | 22 / 24 | 800 | UPPERCASE, 0.5 px |
Units after a numeral (`kg`, `bpm`, `/km`) use `displayS` at 45% of the numeral size, or `bodyL` in `text2`.

### At textScale 1.3
- Text grows; containers grow with it. No fixed heights on anything holding text.
- Display numerals in a hero or stat block may scale down to fit the width (Flutter `FittedBox(fit: BoxFit.scaleDown)`), never below their textScale-1.0 size, and never clip or ellipsize a number.
- Titles and button labels wrap to a second line instead of clipping. A title may ellipsize only on a list row, never in a hero.
- Kickers wrap. Rows grow taller; the value moves under the label if it no longer fits beside it.

## 3. Components

Spacing grid 4 px. Screen side padding 20 px (16 px when the screen is narrower than 380 px). Gap between cards 12 px. Card padding 18 px.

- **Card.** `card` fill, 20 px radius, no outline, no shadow. Optional kicker on top (16 px gap to content).
- **Hero tile.** App pastel fill, 24 px radius, padding 22 px. Kicker in `inkMuted`, main numeral or title in `ink`. At most one per screen. If it rotates, dots sit bottom-left (6 px, active dot a 18 px pill in `ink`, others `inkMuted` at 40%).
- **Kicker.** `kicker` style in `text3` (on a hero: `inkMuted`). One line of context, never a sentence.
- **Stat block.** Kicker, then a `displayM` numeral plus unit, then at most one `caption` line in `text2`. A delta chip (`success` or `error` text on `card2`, 8 px radius) may sit top-right.
- **Settings row.** Minimum height 56 px; label `bodyL` in `text`, left.
  - Menu row: value in `text2` plus a chevron (›) on the right; tap opens a detail sheet.
  - Toggle row: ONLY for a setting that takes effect instantly and is plain on or off.
  - Segmented row: 2-3 short options inline (e.g. km | mi).
  - No prose under a row. One short status word is allowed as the value (e.g. "Not connected ›"). Explanations, privacy notes and formulas go in the detail sheet.
  - A setting that needs something first (an account, a permission) is a menu row, never a toggle that looks live.
  - Group related rows in one card under a kicker; rows inside are split by `divider`.
- **List row.** Minimum height 60 px. Title `body` 600 in `text`, sub-line `caption` in `text2`, trailing value or chip on the right.
- **Primary button.** `text` fill, `bg` label in `button` style, minimum height 56 px, 16 px radius, full width or flexible. On a hero: `ink` fill with the hero colour as label.
- **Secondary button.** `card2` fill, `text` label, minimum height 48 px, 16 px radius.
- **Destructive.** Secondary button with an `error` label.
- **Buttons never clip.** No fixed widths on labels. At 360 px wide and textScale 1.3 a label wraps to two lines or the buttons stack vertically. (A clipped "YES, COUNT IT" shipped recently; this rule is why.)
- **One action per job.** Two buttons on a screen never do almost the same thing.
- **Navigation.** All three apps get a bottom tab bar (decided 3 Dec). Top-level destinations live in it (`bg` fill, icons plus a `caption` label, active item in `text`, others `text3`), not in corner links or full-width buttons on a content screen.

## 4. Motion

- Standard: 270 ms (260-280), ease-out `Cubic(0.22, 1, 0.36, 1)`. Screen pushes and sheets slide horizontally or up.
- Small feedback (press, toggle): 150 ms, same curve.
- Hero carousel: advances every 3 s, with dots and swipe. Touch pauses it; it resumes 5 s after the last touch. Live screens (a set or a rep in progress) never rotate.
- Bars and progress fills rise on first load: 500 ms, staggered 60 ms per bar.
- Reduce motion (Android "Remove animations"; Flutter `MediaQuery.disableAnimationsOf(context)`): no auto-rotate (first card shows, swipe and dots still work), no bar rise (final state at once), screen transitions cross-fade at 150 ms or less. Nothing loops.

## 5. Golden tests every app ships

For every screen it adds or restyles:
1. Size 360 x 800 logical px, dark (the only theme).
2. Three variants: default; textScale 1.3; reduce motion on (captures the final, still state).
3. Real fonts are loaded in the golden test setup (display, body and icon fonts). Test-font boxes in a golden are a test-setup bug, not an app bug, so fix the setup rather than reading them as broken glyphs.
4. A golden fails on any layout overflow. Nothing clips at 360 wide in any variant.
5. A screen's first Ledger goldens go to Ricki on a Decisions card before merge.

## 6. Token table (neutral format)

Each app maps these names to its own Flutter `ThemeData` / `ThemeExtension`. Names are stable; add new tokens, don't rename.

```json
{
  "version": 1,
  "color": {
    "bg": "#0D0F13", "card": "#161921", "card2": "#1E222D", "divider": "#2A2F3B",
    "text": "#F3F5F8", "text2": "#B4BAC7", "text3": "#8C93A4",
    "success": "#5CE092", "warning": "#D9A21B", "error": "#FF6B6B", "onZoneLight": "#FFFFFF"
  },
  "hero": {
    "run":    { "hero": "#D5E0FF", "ink": "#0D111A", "inkMuted": "#3A4663" },
    "gym":    { "hero": "#F6CBE0", "ink": "#160E14", "inkMuted": "#5C3D4D" },
    "health": { "hero": "#DFD6FA", "ink": "#13101D", "inkMuted": "#4A4068" }
  },
  "workoutType": {
    "push":   { "color": "#FF6EC7", "label": "#0D0F13" },
    "pull":   { "color": "#6FA0FF", "label": "#0D0F13" },
    "legs":   { "color": "#8CFF5C", "label": "#0D0F13" },
    "core":   { "color": "#FFB78F", "label": "#0D0F13" },
    "engine": { "color": "#B866FF", "label": "#0D0F13" }
  },
  "zone": {
    "z1": { "color": "#2F6DB5", "label": "#FFFFFF" },
    "z2": { "color": "#2E9E5B", "label": "#0D0F13" },
    "z3": { "color": "#D9A21B", "label": "#0D0F13" },
    "z4": { "color": "#E86A1C", "label": "#0D0F13" },
    "z5": { "color": "#D6283B", "label": "#FFFFFF" }
  },
  "font": {
    "display": { "family": "Saira Extra Condensed", "weights": [500, 700, 800], "features": ["tnum"], "licence": "OFL-1.1" },
    "body":    { "family": "Schibsted Grotesk", "variable": true, "features": [], "licence": "OFL-1.1" }
  },
  "type": {
    "displayXL": { "font": "display", "size": 96, "height": 88, "weight": 800 },
    "displayL":  { "font": "display", "size": 64, "height": 60, "weight": 800 },
    "displayM":  { "font": "display", "size": 44, "height": 44, "weight": 700 },
    "displayS":  { "font": "display", "size": 30, "height": 32, "weight": 700 },
    "title":     { "font": "display", "size": 28, "height": 30, "weight": 800, "upper": true, "tracking": 0.5 },
    "kicker":    { "font": "body", "size": 12, "height": 16, "weight": 700, "upper": true, "tracking": 1.2 },
    "bodyL":     { "font": "body", "size": 17, "height": 24, "weight": 600 },
    "body":      { "font": "body", "size": 15, "height": 21, "weight": 400 },
    "caption":   { "font": "body", "size": 13, "height": 18, "weight": 500 },
    "button":    { "font": "display", "size": 22, "height": 24, "weight": 800, "upper": true, "tracking": 0.5 }
  },
  "radius": { "card": 20, "hero": 24, "button": 16, "chip": 8 },
  "space": { "grid": 4, "screenSide": 20, "screenSideNarrow": 16, "narrowBelow": 380, "cardGap": 12, "cardPad": 18, "heroPad": 22 },
  "size": { "rowMin": 56, "listRowMin": 60, "primaryButtonMin": 56, "secondaryButtonMin": 48 },
  "motion": {
    "standardMs": 270, "feedbackMs": 150, "curve": [0.22, 1, 0.36, 1],
    "heroAdvanceMs": 3000, "heroResumeAfterTouchMs": 5000,
    "barRiseMs": 500, "barStaggerMs": 60, "reduceMotionFadeMs": 150
  },
  "golden": { "width": 360, "height": 800, "variants": ["default", "textScale1.3", "reduceMotion"] }
}
```

## 7. Review findings each app must fix

From the 3 Dec design review. One line each; tick them off in the app's redesign PRs.

### Run Supreme
- R0 The bottom tab bar stays visible on every top-level screen (today it vanishes on some views).
- R1 Settings: no fake toggles; an unconnected sync is a menu row ("Not connected ›"); Share file gets a chevron; group rows (Birth year next to Sex).
- R2 Remove prose: HR-formula lecture, privacy and provider notes go to detail sheets; first-run tutorials shown once, not on every setup screen.
- R3 Home hero shows next session, last run, lane scores or race estimates, not onboarding billboards.
- R4 No full-bleed magenta or cyan headers; no duplicate heat-adjusted pace card; no near-empty route box.
- R5 Live screens keep full zone colour (Ricki 4-Dec, see the zone-ramp exception); "2:47 left" once; split alert without heavy dimming; one legend per chart.
- R6 The Ledger mock clipped "NORWEGIAN 4x4" in the hero: long session names wrap or scale down (section 2).

### Gym Supreme
- G0 Add the bottom tab bar (Today, History, Progress, Settings); Engine type colour to `#B866FF`.
- G1 One style: live set, rest, progress and post-workout move to Ledger (the dark summary screen is closest already).
- G2 Nothing clipped or colliding: kit pill behind SAVE, reorder row under Finish workout, the right-hand set rail.
- G3 Cut microcopy ("Buzz and a tone when it ends, even locked", "Starts itself. Buzzes when it ends."); merge START NOW and SKIP REST into one action.
- G4 Replace the pill-shaped body map; progress tables become cards (no repeated "under 10", no raw session strings in a box).
- G5 Diagnostics moves behind a debug entry, out of the main navigation.

### Health Supreme
- H0 Switch fonts to Saira Extra Condensed + Schibsted Grotesk.
- H1 Bottom tab bar; no full-width Activity button on Today, no lone Daybook button, no stray "go" label.
- H2 Fill the voids: Today's lower half and Sleep get real data (duration, stages if known, context) instead of blank space.
- H3 Server prompts (backfill, link, unlink, wipe) and roadmap notes move off Today and Activity into Settings.
- H4 Hockey session uses the shared zone ramp; the inferred timeline loses the apology and the sawtooth look.
- H5 No rainbow gradients (start cards); Health Age factors visible without a tap; Daybook drops the character counter and storage boilerplate.
- H6 Check the "broken glyph boxes" in the Start pills on a phone first: they are most likely the golden test font (section 5, point 3), not the app.

## Decided 3 Dec (Ricki)
1. Fonts: all three apps use Saira Extra Condensed + Schibsted Grotesk. Health switches from Barlow Condensed + Manrope.
2. Gym keeps its workout-type colours, on chips and charts only (section 1, workout-type table). Engine moves to `#B866FF` on dark for contrast.
3. All three apps get a bottom tab bar (section 3, Navigation). Gym (4-Dec, Ricki): Today, History, Progress, Settings, the same set as Run; it replaces Gym's old Today/Body/Gyms/Progress bar (body map moves into Progress, Gyms into Settings).
