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
      expect(kOverlayBlurb, contains('until you delete them.'));
      expect(kOverlayBlurb, contains('While this is on, your coach (Claude)'));
      expect(find.text(kOverlayBlurb), findsOneWidget);
      // The age and sex sub-switch only shows once the overlay is on.
      expect(
        find.byKey(const ValueKey('companion-overlay-agesex-switch')),
        findsNothing,
      );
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

  testWidgets('off: asks first, says the data stays; Keep it on does nothing', (
    tester,
  ) async {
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
    expect(find.textContaining('stays private on your server'), findsOneWidget);
    expect(kOverlayOffBody.toLowerCase(), isNot(contains('delete')));
    await tester.tap(
      find.byKey(const ValueKey('companion-overlay-off-cancel')),
    );
    await pumpTimes(tester, 4);
    expect(current!.server.to('POST', '/v1/overlay/off'), isEmpty);
    expect(current!.host.on, isTrue);
  });

  testWidgets('off: confirm switches off and deletes nothing', (tester) async {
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
    expect(current!.server.to('POST', '/v1/overlay/off'), hasLength(1));
    expect(current!.server.seen.where((r) => r.method == 'DELETE'), isEmpty);
    expect(current!.host.on, isFalse);
    expect(sw(tester).value, isFalse);
  });

  testWidgets('delete: its own button, on offer switched off, asks first', (
    tester,
  ) async {
    await open(tester);
    const button = ValueKey('companion-overlay-delete');
    await scrollTo(tester, find.byKey(button));
    expect(sw(tester).value, isFalse);
    expect(find.text(kOverlayDeleteBlurb), findsOneWidget);
    Future<void> press(String which) async {
      await tester.tap(find.byKey(button));
      await pumpTimes(tester, 4);
      expect(find.text(kOverlayDeleteBody), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('companion-overlay-delete-$which')));
      await pumpTimes(tester, 4);
    }

    current!.http.offline = true;
    await press('confirm');
    const problem = ValueKey('companion-overlay-problem');
    await settle(tester, () => find.byKey(problem).evaluate().isNotEmpty);
    expect(find.byKey(problem), findsOneWidget); // under the button
    current!.http.offline = false;
    await press('cancel');
    expect(current!.server.to('DELETE', '/v1/overlay/data'), isEmpty);
    await press('confirm');
    await settle(
      tester,
      () => current!.server.to('DELETE', '/v1/overlay/data').isNotEmpty,
    );
    expect(current!.server.to('DELETE', '/v1/overlay/data'), hasLength(1));
    expect(find.text(kOverlayDeleted), findsOneWidget);
  });

  testWidgets('never says the H-word anywhere in the copy', (tester) async {
    for (final s in [
      kOverlayBlurb,
      kOverlayOffBody,
      kOverlayOffTitle,
      kOverlayDeleteBody,
      kOverlayAgeSexBlurb,
    ]) {
      expect(s.toLowerCase(), isNot(contains('hyrox')));
    }
  });
}
