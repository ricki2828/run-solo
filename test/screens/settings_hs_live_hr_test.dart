import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/health_app.dart';
import 'package:run_solo/screens/settings_screen.dart';

import '../helpers.dart';

/// Settings → "Use Health Supreme for strap HR": hidden unless Health Supreme
/// is installed and verified; the choice goes to the native recorder setting.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(HealthApp.channel, null));

  testWidgets('hidden when Health Supreme is not available', (tester) async {
    messenger.setMockMethodCallHandler(HealthApp.channel, (call) async {
      if (call.method == 'liveHrState') {
        return {'available': false, 'enabled': false, 'override': null};
      }
      return null;
    });
    await pumpApp(tester, fakeServices(), home: SettingsScreen(now: now));
    await pumpTimes(tester, 4);
    expect(find.byKey(const ValueKey('switch-$kHsLiveHrLabel')), findsNothing);
  });

  testWidgets('shown on, and switching it off is written natively', (
    tester,
  ) async {
    var enabled = true;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(HealthApp.channel, (call) async {
      calls.add(call);
      if (call.method == 'liveHrState') {
        return {'available': true, 'enabled': enabled, 'override': null};
      }
      if (call.method == 'setLiveHrOverride') enabled = call.arguments as bool;
      return null;
    });
    await pumpApp(tester, fakeServices(), home: SettingsScreen(now: now));
    await pumpTimes(tester, 4);
    final toggle = find.byKey(const ValueKey('switch-$kHsLiveHrLabel'));
    await scrollTo(tester, toggle);
    expect(tester.widget<Switch>(toggle).value, isTrue);

    await tester.tap(toggle);
    await pumpTimes(tester, 4);
    expect(
      calls.where((c) => c.method == 'setLiveHrOverride').single.arguments,
      false,
    );
    expect(tester.widget<Switch>(toggle).value, isFalse);
  });
}
