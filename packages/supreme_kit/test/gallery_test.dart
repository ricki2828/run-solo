import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supreme_kit/supreme_kit.dart';

import 'support/kit.dart';

/// The page each app hangs on a hidden route: it opens still and silent, has
/// everything on it, and every replay runs to its end.
void main() {
  Widget page({bool pieces = false, bool still = false, double scale = 1}) =>
      host(
        LaneKitGallery(look: runLook, showPieces: pieces),
        width: 360,
        still: still,
        scale: scale,
      );

  testWidgets('every icon and drawing is there, by name', (tester) async {
    await loadAppFonts();
    setView(tester, const Size(360, 740));
    await tester.pumpWidget(page());
    for (final icon in LaneIcons.values) {
      expect(find.text(icon.name), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) => w is LaneIcon && w.icon == icon),
        findsNWidgets(3),
        reason: icon.name,
      );
    }
    for (final spot in LaneIcons.spots) {
      expect(find.text(spot.name), findsOneWidget);
    }
    await tester.tap(find.text('Show selected'));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate((w) => w is LaneIcon && w.on),
      findsNWidgets(LaneIcons.values.length * 3),
    );
    await tester.tap(find.text('Pieces'));
    await tester.pumpAndSettle();
    expect(find.text('NEW BEST'), findsOneWidget);
  });

  const names = [
    'Button',
    'Set, then rest',
    'Tabs',
    'Zone change',
    'A real best',
    'Stepper',
    'Switch',
    'Empty screen',
  ];

  for (final still in [false, true]) {
    testWidgets('every piece replays and settles, still: $still', (
      tester,
    ) async {
      await loadAppFonts();
      final haptics = recordHaptics();
      setView(tester, const Size(360, 740));
      await tester.pumpWidget(page(pieces: true, still: still));
      await tester.pumpAndSettle();
      expect(haptics, isEmpty, reason: 'opening the page buzzed');
      for (final name in names) {
        final replay = find.byWidgetPredicate(
          (w) => w is LanePressable && w.semanticLabel == 'Replay $name',
        );
        await tester.ensureVisible(replay);
        await tester.pump();
        for (var i = 0; i < 2; i++) {
          await tester.tap(replay);
          await tester.pumpAndSettle();
        }
      }
      expect(find.text('NEXT SET'), findsOneWidget);
      expect(find.text('163'), findsOneWidget);
      expect(find.text('24'), findsOneWidget);
      expect(find.text('26'), findsOneWidget);
      // Two rests (three ticks and over) and two bests.
      expect(haptics.where((h) => h == SupremeHaptic.countdown), hasLength(6));
      expect(haptics.where((h) => h == SupremeHaptic.boundary), hasLength(4));
    });
  }

  testWidgets('large text fits', (tester) async {
    await loadAppFonts();
    setView(tester, const Size(360, 740));
    await tester.pumpWidget(page(pieces: true, scale: 2));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(page(scale: 2));
    await tester.pumpAndSettle();
  });
}
