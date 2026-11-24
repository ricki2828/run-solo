import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/screens/companion_screen.dart';

import '../helpers.dart';
import 'overlay_support.dart';

/// Settings > companion: the "Daily check-in & Health Age" switch.
void main() {
  OverlayRig? current;
  tearDown(() async {
    await current?.dispose();
    current = null;
  });

  Future<void> open(WidgetTester tester, {FakeOverlayServer? server}) async {
    await tester.runAsync(() async {
      current = await overlayRig(server: server, memoryStore: true);
    });
    await pumpApp(
      tester,
      fakeServices(companion: current!.companion, overlay: current!.host),
      home: const CompanionScreen(),
    );
    await pumpTimes(tester, 6);
  }

  Future<void> settle(WidgetTester tester, bool Function() done) async {
    await tester.runAsync(() async {
      for (var i = 0; i < 50 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await pumpTimes(tester, 6);
  }

  const key = ValueKey('companion-overlay-switch');
  Switch sw(WidgetTester t) => t.widget<Switch>(find.byKey(key));

  testWidgets('no switch unless the server offers the overlay', (tester) async {
    await open(tester, server: FakeOverlayServer(offered: false));
    expect(find.byKey(key), findsNothing);
    expect(find.text('Daily check-in & Health Age'), findsNothing);
  });

  testWidgets(
    'offered: starts off, says where the answers live and who sees them',
    (tester) async {
      await open(tester);
      await scrollTo(tester, find.byKey(key));
      expect(find.text('Daily check-in & Health Age'), findsOneWidget);
      expect(sw(tester).value, isFalse);
      expect(current!.server.to('PUT', '/v1/overlay'), isEmpty);
      expect(kOverlayBlurb, contains('on your own server'));
      expect(
        kOverlayBlurb,
        contains('until you delete them or switch this off'),
      );
      expect(kOverlayBlurb, contains('Your coach (Claude) can see them'));
      expect(find.text(kOverlayBlurb), findsOneWidget);
      // Not shown: the age and sex sub-switch while the flag is false.
      expect(
        find.byKey(const ValueKey('companion-overlay-agesex-switch')),
        findsNothing,
      );
      expect(find.textContaining('birth year and sex'), findsNothing);
    },
  );

  testWidgets('on: PUT /v1/overlay, switch shows on', (tester) async {
    await open(tester);
    await scrollTo(tester, find.byKey(key));
    await tester.tap(find.byKey(key));
    await settle(tester, () => current!.host.on);
    expect(current!.server.to('PUT', '/v1/overlay'), hasLength(1));
    expect(sw(tester).value, isTrue);
    expect(current!.host.on, isTrue);
  });

  testWidgets(
    'off: asks first, says the habit history is deleted; Keep it on does nothing',
    (tester) async {
      await open(tester);
      await tester.runAsync(() => current!.host.setOn(true));
      await pumpTimes(tester, 4);
      await scrollTo(tester, find.byKey(key));
      expect(sw(tester).value, isTrue);
      await tester.tap(find.byKey(key));
      await pumpTimes(tester, 4);
      expect(
        find.byKey(const ValueKey('companion-overlay-off-dialog')),
        findsOneWidget,
      );
      expect(find.textContaining('habit history is deleted'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('companion-overlay-off-cancel')),
      );
      await pumpTimes(tester, 4);
      expect(current!.server.to('DELETE', '/v1/overlay'), isEmpty);
      expect(current!.host.on, isTrue);
    },
  );

  testWidgets('off: confirm sends DELETE /v1/overlay and clears it', (
    tester,
  ) async {
    await open(tester);
    await tester.runAsync(() => current!.host.setOn(true));
    await pumpTimes(tester, 4);
    await scrollTo(tester, find.byKey(key));
    await tester.tap(find.byKey(key));
    await pumpTimes(tester, 4);
    await tester.tap(
      find.byKey(const ValueKey('companion-overlay-off-confirm')),
    );
    await settle(tester, () => !current!.host.on);
    expect(current!.server.to('DELETE', '/v1/overlay'), hasLength(1));
    expect(current!.host.on, isFalse);
    expect(sw(tester).value, isFalse);
  });

  testWidgets('never says the H-word anywhere in the copy', (tester) async {
    for (final s in [
      kOverlayBlurb,
      kOverlayOffBody,
      kOverlayOffTitle,
      kOverlayAgeSexBlurb,
    ]) {
      expect(s.toLowerCase(), isNot(contains('hyrox')));
    }
  });
}
