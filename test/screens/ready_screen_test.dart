import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/app/services.dart';
import 'package:run_solo/theme/ledger_tokens.dart';
import 'package:run_solo/platform/fake_gateway.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/ready_screen.dart';
import 'package:run_solo/screens/settings_screen.dart';
import 'package:run_solo/screens/recording_screen.dart';
import 'package:run_solo/screens/start_screen.dart';
import 'package:run_solo/state/settings.dart';

import '../helpers.dart';

Future<void> openReady(
  WidgetTester tester,
  AppServices services, {
  AppSettings Function(AppSettings)? preset,
}) async {
  await pumpApp(
    tester,
    services,
    pushRoute: Routes.start,
    pushArguments: StartArgs(preset: preset, readyFirst: true),
  );
  await pumpTimes(tester, 4);
  await settleAnimations(tester);
}

/// A recorder whose countdown voice always fails (TTS missing or broken).
class _ThrowingVoiceGateway extends FakeRecorderGateway {
  _ThrowingVoiceGateway({super.now});

  @override
  Future<void> prepareCountdownVoice() async => throw StateError('no tts');

  @override
  Future<void> speakCountdownBeat(int beat) async => throw StateError('no tts');

  @override
  Future<void> stopCountdownVoice() async => throw StateError('no tts');
}

void main() {
  testWidgets('Ready names the run, the plan and the checks', (tester) async {
    final services = fakeServices(
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
      ),
    );
    await openReady(tester, services);
    expect(find.byType(ReadyScreen), findsOneWidget);
    expect(find.text('FREE RUN'), findsOneWidget);
    expect(find.text('Just run'), findsOneWidget);
    expect(find.byKey(const ValueKey('ready-gps')), findsOneWidget);
    expect(find.text('SEARCHING'), findsOneWidget);
    // The warm-up starts when Ready opens.
    final fake = services.recorder as FakeRecorderGateway;
    expect(fake.gpsProbeRunning, isTrue);
    // Without a good fix START still works, with a warning.
    expect(find.text('Starting without a good GPS fix'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('ready-start')))
          .onPressed,
      isNotNull,
    );
    expect(find.text('NONE'), findsOneWidget);
  });

  testWidgets('a good fix clears the warning and says GOOD', (tester) async {
    final services = fakeServices(
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
        strap: SavedStrap(address: 'X', name: 'Polar H10'),
      ),
      ble: FakeBleGateway()
        ..connected = true
        ..lastHr = 61,
    );
    await openReady(tester, services);
    (services.recorder as FakeRecorderGateway).emitGpsProbe(
      GpsProbeEvent(fix: true, lat: -41.3, lon: 174.8, accuracyM: 6),
    );
    await pumpTimes(tester, 3);
    expect(find.text('GOOD'), findsOneWidget);
    expect(find.text('Starting without a good GPS fix'), findsNothing);
    expect(find.text('61 BPM'), findsOneWidget);
    expect(find.text('STRAP CONNECTED'), findsOneWidget);
  });

  testWidgets('heart rate through Health shows without a strap saved here', (
    tester,
  ) async {
    final services = fakeServices(
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
      ),
      ble: FakeBleGateway()
        ..connected = true
        ..lastHr = 72,
    );
    await openReady(tester, services);
    await pumpTimes(tester, 3);
    expect(find.text('72 BPM'), findsOneWidget);
    expect(find.text('STRAP CONNECTED'), findsOneWidget);
    expect(find.text('NONE'), findsNothing);
  });

  testWidgets('a weak fix says WEAK and still warns', (tester) async {
    final services = fakeServices(
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
      ),
    );
    await openReady(tester, services);
    (services.recorder as FakeRecorderGateway).emitGpsProbe(
      GpsProbeEvent(fix: true, accuracyM: 48),
    );
    await pumpTimes(tester, 3);
    expect(find.text('WEAK'), findsOneWidget);
    expect(find.byKey(const ValueKey('ready-gps-warning')), findsOneWidget);
  });

  testWidgets('START counts 3-2-1-GO with a haptic a beat and starts at GO', (
    tester,
  ) async {
    final haptics = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add(call.arguments as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(
      recorder: fake,
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
      ),
    );
    await openReady(tester, services);
    await tester.tap(find.byKey(const ValueKey('ready-start')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('countdown-word')), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(fake.startCalls, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('2'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('1'), findsOneWidget);
    expect(fake.startCalls, isEmpty, reason: 'nothing records before GO');
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('GO'), findsOneWidget);
    await pumpTimes(tester, 4);
    expect(fake.startCalls, hasLength(1));
    // 3, 2, 1 and GO: four beats.
    expect(haptics, hasLength(4));
    expect(haptics.last, 'HapticFeedbackType.heavyImpact');
    await tester.pump(const Duration(seconds: 1));
    await pumpTimes(tester, 4);
    expect(find.byType(RecordingScreen), findsOneWidget);
  });

  testWidgets('tapping the countdown cancels back to Ready, no recording', (
    tester,
  ) async {
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(
      recorder: fake,
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
      ),
    );
    await openReady(tester, services);
    await tester.tap(find.byKey(const ValueKey('ready-start')));
    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.text('2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('countdown')));
    await pumpTimes(tester, 3);
    expect(find.byKey(const ValueKey('ready-start')), findsOneWidget);
    // The timer is gone: nothing starts later.
    await tester.pump(const Duration(seconds: 5));
    expect(fake.startCalls, isEmpty);
    expect(find.byType(ReadyScreen), findsOneWidget);
  });

  testWidgets('voice cues on: speaks 3 2 1 go, go with the recorder start', (
    tester,
  ) async {
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(
      recorder: fake,
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
        cues: true,
      ),
    );
    await openReady(tester, services);
    // Warmed up when Ready opens, before any tap.
    expect(fake.countdownVoiceCalls, ['prepare']);
    await tester.tap(find.byKey(const ValueKey('ready-start')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(fake.countdownVoiceCalls.last, 'beat:3');
    await tester.pump(const Duration(seconds: 1));
    expect(fake.countdownVoiceCalls.last, 'beat:2');
    await tester.pump(const Duration(seconds: 1));
    expect(fake.countdownVoiceCalls.last, 'beat:1');
    expect(fake.startCalls, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(fake.countdownVoiceCalls.last, 'beat:0');
    expect(
      fake.startCalls,
      hasLength(1),
      reason: 'go and the start are one tick',
    );
    expect(
      fake.countdownVoiceCalls.where((c) => c.startsWith('beat')).toList(),
      ['beat:3', 'beat:2', 'beat:1', 'beat:0'],
    );
    expect(fake.countdownVoiceCalls, isNot(contains('stop')));
    await tester.pump(const Duration(seconds: 1));
    await pumpTimes(tester, 4);
  });

  testWidgets('cancelling the countdown stops the speech, no go', (
    tester,
  ) async {
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(
      recorder: fake,
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
        cues: true,
      ),
    );
    await openReady(tester, services);
    await tester.tap(find.byKey(const ValueKey('ready-start')));
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.tap(find.byKey(const ValueKey('countdown')));
    await pumpTimes(tester, 3);
    expect(fake.countdownVoiceCalls.last, 'stop');
    final before = fake.countdownVoiceCalls.length;
    await tester.pump(const Duration(seconds: 5));
    expect(fake.countdownVoiceCalls, hasLength(before));
    expect(fake.countdownVoiceCalls, isNot(contains('beat:0')));
    expect(fake.startCalls, isEmpty);
  });

  testWidgets('voice cues off: haptics only, the voice is never called', (
    tester,
  ) async {
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(
      recorder: fake,
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
        cues: false,
      ),
    );
    await openReady(tester, services);
    await tester.tap(find.byKey(const ValueKey('ready-start')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(seconds: 3));
    await pumpTimes(tester, 4);
    expect(fake.startCalls, hasLength(1));
    expect(fake.countdownVoiceCalls, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    await pumpTimes(tester, 4);
  });

  testWidgets('a failing voice call is swallowed: countdown still runs', (
    tester,
  ) async {
    final fake = _ThrowingVoiceGateway(now: now);
    final services = fakeServices(
      recorder: fake,
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
        cues: true,
      ),
    );
    await openReady(tester, services);
    await tester.tap(find.byKey(const ValueKey('ready-start')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(seconds: 3));
    await pumpTimes(tester, 4);
    expect(fake.startCalls, hasLength(1));
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 1));
    await pumpTimes(tester, 4);
  });

  testWidgets('countdown Off starts on the tap', (tester) async {
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(
      recorder: fake,
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
        countdownSeconds: 0,
      ),
    );
    await openReady(tester, services);
    await tester.tap(find.byKey(const ValueKey('ready-start')));
    await pumpTimes(tester, 4);
    expect(fake.startCalls, hasLength(1));
    await settleAnimations(tester);
  });

  testWidgets('a 5 s countdown starts at 5', (tester) async {
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(
      recorder: fake,
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
        countdownSeconds: 5,
      ),
    );
    await openReady(tester, services);
    await tester.tap(find.byKey(const ValueKey('ready-start')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('5'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('1'), findsOneWidget);
    expect(fake.startCalls, isEmpty);
  });

  testWidgets('reduced motion: numbers only, no scale animation', (
    tester,
  ) async {
    final services = fakeServices(
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
        reducedMotion: true,
      ),
    );
    await openReady(tester, services);
    await tester.tap(find.byKey(const ValueKey('ready-start')));
    await tester.pump();
    expect(find.text('3'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('countdown')),
        matching: find.byType(TweenAnimationBuilder<double>),
      ),
      findsNothing,
    );
  });

  testWidgets('a goal run waits for a good fix before START', (tester) async {
    final services = fakeServices(
      settings: const AppSettings(onboardingDone: true, goalRun: true),
    );
    await pumpApp(tester, services, pushRoute: Routes.start);
    await pumpTimes(tester, 4);
    (services.recorder as FakeRecorderGateway).emitGpsProbe(
      GpsProbeEvent(fix: true, lat: -41.3, lon: 174.8, accuracyM: 8),
    );
    await pumpTimes(tester, 3);
    await tester.tap(find.byKey(const ValueKey('start-ready-up')));
    await pumpTimes(tester, 3);
    await settleAnimations(tester);
    expect(find.byType(ReadyScreen), findsOneWidget);
    expect(find.text('GOOD'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('ready-start')))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('a goal run: READY UP is always on, Ready START waits for GPS', (
    tester,
  ) async {
    final services = fakeServices(
      settings: const AppSettings(onboardingDone: true, goalRun: true),
    );
    await pumpApp(tester, services, pushRoute: Routes.start);
    await pumpTimes(tester, 4);
    final up = find.byKey(const ValueKey('start-ready-up'));
    expect(tester.widget<FilledButton>(up).onPressed, isNotNull);
    await tester.tap(up);
    await pumpTimes(tester, 3);
    await settleAnimations(tester);
    FilledButton start() =>
        tester.widget<FilledButton>(find.byKey(const ValueKey('ready-start')));
    expect(find.text('WAITING'), findsOneWidget);
    expect(start().onPressed, isNull);
    (services.recorder as FakeRecorderGateway).emitGpsProbe(
      GpsProbeEvent(fix: true, lat: -41.3, lon: 174.8, accuracyM: 8),
    );
    await pumpTimes(tester, 3);
    expect(start().onPressed, isNotNull);
  });

  testWidgets('a free run never waits: warning only', (tester) async {
    final services = fakeServices(
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
      ),
    );
    await openReady(tester, services);
    expect(find.text('SEARCHING'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('ready-start')))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('CHANGE on Ready opens the picker', (tester) async {
    final services = fakeServices(
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
      ),
    );
    await openReady(tester, services);
    await tester.tap(find.byKey(const ValueKey('ready-change')));
    await pumpTimes(tester, 3);
    await settleAnimations(tester);
    expect(find.byType(ReadyScreen), findsNothing);
    expect(find.byKey(const ValueKey('start-ready-up')), findsOneWidget);
  });

  testWidgets('intervals: the session shape and its words fill the middle', (
    tester,
  ) async {
    final services = fakeServices(
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.intervals,
      ),
    );
    await openReady(tester, services);
    expect(find.byKey(const ValueKey('ready-structure')), findsOneWidget);
    expect(find.byKey(const ValueKey('ready-structure-line')), findsOneWidget);
  });

  testWidgets('free: the last free run, when there is one', (tester) async {
    final services = fakeServices(
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
      ),
      runs: [
        summary(
          id: 'f1',
          start: testNow.subtract(const Duration(days: 3)),
          fourByFour: false,
          durationMs: 37 * 60 * 1000,
          distanceM: 7200,
        ),
      ],
    );
    await openReady(tester, services);
    await pumpTimes(tester, 4);
    final line = tester.widget<Text>(
      find.byKey(const ValueKey('ready-last-run')),
    );
    expect(line.data, startsWith('Last free run: 7.20 km'));
    expect(line.data, endsWith('3 days ago'));
  });

  testWidgets('free with no history shows no last-run line', (tester) async {
    final services = fakeServices(
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
      ),
    );
    await openReady(tester, services);
    expect(find.byKey(const ValueKey('ready-last-run')), findsNothing);
  });

  testWidgets('what is on: chips say so and open Settings', (tester) async {
    final services = fakeServices(
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
        autoPause: false,
      ),
    );
    await openReady(tester, services);
    expect(find.text('VOICE CUES ON'), findsOneWidget);
    expect(find.text('COUNTDOWN 3 S'), findsOneWidget);
    expect(find.text('AUTO-PAUSE OFF'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ready-on-countdown')));
    await pumpTimes(tester, 3);
    await settleAnimations(tester);
    expect(find.byType(SettingsScreen), findsOneWidget);
  });

  Future<void> openSmall(
    WidgetTester tester,
    RecordMode mode, {
    double textScale = 1,
    bool cues = true,
  }) async {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await openReady(
      tester,
      fakeServices(
        settings: AppSettings(onboardingDone: true, lastMode: mode, cues: cues),
      ),
    );
    tester.view.physicalSize = const Size(1080, 1920);
    await pumpTimes(tester, 4);
  }

  for (final mode in [RecordMode.free, RecordMode.intervals]) {
    for (final scale in [1.0, 1.3]) {
      testWidgets('360x640 at $scale: START is whole: ${mode.name}', (
        tester,
      ) async {
        await openSmall(tester, mode, textScale: scale);
        final start = find.byKey(const ValueKey('ready-start'));
        final r = tester.getRect(start);
        expect(r.top, greaterThanOrEqualTo(0));
        expect(r.bottom, lessThanOrEqualTo(640));
        // Pinned: not inside anything that could scroll it away.
        expect(
          find.ancestor(of: start, matching: find.byType(Scrollable)),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('360x640 session: default chips give way, cues off stays', (
    tester,
  ) async {
    final chip = find.byKey(const ValueKey('ready-on-voice'));
    await openSmall(tester, RecordMode.intervals);
    expect(chip, findsNothing);
    expect(find.text('READY?'), findsOneWidget);
    await openSmall(tester, RecordMode.intervals, cues: false);
    expect(find.text('VOICE CUES OFF').hitTestable(), findsOneWidget);
    expect(find.byKey(const ValueKey('ready-on-countdown')), findsNothing);
    expect(find.byKey(const ValueKey('ready-on-autopause')), findsNothing);
    expect(tester.getRect(chip).bottom, lessThanOrEqualTo(640));
    final glyph = find.byKey(const ValueKey('ready-structure'));
    final view = find
        .ancestor(of: glyph, matching: find.byType(SingleChildScrollView))
        .first;
    // The shape and the line under it: the taller chips must not cut either.
    final line = find.byKey(const ValueKey('ready-structure-line'));
    for (final f in [glyph, line]) {
      expect(
        tester.getRect(f).bottom,
        lessThanOrEqualTo(tester.getRect(view).bottom),
      );
    }
  });

  testWidgets('360x640: the whole session shape is on screen', (tester) async {
    await openSmall(tester, RecordMode.intervals);
    final glyph = find.byKey(const ValueKey('ready-structure'));
    final view = tester.getRect(
      find
          .ancestor(of: glyph, matching: find.byType(SingleChildScrollView))
          .first,
    );
    final line = find.byKey(const ValueKey('ready-structure-line'));
    for (final f in [glyph, if (line.evaluate().isNotEmpty) line]) {
      expect(tester.getRect(f).top, greaterThanOrEqualTo(view.top));
      expect(tester.getRect(f).bottom, lessThanOrEqualTo(view.bottom));
    }
  });

  for (final mode in [RecordMode.free, RecordMode.intervals]) {
    testWidgets('Ready is Ledger dark and readable as drawn: ${mode.name}', (
      tester,
    ) async {
      final services = fakeServices(
        settings: AppSettings(onboardingDone: true, lastMode: mode),
      );
      await openReady(tester, services);
      final scaffold = tester.widget<Scaffold>(
        find.descendant(
          of: find.byType(ReadyScreen),
          matching: find.byType(Scaffold),
        ),
      );
      expect(scaffold.backgroundColor, Ledger.bg);
      expect(find.byKey(const ValueKey('ready-type-dot')), findsOneWidget);
      _expectReadable(tester);
      await tester.ensureVisible(find.byKey(const ValueKey('ready-start')));
      await tester.tap(find.byKey(const ValueKey('ready-start')));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('countdown')), findsOneWidget);
      _expectReadable(tester);
      await tester.tap(find.byKey(const ValueKey('countdown')));
      await pumpTimes(tester, 3);
    });
  }
}

double _contrast(Color a, Color b) {
  final la = a.computeLuminance() + 0.05, lb = b.computeLuminance() + 0.05;
  return math.max(la, lb) / math.min(la, lb);
}

/// The colour painted behind [e]: the nearest opaque fill above it, with
/// translucent fills blended over what lies further up.
Color _backgroundBehind(Element e) {
  final fills = <Color>[];
  e.visitAncestorElements((a) {
    final w = a.widget;
    Color? c;
    if (w is Material && w.type != MaterialType.transparency) c = w.color;
    if (w is ColoredBox) c = w.color;
    if (w is DecoratedBox) {
      final d = w.decoration;
      if (d is BoxDecoration) c = d.color;
    }
    if (c != null && c.a > 0) {
      fills.add(c);
      if (c.a >= 1) return false;
    }
    return true;
  });
  var bg = Ledger.bg;
  for (final c in fills.reversed) {
    bg = Color.alphaBlend(c, bg);
  }
  return bg;
}

/// Ready's own text >= 4.5:1 and icons >= 3:1 against the fill behind each.
/// A disabled START is dimmed on purpose and left out.
void _expectReadable(WidgetTester tester) {
  final start = find.byKey(const ValueKey('ready-start'));
  final startOff =
      start.evaluate().isNotEmpty &&
      tester.widget<FilledButton>(start).onPressed == null;
  final skip = startOff
      ? find
            .descendant(of: start, matching: find.byType(RichText))
            .evaluate()
            .toSet()
      : <Element>{};
  var checked = 0;
  final bad = <String>[];
  final screen = find.byType(ReadyScreen);
  for (final el
      in find
          .descendant(of: screen, matching: find.byType(RichText))
          .evaluate()) {
    final rt = el.widget as RichText;
    final c = rt.text.style?.color;
    final text = rt.text.toPlainText().trim();
    if (c == null || text.isEmpty || skip.contains(el)) continue;
    checked++;
    final bg = _backgroundBehind(el);
    final r = _contrast(Color.alphaBlend(c, bg), bg);
    // Icons are glyphs in a RichText too: graphics need 3:1.
    final floor = rt.text.style?.fontFamily == 'MaterialIcons' ? 3.0 : 4.5;
    if (r < floor) bad.add('"$text" ${r.toStringAsFixed(2)}:1');
  }
  expect(checked, greaterThan(0));
  expect(bad, isEmpty);
}
