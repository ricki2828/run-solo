import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/platform/deep_link_channel.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/shell_screen.dart';
import 'package:run_solo/screens/start_screen.dart';
import 'package:run_solo/state/block_plan.dart';
import 'package:run_solo/state/settings.dart';

import '../helpers.dart';

/// Native tells Dart of a link while the app runs.
Future<void> sendLink(WidgetTester tester, String url) async {
  const codec = StandardMethodCodec();
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    DeepLinkChannel.channel.name,
    codec.encodeMethodCall(MethodCall('link', url)),
    (_) {},
  );
}

void main() {
  Future<void> pumpShell(WidgetTester tester) async {
    await pumpApp(
      tester,
      fakeServices(),
      home: ShellScreen(now: now, checkRecoveryOnOpen: false),
    );
    await pumpTimes(tester, 6);
  }

  testWidgets('a link opens Start pre-filled and does not start a run', (
    tester,
  ) async {
    await pumpShell(tester);
    await sendLink(tester, 'runsupreme://start?workout=easy&hr_cap=145');
    await settleAnimations(tester);
    expect(find.byType(StartScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('start-link-note')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('start-link-note'))).data,
      'Link: easy run, keep HR under 145.',
    );
  });

  testWidgets('rapid links leave one Start, showing the latest', (
    tester,
  ) async {
    await pumpShell(tester);
    await sendLink(tester, 'runsupreme://start?workout=tempo');
    await sendLink(tester, 'runsupreme://start?workout=long');
    await settleAnimations(tester);
    await settleAnimations(tester);
    expect(find.byType(StartScreen), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('start-link-note'))).data,
      'Link: long run.',
    );
  });

  testWidgets('a hostile link is ignored', (tester) async {
    await pumpShell(tester);
    await sendLink(tester, 'runsupreme://start?x=%ZZ');
    await sendLink(tester, 'runsupreme://record');
    await pumpTimes(tester, 6);
    expect(find.byType(StartScreen), findsNothing);
  });

  testWidgets('overlapping preset Starts: the newest preset wins', (
    tester,
  ) async {
    final swap = ValueNotifier<int>(1);
    final services = fakeServices(
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.intervals,
      ),
    );
    await pumpApp(
      tester,
      services,
      home: ValueListenableBuilder<int>(
        valueListenable: swap,
        builder: (_, n, _) => n == 0
            ? const SizedBox()
            : StartScreen(
                key: ValueKey(n),
                preset: n == 1
                    ? PlanStart.easyRun
                    : (s) =>
                          s.copyWith(lastMode: RecordMode.laps, goalRun: false),
              ),
      ),
    );
    await pumpTimes(tester, 8);
    expect(services.settings.settings.lastMode, RecordMode.free);
    swap.value = 2; // the old Start disposes as the new one initialises
    await settleAnimations(tester);
    expect(services.settings.settings.lastMode, RecordMode.laps);
    // Backing out of the newest without a run restores the runner's own pick,
    // not the first preset's.
    swap.value = 0;
    await settleAnimations(tester);
    expect(services.settings.settings.lastMode, RecordMode.intervals);
  });

  testWidgets('a link is dropped while a verdict is anywhere in the stack', (
    tester,
  ) async {
    await pumpShell(tester);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    // A verdict with a Moment-like unnamed route over it.
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: Routes.verdictJustFinished),
          builder: (_) => const Scaffold(body: Text('verdict')),
        ),
      ),
    );
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('moment')),
        ),
      ),
    );
    await settleAnimations(tester);
    await sendLink(tester, 'runsupreme://start?workout=easy');
    await settleAnimations(tester);
    expect(find.byType(StartScreen), findsNothing);
    expect(find.text('moment'), findsOneWidget);
  });
}
