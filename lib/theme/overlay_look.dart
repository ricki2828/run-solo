import 'package:supreme_overlay/supreme_overlay.dart';

import 'tokens.dart';
import 'typography.dart';

/// Run's look for the shared overlay package (check-in card, week strip,
/// Health Age tile). Flat colours from the Run tokens; the kind colours keep
/// clear of cyan (best / PB) and mint (faster), and the HR zone ramp.
OverlayTheme overlayThemeFor(RunSoloTokens t) => OverlayTheme(
  ink: t.inkPrimary,
  inkSecondary: t.inkSecondary,
  inkMuted: t.inkMuted,
  surface: t.bgRaised,
  surfaceSunken: t.bgSunken,
  hair: t.lineHair,
  accent: t.inkPrimary,
  onAccent: t.bgRaised,
  todayRing: t.inkPrimary,
  kindRun: t.typeGoal,
  kindGym: t.typeTrail,
  kindRaceSim: t.typeIntervals,
  kindFixed: t.semNoise,
  kindRest: t.inkMuted,
  habitGood: t.inkPrimary,
  habitMid: t.semWarn,
  habitBad: t.semSlower,
  number: RunSoloType.display44.copyWith(color: t.inkPrimary),
  title: RunSoloType.heading19.copyWith(color: t.inkPrimary),
  body: RunSoloType.body15.copyWith(color: t.inkPrimary),
  label: RunSoloType.label13.copyWith(color: t.inkSecondary),
  micro: RunSoloType.micro11.copyWith(color: t.inkSecondary),
);
