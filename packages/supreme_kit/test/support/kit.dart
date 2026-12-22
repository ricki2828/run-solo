import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supreme_kit/supreme_kit.dart';

/// The apps' colours (origin/main tokens), for tests only: the kit has none.
const paper = Color(0xFFF6F6F2);
const runBlue = Color(0xFF2E6BE6);
const gymPink = Color(0xFFF6CBE0);
const gymAccent = Color(0xFFDC3693);
const ink = Color(0xFF111317);
const gymInk = Color(0xFF160E14);

const runLook = KitLook(
  ink: ink,
  inkMuted: Color(0xFF4A4F5C),
  inkQuiet: Color(0xFF626878),
  surface: Color(0xFFFFFFFF),
  onInk: Color(0xFFFFFFFF),
  accent: runBlue,
  onAccent: Color(0xFFFFFFFF),
  lapOuter: gymPink,
  lapInner: gymAccent,
  quietFill: Color(0x80FFFFFF),
  rail: Color(0x29160E14),
  toggleOff: Color(0xFF8A8D96),
  zones: [
    Color(0xFF2F6DB5),
    Color(0xFF2E9E5B),
    Color(0xFFC98A16),
    Color(0xFFE86320),
    Color(0xFFD43838),
  ],
  glint: Color(0xFFC6F442),
  display: TextStyle(
    fontFamily: 'Barlow Condensed',
    fontWeight: FontWeight.w800,
    height: 0.92,
    leadingDistribution: TextLeadingDistribution.even,
  ),
  body: TextStyle(
    fontFamily: 'Plus Jakarta Sans',
    fontWeight: FontWeight.w500,
    leadingDistribution: TextLeadingDistribution.even,
  ),
);

final gymLook = runLook.copyWith(
  ink: gymInk,
  inkMuted: const Color(0xFF5C3D4D),
  accent: gymAccent,
);

/// The twelve Ricki approved, in the prototype's order, with their names.
const approved = [
  (SupremeIcons.run, 'Run'),
  (SupremeIcons.strength, 'Strength'),
  (SupremeIcons.rest, 'Rest'),
  (SupremeIcons.pace, 'Pace'),
  (SupremeIcons.heart, 'Heart'),
  (SupremeIcons.pr, 'Best'),
  (SupremeIcons.streak, 'Streak'),
  (SupremeIcons.check, 'Done'),
  (SupremeIcons.home, 'Home'),
  (SupremeIcons.history, 'History'),
  (SupremeIcons.progress, 'Progress'),
  (SupremeIcons.settings, 'Settings'),
];

Widget host(
  Widget child, {
  bool still = false,
  double width = 328,
  double scale = 1,
  Color background = paper,
}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  home: Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        disableAnimations: still,
        textScaler: TextScaler.linear(scale),
      ),
      child: Scaffold(
        backgroundColor: background,
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: width, child: child),
        ),
      ),
    ),
  ),
);

/// Records every buzz until the test ends.
List<SupremeHaptic> recordHaptics() {
  final calls = <SupremeHaptic>[];
  final before = SupremeHaptics.sink;
  SupremeHaptics.sink = calls.add;
  addTearDown(() => SupremeHaptics.sink = before);
  return calls;
}

bool _fontsLoaded = false;

/// The app's own font files: the package has no assets, so there is no
/// manifest to read them from. A missing file throws, so a golden can never
/// be drawn in the square test font.
Future<void> loadAppFonts() async {
  if (_fontsLoaded) return;
  const fonts = {
    'Barlow Condensed': 'BarlowCondensed-ExtraBold.ttf',
    'Plus Jakarta Sans': 'PlusJakartaSans-Variable.ttf',
  };
  for (final font in fonts.entries) {
    final bytes = File('../../assets/fonts/${font.value}').readAsBytesSync();
    final loader = FontLoader(font.key)
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
  }
  _fontsLoaded = true;
}

/// A view of [size] logical pixels at 2x.
void setView(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = size * 2;
  addTearDown(tester.view.reset);
}
