# Ledger spec v2: LIGHT (DRAFT, 9-Dec-2026)

Status: DRAFT in ~/ai/plans only. Not copied into any repo. Supersedes the dark theme of `docs/design/ledger-spec.md` v1 (3-Dec) per Ricki, brief b_fd9b9cf4170a E1 ("light in all three apps"). Everything in v1 that this file does not mention is unchanged: fonts, type scale, components, motion, navigation, per-app review findings. When approved, it replaces v1 in all three repos in the same week (byte-identical, check with `git rev-parse <sha>:docs/design/ledger-spec.md`).
Contrast ratios below were computed with the WCAG 2.1 formula on 9-Dec (script kept at ~/.cache/claude-tmp/fitness-unify/cr.py). Not yet checked in a rendered golden.

Changed 29-Dec-2026 (design review, card b_3e1cd2bc00d8): warm-stone `bg`, `card2`, `divider`, `text` as already shipped in Run and Health; Push `#C41E83`; `success` one step darker (the old green is 4.45 on the warm `card2`); hero radius 28 in Gym. The Run and Health copies of this file still hold the old values.

## 1. Surfaces and text (replaces v1 section 1 "Surfaces and text")
| Token | Hex | Use |
|---|---|---|
| `bg` | `#F6F6F2` | Screen canvas (warm off-white). |
| `card` | `#FFFFFF` | Every card. No outline. Soft shadow (below). |
| `card2` | `#ECEAE2` | Wells, secondary buttons, segmented track, chips. |
| `divider` | `#E2DFD6` | 1 px row dividers inside a card. Decoration only. |
| `text` | `#111317` | Titles, numerals, labels. |
| `text2` | `#4A4F5C` | Secondary text. |
| `text3` | `#626878` | Kickers, captions. (v1-style `#6A7080` fails on `card2`: 4.23.) |
| `success` | `#1A7842` | Positive deltas, Done chips. |
| `warning` | `#8A6100` | Stale data, "rough" estimates. |
| `error` | `#C42B2B` | Errors, destructive actions. |
`shadowCard`: `0 1 3 rgba(17,19,23,.08), 0 6 16 rgba(17,19,23,.04)`. Needed because white on `bg` is only 1.08:1; v1's "no shadow" rule was for dark.

| Text | on `bg` | on `card` | on `card2` |
|---|---|---|---|
| `text` | 17.16 | 18.59 | 15.44 |
| `text2` | 7.56 | 8.19 | 6.80 |
| `text3` | 5.14 | 5.57 | 4.62 |
| `success` | 5.09 | 5.51 | 4.58 |
| `warning` | 5.11 | 5.54 | 4.60 |
| `error` | 5.20 | 5.63 | 4.68 |
All pass AA 4.5.

## 2. Pastel heroes: unchanged hexes
Same `hero`, `ink`, `inkMuted` per app (ink on hero 13.1-14.3, inkMuted 6.5-7.1). Heroes are only 1.2-1.3:1 against `bg`, so a hero reads by its shape and ink, not edge contrast; it keeps its 24 px radius and gets `shadowCard`. One hero per screen as before.

## 3. Zone ramp: data only
Same ramp, one hex changes. Z3 yellow fails 3:1 as a graphic on white (2.30), so on light:
| Zone | Hex | Graphic vs `card` | Label on the colour |
|---|---|---|---|
| Z1 | `#2F6DB5` | 5.28 | white |
| Z2 | `#2E9E5B` | 3.41 | `text` (5.31) |
| Z3 | `#BE8500` (was `#D9A21B`) | 3.21 | `text` (5.64) |
| Z4 | `#E86A1C` | 3.23 | `text` (5.61) |
| Z5 | `#D6283B` | 4.97 | white |
Rule kept: green low, red high, Z1 blue ... Z5 red, everywhere. Z3 is a deeper gold on light; it is still read as yellow. **Run live screens** keep the full-zone-colour flood (Ricki 4-Dec); labels on the flood use the table above. Not yet seen on a rendered light live screen.

## 4. Gym workout-type colours: data only, dots not fills
The dark neon set fails on white (Legs 1.27). Light set, graphic vs `card`:
| Type | Hex | vs `card` | vs `card2` |
|---|---|---|---|
| Push | `#C41E83` | 5.44 | 4.52 |
| Pull | `#2F6BDB` | 4.94 | 4.11 |
| Legs | `#2E8F1F` | 4.15 | 3.44 |
| Core | `#D9702E` | 3.33 | 2.76 |
| Engine | `#7A35CC` | 6.54 | 5.43 |
A type chip on light is `card2` fill + `text` label + a 10 px dot in the type colour (avoids label-contrast problems). Chart bars and body-map fills use the hex directly. Core is 2.76 on `card2`: do not place a Core bar on `card2`. To verify in a golden: types stay at least 90 apart in RGB from each other and from the PB colour (not computed).

## 5. Data colours for the combined score (Health Supreme Today)
Component colours: Recovery violet, Training lime, Strength magenta, Body ice, Fuel amber. Fills may use the bright hex; as TEXT on `card` use the dark variant:
| Part | Fill | Text variant | Text on `card` |
|---|---|---|---|
| Recovery | `#B79CFF` | `#7A5FD6` | 4.73 |
| Training | `#C6F24E` | `#557800` | 5.16 |
| Strength | `#FF6FB5` | `#D1357F` | 4.64 |
| Body | `#6FD6FF` | `#12799F` | 4.93 |
| Fuel | `#FFC857` | `#8A6100` | 5.54 |
On `card2` use `text`, not the variant (lime 4.41, ice 4.21 fail there).

## 6. Photo tiles (new)
For Today's workout and weekly strength cards (Ricki: photos wanted; free stock, no faces or logos).
- 24 px radius, `shadowCard`. Text over a photo sits on a scrim: `#111317` at 65% or more under the text area, white text (5.74:1 worst case over pure white). Never text straight on a photo.
- Photos bundled as WebP, at most 150 KB each, a handful in total; one per screen at most. Licence and source recorded in `assets/photos/CREDITS.md`. Photos are decoration: if one fails to load the tile falls back to the app's pastel hero colour.

## 7. System UI and goldens
- Status bar and navigation bar icons dark, bar colour `bg`.
- Splash: Run's splash is already light (`#FBFBF9`); keep it. Launcher icons unchanged.
- Goldens: 360 x 800, light, same three variants (default, textScale 1.3, reduce motion). A golden fails on any overflow. v1's section 5 otherwise applies, with "dark (the only theme)" replaced by "light (the only theme)".
- Dark: removed from the apps. v1 stays in git history as the rollback. No theme switch (one theme, as v1).

## 8. What this changes outside the spec
- Run #469 (dark theme) and the dark Ledger Home/Settings/tab bar, Gym D/#105/#106/#107/#108, Health #19/#20/#21..#26 all carry dark tokens: each app needs one theme-only PR that swaps tokens, then a golden regeneration (all goldens change). Estimate in the card; not started.
- Contact sheet of every changed golden goes to Ricki before an APK reaches his phone (v1 5.5 / 3-Dec rule).
- Bright data colours look weaker on white: charts in the mock-ups use the fill hexes on `card`; heavy chart areas should be checked on a rendered golden.

## 9. Not verified
Rendered goldens in light; RGB spacing of the new type colours; the Run live-screen flood on light; whether Health Supreme's own widgets have hard-coded dark values (not grepped).
