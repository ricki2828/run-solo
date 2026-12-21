import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/state/deep_link_guard.dart';

void main() {
  group('deepLinkBlocked', () {
    test('every recorder state but idle blocks', () {
      for (final s in RecorderState.values) {
        expect(
          deepLinkBlocked(state: s, routeNames: const ['/']),
          s != RecorderState.idle,
          reason: '$s',
        );
      }
    });

    test('a neutral stack is open to links', () {
      expect(
        deepLinkBlocked(
          state: RecorderState.idle,
          routeNames: const ['/', Routes.start, Routes.settings, null],
        ),
        isFalse,
      );
    });

    test('recording, verdict and lap-fix screens anywhere block', () {
      for (final name in [
        Routes.recording,
        Routes.verdict,
        Routes.verdictJustFinished,
        Routes.fixLaps,
      ]) {
        // Under an unnamed Moment and a run detail, as after a finished run.
        expect(
          deepLinkBlocked(
            state: RecorderState.idle,
            routeNames: ['/', name, Routes.runDetail, null],
          ),
          isTrue,
          reason: name,
        );
      }
    });
  });

  testWidgets('the observer tracks pushes, pops, replaces and removals', (
    tester,
  ) async {
    final obs = RouteStackObserver();
    final key = GlobalKey<NavigatorState>();
    Route<void> page(String? name) => MaterialPageRoute<void>(
      settings: RouteSettings(name: name),
      builder: (_) => const SizedBox(),
    );
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: key,
        navigatorObservers: [obs],
        home: const SizedBox(),
      ),
    );
    final nav = key.currentState!;
    expect(obs.namesOf(nav), ['/']);
    unawaited(nav.push(page(Routes.verdict)));
    unawaited(nav.push(page(null)));
    await tester.pumpAndSettle();
    expect(obs.namesOf(nav), ['/', Routes.verdict, null]);
    nav.pop();
    await tester.pumpAndSettle();
    expect(obs.namesOf(nav), ['/', Routes.verdict]);
    unawaited(nav.pushReplacement(page(Routes.settings)));
    await tester.pumpAndSettle();
    expect(obs.namesOf(nav), ['/', Routes.settings]);
    unawaited(nav.pushAndRemoveUntil(page(Routes.start), (r) => r.isFirst));
    await tester.pumpAndSettle();
    expect(obs.namesOf(nav), ['/', Routes.start]);
  });
}
