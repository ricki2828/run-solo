import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/transfer_gateway.dart';
import 'package:run_solo/screens/companion_screen.dart';
import 'package:run_solo/state/companion.dart';
import 'package:run_solo/state/intervals_icu.dart';

import '../helpers.dart';
import '../state/companion_test.dart' show FakeCompanionHttp, enrolNow;

/// Open-mode PR3b: the app follows the server's `coach_offer`. The OpenRouter
/// runner (wording or1) sees the D5-approved sheets and echoes or1 on Agree;
/// the operator (max1) keeps the old sheets and echoes max1; an older server
/// (no coach_offer) gets no wording at all. A runner who agreed on the old
/// wording sees "The coach has moved" once.
void main() {
  late FakeCompanionHttp http;
  late MemorySecretStore secrets;
  late FakeTransferGateway transfer;
  late CompanionController ctl;

  setUp(() {
    http = FakeCompanionHttp();
    secrets = MemorySecretStore();
    transfer = FakeTransferGateway();
    ctl = CompanionController(
      store: secrets,
      transfer: transfer,
      client: CompanionClient(baseUrl: 'https://c.test', http: http),
      pollEvery: Duration.zero,
    );
  });

  Map<String, Object?> lastConsent() =>
      http.bodyOf(http.to('PUT', '/v1/me/consent').last);

  /// The server holds [v]; [offer] is the coach_offer JSON or null (an older
  /// server); [legacy] is the old coach_available flag.
  void serverHolds(int v, {String? offer, bool legacy = false}) {
    final plain = FakeCompanionHttp();
    final o = offer == null ? '' : ',"coach_offer":$offer';
    http.handler = (r) => r.method == 'GET' && r.uri.path == '/v1/me'
        ? CompanionReply(
            200,
            '{"profile":{"checkin_consent":$v,"coach_available":$legacy$o,'
            '"coach_link":"https://t.me/RSBot"}}',
          )
        : plain.defaultReply(r);
  }

  Future<void> open(WidgetTester tester) async {
    await tester.runAsync(() => enrolNow(ctl));
    await pumpApp(
      tester,
      fakeServices(companion: ctl, transfer: transfer),
      home: const CompanionScreen(),
    );
    tester.view.physicalSize = const Size(1080, 640 * 3);
    await pumpTimes(tester, 8);
  }

  const or1 = '{"available":true,"wording":"or1","reask":false}';
  const or1Reask = '{"available":true,"wording":"or1","reask":true}';
  const max1 = '{"available":true,"wording":"max1","reask":false}';

  test('the new words carry no em dashes and keep the D5 facts', () {
    for (final s in [
      kCompanionCoachWhoOr,
      kCompanionCoachHowMuch,
      kCompanionMemoryWhoOr,
      kCompanionReaskLead,
      kCompanionReaskChanges,
      kCompanionReaskStays,
      kCompanionReaskUntil,
      kCompanionCheckinsOr,
      kCompanionReconsentWhoOr,
      kCompanionCoachSentOr,
      kCompanionCoachBodyOr,
      kCompanionWhere,
      kCompanionConsentWho,
    ]) {
      expect(s, isNot(contains('—')));
    }
    expect(kCompanionCoachWhoOr, contains('Zero data retention'));
    // Web search is off for OpenRouter runners (PR3a2): the sheet must not offer it.
    expect(kCompanionCoachWhoOr, isNot(contains('search')));
    expect(kCompanionCoachHowMuch, contains('30 messages a day'));
    expect(kCompanionMemoryWhoOr, isNot(contains('subscription')));
    // PR3c (copy card b_38588e309b32): the or1 long forms promise zero data
    // retention and never the old "not promised"; search is said to be off.
    for (final s in [kCompanionCheckinsOr, kCompanionReconsentWhoOr]) {
      expect(s, contains('zero data retention'));
      expect(s, isNot(contains('not promised')));
      expect(s, isNot(contains('This is not zero')));
    }
    expect(kCompanionCoachBodyOr, contains('Web search is currently off'));
    expect(kCompanionCoachSentOr, contains('daily habit answers'));
    // D1: the sign-up screen names OpenRouter for everyone.
    expect(kCompanionWhere, contains('reached through OpenRouter'));
    expect(kCompanionConsentWho, contains('reached through OpenRouter'));
  });

  testWidgets(
    'or1: the OpenRouter sheet, How much, no More, Agree echoes or1',
    (tester) async {
      serverHolds(2, offer: or1);
      await open(tester);
      expect(
        ctl.coachAvailable,
        isTrue,
      ); // coach_offer wins over the legacy false
      expect(ctl.coachOffered, isTrue);
      expect(find.text(kCompanionCoachWhoOr), findsOneWidget);
      expect(find.text(kCompanionCoachWho), findsNothing);
      expect(find.text(kCompanionCoachHowMuch), findsOneWidget);
      // PR3c: C2 Sent and the C1 More text, signed on 5-Dec.
      expect(find.text(kCompanionCoachSentOr), findsOneWidget);
      expect(find.text(kCompanionCoachSent), findsNothing);
      await tester.ensureVisible(
        find.byKey(const ValueKey('companion-coach-detail')),
      );
      await pumpTimes(tester, 2);
      await tester.tap(find.byKey(const ValueKey('companion-coach-detail')));
      await pumpTimes(tester, 4);
      expect(find.text(kCompanionCoachBodyOr), findsOneWidget);
      expect(find.text(kCompanionCoachBody), findsNothing);
      expect(await tester.runAsync(ctl.acceptCoach), isTrue);
      expect(lastConsent(), {
        'consent_version': kCompanionCoachConsent,
        'coach_wording': 'or1',
      });
    },
  );

  testWidgets('max1 (the operator): the old sheet, Agree echoes max1', (
    tester,
  ) async {
    serverHolds(2, offer: max1, legacy: true);
    await open(tester);
    expect(find.text(kCompanionCoachWho), findsOneWidget);
    expect(find.text(kCompanionCoachSent), findsOneWidget);
    expect(find.text(kCompanionCoachSentOr), findsNothing);
    expect(find.text(kCompanionCoachHowMuch), findsNothing);
    expect(
      find.byKey(const ValueKey('companion-coach-detail')),
      findsOneWidget,
    );
    expect(await tester.runAsync(ctl.acceptCoach), isTrue);
    expect(lastConsent(), {
      'consent_version': kCompanionCoachConsent,
      'coach_wording': 'max1',
    });
  });

  testWidgets('an older server (no coach_offer): no wording is ever sent', (
    tester,
  ) async {
    serverHolds(2, legacy: true);
    await open(tester);
    expect(ctl.coachWording, isNull);
    expect(find.text(kCompanionCoachWho), findsOneWidget);
    expect(await tester.runAsync(ctl.acceptCoach), isTrue);
    expect(lastConsent(), {'consent_version': kCompanionCoachConsent});
  });

  testWidgets('legacy false and no coach_offer: nothing is offered', (
    tester,
  ) async {
    serverHolds(2);
    await open(tester);
    expect(ctl.coachAvailable, isFalse);
    expect(ctl.coachOffered, isFalse);
  });

  testWidgets('or1 memory sheet shows the OpenRouter Who sees it', (
    tester,
  ) async {
    serverHolds(3, offer: or1);
    await open(tester);
    expect(ctl.memoryOffered, isTrue);
    expect(find.text(kCompanionMemoryWhoOr), findsOneWidget);
    expect(find.text(kCompanionMemoryWho), findsNothing);
  });

  testWidgets(
    'reask: the coach has moved card, no memory sheet; Agree re-sends the held version with or1',
    (tester) async {
      serverHolds(4, offer: or1Reask);
      await open(tester);
      expect(ctl.coachReaskOffered, isTrue);
      expect(ctl.memoryOffered, isFalse);
      expect(
        find.byKey(const ValueKey('companion-coach-reask')),
        findsOneWidget,
      );
      expect(find.text(kCompanionReaskTitle), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const ValueKey('companion-reask-agree')),
      );
      await pumpTimes(tester, 2);
      await tester.tap(find.byKey(const ValueKey('companion-reask-agree')));
      await pumpTimes(tester, 4);
      expect(lastConsent(), {
        'consent_version': kCompanionCoachConsent,
        'coach_wording': 'or1',
      });
      expect(ctl.coachReaskOffered, isFalse);
      expect(find.byKey(const ValueKey('companion-coach-reask')), findsNothing);
    },
  );

  testWidgets('reask: an ignored Agree keeps the card', (tester) async {
    serverHolds(3, offer: or1Reask);
    await open(tester);
    final plain = FakeCompanionHttp();
    http.handler = (r) => r.method == 'PUT' && r.uri.path == '/v1/me/consent'
        ? const CompanionReply(200, '{"status":"ignored"}')
        : plain.defaultReply(r);
    expect(await tester.runAsync(ctl.acceptReask), isFalse);
    expect(ctl.coachReaskOffered, isTrue);
  });

  testWidgets('reask: Turn off is the usual coach off', (tester) async {
    serverHolds(3, offer: or1Reask);
    await open(tester);
    await tester.ensureVisible(
      find.byKey(const ValueKey('companion-reask-off')),
    );
    await pumpTimes(tester, 2);
    await tester.tap(find.byKey(const ValueKey('companion-reask-off')));
    await pumpTimes(tester, 4);
    expect(lastConsent(), {
      'consent_version': kCompanionBaseConsent,
      'coach_chat': false,
    });
    expect(ctl.coachReaskOffered, isFalse);
  });

  // Opus on #493 (P1-1, P3-1): an unknown wording (a later server's "or2") is
  // never shown as another sheet and never echoed; the re-ask sends version 3.
  testWidgets(
    'an unknown wording (or2): no sheet, and no PUT ever carries it',
    (tester) async {
      serverHolds(2, offer: '{"available":true,"wording":"or2","reask":false}');
      await open(tester);
      expect(ctl.coachOffered, isFalse);
      expect(find.byKey(const ValueKey('companion-coach-offer')), findsNothing);
      await tester.runAsync(ctl.acceptCoach);
      for (final r in http.to('PUT', '/v1/me/consent')) {
        expect(http.bodyOf(r)['coach_wording'], isNot('or2'));
      }
    },
  );

  testWidgets(
    'an unknown wording on a re-ask: no card, and no PUT carries it',
    (tester) async {
      serverHolds(3, offer: '{"available":true,"wording":"or2","reask":true}');
      await open(tester);
      expect(ctl.coachReaskOffered, isFalse);
      expect(find.byKey(const ValueKey('companion-coach-reask')), findsNothing);
      await tester.runAsync(ctl.acceptReask);
      for (final r in http.to('PUT', '/v1/me/consent')) {
        expect(http.bodyOf(r)['coach_wording'], isNot('or2'));
      }
    },
  );

  testWidgets('the re-ask Agree sends the coach version (3), never a stale 4', (
    tester,
  ) async {
    serverHolds(4, offer: or1Reask);
    await open(tester);
    expect(await tester.runAsync(ctl.acceptReask), isTrue);
    expect(lastConsent(), {
      'consent_version': kCompanionCoachConsent,
      'coach_wording': 'or1',
    });
  });

  testWidgets('an unknown wording: Settings says to update the app', (
    tester,
  ) async {
    serverHolds(3, offer: '{"available":true,"wording":"or2","reask":true}');
    await tester.runAsync(() => enrolNow(ctl));
    await tester.runAsync(ctl.fetchMe);
    expect(ctl.coachNeedsUpdate, isTrue);
    await pumpApp(
      tester,
      fakeServices(companion: ctl, transfer: transfer),
      home: Scaffold(body: CompanionCoachSettings(controller: ctl)),
    );
    await pumpTimes(tester, 4);
    expect(find.text(kCompanionCoachUpdate), findsOneWidget);
  });

  // PR3c (B1): the check-ins re-ask (server holds 1) uses the or1 words only
  // when the wording is or1; anything else keeps today's words.
  Future<void> openReconsentMore(WidgetTester tester) async {
    await open(tester);
    expect(find.byKey(const ValueKey('companion-reconsent')), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const ValueKey('companion-reconsent-more')),
    );
    await pumpTimes(tester, 2);
    await tester.tap(find.byKey(const ValueKey('companion-reconsent-more')));
    await pumpTimes(tester, 4);
  }

  testWidgets('or1 check-ins re-ask: OpenRouter, zero data retention', (
    tester,
  ) async {
    serverHolds(1, offer: or1);
    await openReconsentMore(tester);
    expect(find.text(kCompanionReconsentWhoOr), findsOneWidget);
    expect(find.text(kCompanionReconsentWho), findsNothing);
    expect(find.text(kCompanionCheckinsOr), findsOneWidget);
    expect(find.text(kCompanionCheckins), findsNothing);
  });

  for (final (name, offer) in [
    ('max1', max1),
    ('no coach_offer', null),
    ('an unknown wording', '{"available":true,"wording":"or2","reask":false}'),
  ]) {
    testWidgets('$name check-ins re-ask keeps today\'s words', (tester) async {
      serverHolds(1, offer: offer, legacy: offer == max1);
      await openReconsentMore(tester);
      expect(find.text(kCompanionReconsentWho), findsOneWidget);
      expect(find.text(kCompanionReconsentWhoOr), findsNothing);
      expect(find.text(kCompanionCheckins), findsOneWidget);
      expect(find.text(kCompanionCheckinsOr), findsNothing);
    });
  }
}
