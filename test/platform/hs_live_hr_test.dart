import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/health_app.dart';
import 'package:run_solo/platform/hs_live_hr.dart';

/// The toggle's window onto the native setting (`live_hr_v1`): strict shape,
/// and every failure means "not available" (the setting is hidden).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void mock(Future<Object?> Function(MethodCall call)? handler) =>
      messenger.setMockMethodCallHandler(HealthApp.channel, handler);

  tearDown(() => mock(null));

  group('fromReply', () {
    test('available and enabled', () {
      final s = HsLiveHrState.fromReply({'available': true, 'enabled': true});
      expect(s.available, isTrue);
      expect(s.enabled, isTrue);
    });

    test('the user switched it off', () {
      final s = HsLiveHrState.fromReply({'available': true, 'enabled': false});
      expect(s.available, isTrue);
      expect(s.enabled, isFalse);
    });

    test('never enabled when not available', () {
      final s = HsLiveHrState.fromReply({'available': false, 'enabled': true});
      expect(s.available, isFalse);
      expect(s.enabled, isFalse);
    });

    test('wrong shapes are unavailable', () {
      for (final bad in <Object?>[
        null,
        'yes',
        <Object?, Object?>{},
        {'available': 1, 'enabled': true},
        {'available': true, 'enabled': 'true'},
        {'enabled': true},
      ]) {
        final s = HsLiveHrState.fromReply(bad);
        expect(s.available, isFalse, reason: '$bad');
        expect(s.enabled, isFalse, reason: '$bad');
      }
    });
  });

  group('channel', () {
    test('no plugin: unavailable, set is quiet', () async {
      mock(null);
      expect((await HsLiveHr.state()).available, isFalse);
      await HsLiveHr.set(false);
    });

    test('a platform error is unavailable', () async {
      mock((_) async => throw PlatformException(code: 'x'));
      expect((await HsLiveHr.state()).available, isFalse);
      await HsLiveHr.set(true);
    });

    test('state and set go through the health_app channel', () async {
      final calls = <MethodCall>[];
      mock((call) async {
        calls.add(call);
        if (call.method == 'liveHrState') {
          return {'available': true, 'enabled': true, 'override': null};
        }
        return null;
      });
      expect((await HsLiveHr.state()).enabled, isTrue);
      await HsLiveHr.set(false);
      expect(calls.map((c) => c.method), ['liveHrState', 'setLiveHrOverride']);
      expect(calls.last.arguments, false);
    });
  });
}
