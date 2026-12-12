import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/widgets/home_b/pack_hero.dart' show PackHistogram;
import 'package:supreme_visuals/supreme_visuals.dart';

import '../helpers.dart';

/// The calm motion kit caught mid-move and at rest: a figure rolling up, the
/// pack's bars rising, the pager's dots turning. Synthetic figures only. PNGs
/// come from CI like every golden.
void main() {
  setUp(() => kMotionKitPlays = true);
  tearDown(() => kMotionKitPlays = false);

  Widget sheet(int dot) => MaterialApp(
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      backgroundColor: const Color(0xFFF4F1EA),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Odometer(
              '8,420',
              style: TextStyle(
                fontFamily: 'Plus Jakarta Sans',
                fontSize: 40,
                fontWeight: FontWeight.w700,
                color: Color(0xFF14181F),
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 4),
            const Odometer(
              '5:42 /km',
              style: TextStyle(
                fontFamily: 'Plus Jakarta Sans',
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: Color(0xFF14181F),
              ),
            ),
            const SizedBox(height: 16),
            PackHistogram(
              bins: PackHistogram.placeholder,
              youBin: 9,
              crowd: const Color(0x738A8F98),
              you: const Color(0xFF2F6BE8),
              rise: true,
            ),
            const SizedBox(height: 16),
            SettleDots(
              count: 4,
              index: dot,
              active: const Color(0xFF14181F),
              idle: const Color(0x668A8F98),
            ),
          ],
        ),
      ),
    ),
  );

  Future<void> golden(WidgetTester tester, String name) async {
    expect(
      File('test/golden/goldens/$name.png').existsSync() ||
          autoUpdateGoldenFiles,
      isTrue,
      reason: 'golden $name.png missing: commit it from CI',
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  testWidgets('motion kit: a third of the way, then at rest', (tester) async {
    await loadRunSoloFonts();
    tester.view.physicalSize = const Size(360 * 3, 360 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(sheet(0));
    // One frame for the bars to see they are in view, then a third of the way.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await golden(tester, 'motion_kit_mid');
    await tester.pumpAndSettle();
    await tester.pumpWidget(sheet(2));
    await tester.pump(const Duration(milliseconds: 90));
    await golden(tester, 'motion_kit_dots_mid');
    await tester.pumpAndSettle();
    await golden(tester, 'motion_kit_rest');
  });
}
