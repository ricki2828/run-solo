import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supreme_kit/supreme_kit.dart';

import 'support/kit.dart';
import 'support/scenes.dart';

/// Every icon on its three surfaces, and every piece at rest at text scale
/// 1.0 and 1.3. The PNGs come from CI, like the app's.
void main() {
  const shot = ValueKey('shot');

  Future<void> golden(WidgetTester tester, String name) async {
    expect(
      File('test/goldens/$name.png').existsSync() || autoUpdateGoldenFiles,
      isTrue,
      reason: 'golden $name.png missing: commit it from CI',
    );
    await expectLater(find.byKey(shot), matchesGoldenFile('goldens/$name.png'));
  }

  group('icon sheet', () {
    const surfaces = [
      ('paper', paper, ink),
      ('run_blue', runBlue, Color(0xFFFFFFFF)),
      ('gym_pink', gymPink, gymInk),
    ];
    const cell = Size(224, 112);
    const across = 4;
    for (final (name, color, line) in surfaces) {
      testWidgets(name, (tester) async {
        final rows = (LaneIcons.values.length / across).ceil();
        final size = Size(cell.width * across, cell.height * rows);
        setView(tester, size);
        await tester.pumpWidget(
          host(
            RepaintBoundary(
              key: shot,
              child: ColoredBox(
                color: color,
                child: Wrap(
                  children: [
                    for (final icon in LaneIcons.values)
                      SizedBox.fromSize(
                        size: cell,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            for (final px in const [16.0, 24.0, 32.0, 96.0])
                              Padding(
                                padding: const EdgeInsets.all(4),
                                child: LaneIcon(icon, size: px, color: line),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            width: size.width,
          ),
        );
        for (final icon in LaneIcons.values) {
          expect(
            find.byWidgetPredicate((w) => w is LaneIcon && w.icon == icon),
            findsNWidgets(4),
            reason: icon.name,
          );
        }
        await golden(tester, 'icon_sheet_$name');
      });
    }

    testWidgets('on, and the spot drawing', (tester) async {
      setView(tester, const Size(328, 420));
      await tester.pumpWidget(
        host(
          RepaintBoundary(
            key: shot,
            child: ColoredBox(
              color: paper,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Wrap(
                    children: [
                      for (final (icon, _) in approved)
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: LaneIcon(
                            icon,
                            size: 40,
                            color: ink,
                            accent: runBlue,
                            on: true,
                          ),
                        ),
                    ],
                  ),
                  LaneIcon(
                    LaneIcons.spot,
                    size: 120,
                    color: ink,
                    zoneColors: runLook.zones,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.byType(LaneIcon), findsNWidgets(approved.length + 1));
      await golden(tester, 'icon_sheet_on');
    });
  });

  for (final pieces in [false, true]) {
    final name = pieces ? 'gallery_pieces' : 'gallery_icons';
    testWidgets(name, (tester) async {
      await loadAppFonts();
      recordHaptics();
      // The icons as the page opens; the pieces all the way down.
      setView(tester, Size(360, pieces ? 2700 : 740));
      await tester.pumpWidget(
        host(
          RepaintBoundary(
            key: shot,
            child: LaneKitGallery(look: runLook, showPieces: pieces),
          ),
          width: 360,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(pieces ? 'Empty screen' : 'Show selected'),
        findsOneWidget,
      );
      await golden(tester, name);
    });
  }

  group('settled', () {
    Widget rest({bool over = false}) => RestClock(
      remaining: Duration(seconds: over ? 0 : 60),
      total: const Duration(seconds: 90),
      text: over ? '0:00' : '1:00',
      over: over,
      look: gymLook,
    );
    // name: what it sits on, the widget, and words that prove it is there.
    final pieces = <String, (Color, Widget, String)>{
      'lane_pressable': (
        gymPink,
        LanePressable(
          onTap: () {},
          color: ink,
          lapColors: const [gymPink, gymAccent],
          child: Text('DONE', style: gymLook.displayAt(30, Colors.white)),
        ),
        'DONE',
      ),
      'lane_stepper': (
        Colors.white,
        LaneStepper(
          value: '26',
          unit: 'KG',
          onMinus: () {},
          onPlus: () {},
          look: runLook,
        ),
        '26',
      ),
      'set_pips': (
        gymPink,
        SizedBox(height: 420, child: gymSet(SetPipState.logged)),
        'DUMBBELL BENCH PRESS',
      ),
      'set_pip_now': (
        gymPink,
        SetPip(number: 3, state: SetPipState.now, look: gymLook),
        '3',
      ),
      'set_pip_states': (Colors.white, pipStates(slim: false), 'just logged'),
      'set_pip_slim': (gymPink, pipStates(slim: true), 'just logged'),
      'rest_clock': (gymPink, rest(), '1:00'),
      'rest_clock_over': (gymPink, rest(over: true), 'NEXT SET'),
      'click_number': (
        Colors.white,
        ClickNumber('4:45', style: runLook.displayAt(96)),
        '4:45',
      ),
      'lane_tab_bar': (
        paper,
        LaneTabBar(tabs: demoTabs, index: 1, onSelect: (_) {}, look: runLook),
        'History',
      ),
      'lane_toggle': (
        Colors.white,
        LaneToggle(
          label: 'Voice cues',
          value: true,
          onChanged: (_) {},
          look: runLook,
        ),
        'Voice cues',
      ),
      'zone_wipe': (
        paper,
        SizedBox(
          height: 200,
          child: ZoneWipe(
            color: runLook.zones[3],
            radius: 24,
            child: Center(child: Text('163', style: runLook.displayAt(64))),
          ),
        ),
        '163',
      ),
      'best_moment': (paper, bestCard(), 'was 22 kg x 10 on 8 Dec'),
      'best_moment_compact': (
        paper,
        bestCard(compact: true),
        'was 22 kg x 10 on 8 Dec',
      ),
      'empty_state': (Colors.white, emptyRuns(), 'No runs yet'),
    };
    for (final entry in pieces.entries) {
      for (final scale in [1.0, 1.3]) {
        final name = '${entry.key}_${scale == 1 ? '1_0' : '1_3'}';
        testWidgets(name, (tester) async {
          await loadAppFonts();
          recordHaptics();
          setView(tester, const Size(360, 640));
          final (color, piece, words) = entry.value;
          await tester.pumpWidget(
            host(
              RepaintBoundary(
                key: shot,
                child: ColoredBox(
                  color: color,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Align(
                      alignment: Alignment.topLeft,
                      heightFactor: 1,
                      child: piece,
                    ),
                  ),
                ),
              ),
              width: 360,
              scale: scale,
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text(words), findsOneWidget);
          await golden(tester, name);
        });
      }
    }
  });
}
