import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/theme/theme.dart';
import 'package:run_solo/widgets/home_hero.dart';

void main() {
  Future<void> pump(WidgetTester tester, String title, {bool still = false}) =>
      tester.pumpWidget(
        MaterialApp(
          theme: runSoloTheme(brightness: Brightness.light),
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: still),
            child: Scaffold(
              body: HomeHero(
                pages: [HeroPage(id: 'a', kicker: 'LAST RUN', title: title)],
                footer: (_) => const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );

  String shown(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const ValueKey('hero-title'))).data!;

  testWidgets('a single number counts up once, then reads as given', (
    tester,
  ) async {
    await pump(tester, '6.00 km');
    expect(shown(tester), '0.00 km');
    await tester.pump(const Duration(milliseconds: 450));
    expect(shown(tester), isNot(anyOf('0.00 km', '6.00 km')));
    await tester.pumpAndSettle();
    expect(shown(tester), '6.00 km');
  });

  testWidgets('reduced motion shows the figure at once', (tester) async {
    await pump(tester, '6.00 km', still: true);
    expect(shown(tester), '6.00 km');
  });

  testWidgets('sessions and times never count', (tester) async {
    for (final title in ['8 × 400 m', '5K 23:03', 'NORWEGIAN 4x4']) {
      await pump(tester, title);
      expect(shown(tester), title);
    }
  });

  testWidgets('turning the pages never replays the count', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: runSoloTheme(brightness: Brightness.light),
        home: Scaffold(
          body: HomeHero(
            pages: [
              HeroPage(id: 'a', kicker: 'LAST RUN', title: '6.00 km'),
              HeroPage(id: 'b', kicker: 'THIS WEEK', title: '12.5 km'),
            ],
            footer: (_) => const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> swipe(double dx) async {
      await tester.fling(
        find.byKey(const ValueKey('home-hero')),
        Offset(dx, 0),
        1000,
      );
      await tester.pumpAndSettle();
    }

    await swipe(-200);
    expect(shown(tester), '12.5 km');
    await tester.fling(
      find.byKey(const ValueKey('home-hero')),
      const Offset(200, 0),
      1000,
    );
    await tester.pump();
    expect(shown(tester), '6.00 km');
  });
}
