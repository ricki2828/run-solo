import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/services.dart';
import '../state/companion.dart';
import '../state/overlay_flags.dart';
import '../theme/ledger_tokens.dart';
import '../theme/theme.dart';
import '../widgets/chrome.dart';
import '../widgets/section_card.dart';

/// The "Daily check-in & Health Age" switch: what it does, where the answers
/// live and who sees them. Same facts as privacy section 2d.
const String kOverlayBlurb =
    'Three quick taps each morning about yesterday, and a Health Age. Your '
    'answers and Health Age are kept on your own server until you delete '
    'them. While this is on, your coach (Claude) can see your answers.';

const String kOverlayOffTitle = 'Switch off daily check-in?';
const String kOverlayOffBody =
    'It is hidden, and your apps stop sending to it. Your health data '
    'stays private on your server and comes back when you switch this on '
    'again. Your runs are not touched.';

const String kOverlayDeleteLabel = 'Delete my health data';
const String kOverlayDeleteBlurb =
    'Not the same as switching the daily check-in off: that keeps your data.';
const String kOverlayDeleteTitle = 'Delete your health data?';
const String kOverlayDeleteBody =
    'This deletes for good from your server: your daily answers, habit '
    'scores, week plan and Health Age, everything Health Supreme and Gym '
    'Supreme sent, and your imported WHOOP history. It also switches the '
    'daily check-in off. Your runs, and what the other apps keep on this '
    'phone, are not touched. Backups are gone within 15 days.';
const String kOverlayDeleted = 'Your health data is deleted from your server.';

const String kOverlayAgeSexBlurb =
    'Sends your birth year and sex to your server so Health Age can work '
    'out a number. Off: they are deleted from your server and Health Age '
    'shows nothing until you turn this on again. Birth year is under '
    'Settings, Heart rate; sex is under Settings, Profile.';

/// What the consent screen says, in one place so the screen, the privacy page
/// and the store copy can be checked against it. Plain words, no em dashes.
const String kCompanionIntro =
    'After a run, the companion sends you a short note in Telegram with the '
    'numbers that matter. It may ask how a run felt, suggest up to two '
    'sessions a week, and check in with you before and after a planned run. '
    'WhatsApp is coming later.';

/// The check-ins disclosure. Same words as privacy section 2b, "Check-ins".
/// With coach chat on, the coach's get_checkins tool reads 14 days of answers
/// and run notes (companion-server/companion/coach/tools.py, get_checkins).
const String kCompanionCheckins =
    'The companion can check in with buttons and nothing typed: how your '
    'body feels the evening before a planned session, going or skipping on '
    'the morning (with why, if you skip), what was behind an easy run that '
    'came out slower and harder than usual, and on Sunday how many runs you '
    'want next week. If you skip, the session moves to a later day. Sore '
    'and ill are health information; the companion uses them only to go '
    'lighter. Without the coach chat they never leave our server. If you '
    'turn on the coach chat, the coach reads your check-in answers and run '
    'notes from the last 14 days to reply, so they go to Anthropic\'s '
    'Claude models (zero data retention is not promised there). No weather '
    'service ever sees them. Answers are kept 14 days, then '
    'deleted, and they are left out of backups. They show below under '
    'Check-ins, and Delete everything removes them at once. The Today tab '
    'asks our server for your next session and the coach\'s latest note; the reply '
    'says whether a session moved and nothing else about your answers.';

const String kCompanionSent =
    'Each run\'s summary: type, date and start time, time zone, duration, '
    'distance, pace, True Pace, verdict, minutes in each heart rate zone, '
    'climb, and the name of the area where you started. Plus your pace for '
    'each km, the time of each rep in a structured session, and an outline '
    'of your route with the first and last stretch cut off. It has no '
    'coordinates, but a distinctive route could still be recognised by '
    'someone who knows it. You can switch it off in Settings, Companion. For an '
    'interval session it also sends its name (a session you built yourself '
    'goes only as a short code, the words never leave your phone), reps '
    'done, work pace, how far apart the reps were and recovery pace. A goal run '
    'also sends its target time and the effort it came from. Plus how '
    'a run felt when '
    'you tap Easy, Right or Hard. Never your GPS points, never the street, '
    'never your heart rate trace, unless you turn on Heart rate on cards.';

const String kCompanionWhere =
    'To our server, which keeps it to write your notes. A writing service '
    '(Anthropic\'s Claude) turns the numbers into a few words. '
    'Notes reach you through Telegram. When WhatsApp arrives, Meta '
    'keeps WhatsApp messages for up to 30 days.';

const String kCompanionDelete =
    'Settings, Companion, Delete everything wipes your data from our server. '
    'You can also send DELETE to the companion in Telegram. Notes already in '
    'your chat stay there until you delete them.';

/// The three summary rows each consent sheet leads with (ui review #14).
/// Short forms of the verbatim k-constants above; `companion_summary_test`
/// checks their key facts against docs/privacy. Plain words, no em dashes.

const String kCompanionConsentSent =
    'A summary of each run: type, time, distance, pace, heart rate '
    'zones, the name of the area where you started, and a route '
    'outline with the ends cut off. A distinctive route could '
    'still be recognised. Never your GPS points or the street.';

const String kCompanionConsentWho =
    'Our server, a writing service (Anthropic\'s Claude), and '
    'Telegram, which delivers your notes.';

const String kCompanionConsentHowLong =
    'Check-in answers 14 days, then deleted. Run data until you '
    'delete it, or six months after your last run. Delete '
    'everything wipes it at once.';

const String kCompanionReconsentSent =
    'Button answers only, nothing typed: how your '
    'body feels the evening before a planned '
    'session, going or skipping (with why), what '
    'was behind a slow easy run, and how many runs '
    'you want next week. Sore and ill are health '
    'information, used only to go lighter. If you '
    'skip, the session moves to a later day.';

const String kCompanionReconsentWho =
    'Our server. With the coach chat on, also '
    'Anthropic\'s Claude models, which read the last 14 days. '
    'This is not zero data retention. '
    'No weather service sees them.';

const String kCompanionReconsentHowLong =
    '14 days, then deleted, and left out of '
    'backups. Delete everything removes them at '
    'once.';

const String kCompanionCoachSent =
    'Your run summaries, check-in and background answers, run '
    'notes, health flags, first name and what you type.';

const String kCompanionCoachWho =
    'Anthropic\'s Claude models, on the app owner\'s personal Claude '
    'subscription. This is not zero data retention. Web search is '
    'currently off. Your GPS tracks and heart rate recordings stay on your phone.';

const String kCompanionCoachHowLong =
    'Chats are kept for 30 days. Turn the coach off in Settings, '
    'Companion, and your chats and coach memory are deleted.';

const String kCompanionMemorySent =
    'Notes about your goals, your schedule, what you like, key '
    'runs, and a short summary of your chats. Health notes only '
    'if you tick the box below.';

const String kCompanionMemoryWho =
    'Anthropic\'s Claude models, on the app owner\'s personal Claude '
    'subscription (not zero data retention), to reply to '
    'you. You can see every note by sending /\u2060memory in '
    'Telegram. Your GPS tracks and heart rate recordings stay on '
    'your phone.';

const String kCompanionMemoryHowLong =
    'Until you delete them: any note with /\u2060memory in '
    'Telegram, or everything with Turn off memory in Settings, '
    'Companion.';

const String kCompanionWeatherSent =
    'The rough area where each run started, rounded to '
    'about 11 km. No place name, street or route.';

const String kCompanionWeatherWho =
    'Our server, and Open-Meteo, a weather service, '
    'which gets that area and your time zone to give '
    'the forecast.';

const String kCompanionWeatherHowLong =
    'Our server keeps your latest area up to 30 days '
    'after its run. Turn it off any time and it is '
    'forgotten as soon as your phone can reach it. '
    'Backups keep data up to 15 days.';

/// "Show route shape on cards" (on until the runner turns it off). One line
/// under the switch; same words as privacy section 2b.
const String kCompanionRouteBlurb =
    'Draws your route on the card as an outline with the ends cut off. No '
    'coordinates are sent, but a distinctive route could be recognised.';

/// "Show trail names on cards" (off until the runner turns it on). One line
/// under the switch.
const String kCompanionPlaceNamesBlurb =
    'Puts the name of your trail on its cards, like "Kastro loop". It comes '
    'from the street or place you started in. Off, no name leaves your phone.';

/// "Heart rate on cards" (off until the runner turns it on). One line under
/// the switch; same words as the privacy page.
const String kCompanionHeartRateBlurb =
    'Draws your heart rate over the hill on a trail card, when you ran with '
    'a heart rate strap. It is health data, so it is off until you turn it '
    'on. Off, no heart rate leaves your phone.';

/// "Weather in suggestions" (off until the runner turns it on). The blurb
/// sits under the switch; the sheet is the disclosure shown before it turns
/// on. Same words as privacy section 2b.
const String kCompanionWeatherBlurb =
    'Lets a suggestion say if tomorrow looks hot or wet. Off, no area leaves '
    'your phone.';

const String kCompanionWeatherSheetTitle = 'WEATHER IN SUGGESTIONS';

const List<String> kCompanionWeatherSheet = [
  'What is sent: the rough area where each run started, rounded to about '
      '11 km. No place name, no street, no route, nothing that says who you '
      'are.',
  'To whom: our server passes that area, and your time zone, to Open-Meteo, '
      'a weather service, to ask for the forecast there. Our server also '
      'keeps your latest area for up to 30 days after the run it came from.',
  'Why: so a suggestion can say tomorrow looks hot or wet. Weather is the '
      'reason, never the suggestion.',
  'You can turn it off any time here. Our server forgets your area as soon '
      'as your phone can reach it. Backups keep data for up to 15 days.',
];

/// The coach chat sheet (consent version 3). Same sentences as the privacy page,
/// section 2b "Coach chat"; a server test checks they match. Title and body stay
/// under 90 words. Plain words, no em dashes.
const String kCompanionCoachTitle = 'Chat with the coach';

const String kCompanionCoachBody =
    'To reply, your run summaries, check-in and background answers, run '
    'notes, health flags, first name and what you type go to Claude models '
    'made by Anthropic. This is not a zero-data-retention setup. Web search '
    'is currently off: the coach cannot search the web. Your GPS tracks and '
    'heart rate recordings stay on your phone. Chats are kept for 30 days. '
    'Turn the coach off in Settings, Companion, and your chats and '
    'coach memory are deleted.';

/// "Coach may use my other sports" (off until the runner turns it on). Said
/// where it is turned on. The privacy page must say it too before the server
/// offers it.
const String kCompanionSportsBlurb =
    'Off until you turn it on. Claude, who writes the coach\'s chat, then gets '
    'your other sports of this week and last week (also from before you turned '
    'it on), your fixed days, and why a run was moved. Per sport: the day, the '
    'length, hard or not, and for gym legs or not. No heart rate, no notes. '
    'Turning it off stops this. What was already said stays on our server for '
    'up to 30 days, in Telegram until you delete it, and in the coach\'s '
    'memory if you use that.';

/// The coach memory sheet (consent version 4). Title and body together stay
/// under 90 words; a test counts them. Plain words, no em dashes.
const String kCompanionMemoryTitle = 'Let the coach remember you';

const String kCompanionMemoryBody =
    'The coach can keep notes about your goals, your schedule, what you like, '
    'key runs, and a short summary of your chats, so it does not start from '
    'zero each time. Your GPS tracks and '
    'heart rate recordings stay on your phone. You can see and delete every '
    'note by sending /\u2060memory in Telegram. Health notes (niggles and '
    'injuries) are separate: tick below to let the coach keep them.';

const String kCompanionMemoryHealthTick = 'Keep health notes too';

/// The companion's setup step (onboarding) and Settings > Companion. Off:
/// the consent copy with "Turn on" and "Not now" at equal weight, neither
/// pre-selected. Waiting and failed: the enrolment state with a retry. On:
/// what the companion knows, with Delete everything and Turn off.
class CompanionScreen extends StatefulWidget {
  const CompanionScreen({super.key, this.onboarding = false});

  /// Part of first-run setup: no back arrow, and the screen closes by itself
  /// once the runner has answered.
  final bool onboarding;

  @override
  State<CompanionScreen> createState() => _CompanionScreenState();
}

class _CompanionScreenState extends State<CompanionScreen> {
  CompanionController? _ctl;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final c = AppServices.of(context).companion;
    if (identical(c, _ctl)) return;
    _ctl?.removeListener(_changed);
    _ctl = c?..addListener(_changed);
  }

  @override
  void dispose() {
    _ctl?.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    if (widget.onboarding && _ctl!.enrolled) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: ledgerTheme(Theme.of(context)),
    child: Builder(builder: _screen),
  );

  Widget _screen(BuildContext context) {
    final ctl = _ctl;
    if (ctl == null) return const Scaffold(body: SizedBox.shrink());
    return Scaffold(
      appBar: widget.onboarding ? null : const RunAppBar(title: 'COMPANION'),
      body: ctl.enrolled
          ? const CompanionKnowsView()
          : CompanionConsentView(
              controller: ctl,
              onboarding: widget.onboarding,
              onNotNow: () async {
                await ctl.notNow();
                if (context.mounted) Navigator.of(context).pop(false);
              },
            ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Padding(
      padding: const EdgeInsets.only(top: Space.x24, bottom: Space.x8),
      child: Text(
        text.toUpperCase(),
        style: RunSoloType.micro11.copyWith(color: t.inkSecondary),
      ),
    );
  }
}

/// The button on every consent sheet (ui review 24-Oct #14), the shared
/// [RunButton]. "Turn on" and "Not now" on the setup screen and the weather
/// sheet are the same outlined style at equal weight, neither pre-selected
/// (the privacy page says so). Only Agree (coach, memory, reconsent) and the
/// lone Confirm are [primary].
class _ChoiceButton extends StatelessWidget {
  const _ChoiceButton({
    super.key,
    required this.label,
    required this.onTap,
    this.primary = false,
  });
  final String label;
  final VoidCallback? onTap;

  /// The filled, recommended choice.
  final bool primary;

  @override
  Widget build(BuildContext context) => primary
      ? RunButton(label: label, onPressed: onTap)
      : RunButton.secondary(label: label, onPressed: onTap);
}

/// The consent summary every sheet leads with: three labelled rows (What's
/// sent, Who sees it, How long) and a "More" link that opens the full words.
/// Nothing is dropped: [more] holds the whole original copy, word for word.
class _ConsentFacts extends StatefulWidget {
  const _ConsentFacts({
    required this.sent,
    required this.who,
    required this.howLong,
    required this.more,
    this.moreKey,
  });
  final String sent;
  final String who;
  final String howLong;

  /// The full copy, shown under "More".
  final List<Widget> more;
  final Key? moreKey;

  @override
  State<_ConsentFacts> createState() => _ConsentFactsState();
}

class _ConsentFactsState extends State<_ConsentFacts> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    Widget row(String label, String text) => Padding(
      padding: const EdgeInsets.only(bottom: Space.x12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: RunSoloType.label13.copyWith(
              color: t.inkSecondary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: Space.x4),
          Text(text, style: RunSoloType.body15.copyWith(color: t.inkPrimary)),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row("What's sent", widget.sent),
        row('Who sees it', widget.who),
        row('How long', widget.howLong),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: widget.moreKey,
            style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
            onPressed: () => setState(() => _open = !_open),
            child: Text(
              _open ? 'Less' : 'More',
              style: RunSoloType.body15.copyWith(
                color: t.inkPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        if (_open) ...widget.more,
      ],
    );
  }
}

class CompanionConsentView extends StatefulWidget {
  const CompanionConsentView({
    super.key,
    required this.controller,
    required this.onNotNow,
    this.onboarding = false,
  });
  final CompanionController controller;
  final Future<void> Function() onNotNow;
  final bool onboarding;

  @override
  State<CompanionConsentView> createState() => _CompanionConsentViewState();
}

class _CompanionConsentViewState extends State<CompanionConsentView> {
  final _code = TextEditingController();

  CompanionController get controller => widget.controller;
  bool get onboarding => widget.onboarding;
  Future<void> Function() get onNotNow => widget.onNotNow;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final text = Theme.of(context).textTheme;
    final services = AppServices.of(context);
    final coding = controller.phase == CompanionPhase.awaitingCode;
    final waiting = controller.phase == CompanionPhase.waiting || coding;
    final failed = controller.phase == CompanionPhase.failed;
    Widget body(String s) =>
        Text(s, style: RunSoloType.body15.copyWith(color: t.inkSecondary));
    return PinnedFooterLayout(
      content: [
        SizedBox(height: onboarding ? Space.x32 : Space.x16),
        Text('RUN COMPANION', style: text.displayMedium),
        const SizedBox(height: Space.x12),
        body(kCompanionIntro),
        const SizedBox(height: Space.x16),
        _ConsentFacts(
          moreKey: const ValueKey('companion-consent-more'),
          sent: kCompanionConsentSent,
          who: kCompanionConsentWho,
          howLong: kCompanionConsentHowLong,
          more: [
            const _Heading('What leaves your phone'),
            body(kCompanionSent),
            const _Heading('Check-ins'),
            body(kCompanionCheckins),
            const _Heading('Where it goes'),
            body(kCompanionWhere),
            const _Heading('How to delete it'),
            body(kCompanionDelete),
          ],
        ),
        const SizedBox(height: Space.x12),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('companion-privacy'),
            onPressed: () =>
                services.transfer.openUrl(Uri.parse(kCompanionPrivacyUrl)),
            child: const Text('Read the privacy page'),
          ),
        ),
        const SizedBox(height: Space.x12),
      ],
      footer: [
        if (waiting)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.x12),
            child: Text(
              coding
                  ? 'Type the 6-digit code Telegram just sent you.'
                  : 'In Telegram, tap Start. Waiting for your message.',
              key: const ValueKey('companion-waiting'),
              style: RunSoloType.body15.copyWith(color: t.inkPrimary),
            ),
          ),
        if (coding) ...[
          TextField(
            key: const ValueKey('companion-code'),
            controller: _code,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            maxLength: 6,
            style: RunSoloType.display44.copyWith(color: t.inkPrimary),
            decoration: InputDecoration(
              hintText: '123456',
              hintStyle: RunSoloType.display44.copyWith(color: t.inkMuted),
              counterText: '',
            ),
          ),
          if (controller.problem != null)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.x12),
              child: Text(
                controller.problem!,
                key: const ValueKey('companion-problem'),
                style: RunSoloType.body15.copyWith(color: t.semDanger),
              ),
            ),
          _ChoiceButton(
            key: const ValueKey('companion-confirm'),
            label: 'Confirm',
            primary: true,
            onTap: () => controller.submitCode(_code.text),
          ),
          const SizedBox(height: Space.x12),
        ],
        if (failed && controller.problem != null)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.x12),
            child: Text(
              controller.problem!,
              key: const ValueKey('companion-problem'),
              style: RunSoloType.body15.copyWith(color: t.semDanger),
            ),
          ),
        if (waiting)
          _ChoiceButton(
            key: const ValueKey('companion-cancel'),
            label: 'Cancel',
            onTap: controller.cancel,
          )
        else
          Row(
            children: [
              Expanded(
                child: _ChoiceButton(
                  key: const ValueKey('companion-turn-on'),
                  label: failed ? 'Try again' : 'Turn on',
                  onTap: controller.turnOn,
                ),
              ),
              const SizedBox(width: Space.x12),
              Expanded(
                child: _ChoiceButton(
                  key: const ValueKey('companion-not-now'),
                  label: 'Not now',
                  onTap: onNotNow,
                ),
              ),
            ],
          ),
        const SizedBox(height: Space.x24),
      ],
    );
  }
}

/// "What the companion knows": GET /v1/me in plain words.
class CompanionKnowsView extends StatefulWidget {
  const CompanionKnowsView({super.key});

  @override
  State<CompanionKnowsView> createState() => _CompanionKnowsViewState();
}

class _CompanionKnowsViewState extends State<CompanionKnowsView> {
  CompanionMe? _me;
  bool _loading = true;
  bool _busy = false;
  String? _problem;

  /// "Delete my health data" went through on this visit.
  bool _overlayDeleted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _fetch());
  }

  bool _shown = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_shown) return;
    _shown = true;
    AppServices.of(context).overlay?.clearProblem();
  }

  Future<void> _fetch() async {
    final ctl = AppServices.of(context).companion!;
    final me = await ctl.fetchMe();
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (me != null) {
        _me = me;
        _problem = null;
      } else {
        _problem = ctl.problem ?? 'Could not read it. Try again.';
      }
    });
  }

  Future<void> _setWeather(bool on) async {
    final ctl = AppServices.of(context).companion!;
    if (on) {
      final yes = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Theme.of(context).extension<RunSoloTokens>()!.bgRaised,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(Radii.sheet),
          ),
        ),
        builder: (_) => const CompanionWeatherSheet(),
      );
      if (yes != true || !mounted) return;
    }
    setState(() => _problem = null);
    await ctl.setWeather(on);
    if (!mounted) return;
    setState(() => _problem = ctl.problem);
  }

  Future<void> _setPlaceNames(bool on) async {
    final ctl = AppServices.of(context).companion!;
    setState(() => _problem = null);
    await ctl.setPlaceNames(on);
    if (!mounted) return;
    setState(() => _problem = ctl.problem);
  }

  Future<void> _setHeartRate(bool on) async {
    final ctl = AppServices.of(context).companion!;
    setState(() => _problem = null);
    await ctl.setHeartRate(on);
    if (!mounted) return;
    setState(() => _problem = ctl.problem);
  }

  Future<void> _setRouteShape(bool on) async {
    final ctl = AppServices.of(context).companion!;
    setState(() => _problem = null);
    await ctl.setRouteShape(on);
    if (!mounted) return;
    setState(() => _problem = ctl.problem);
  }

  Future<void> _setOverlay(bool on) async {
    final host = AppServices.of(context).overlay!;
    if (!on) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const ValueKey('companion-overlay-off-dialog'),
          actionsOverflowButtonSpacing: Space.x8,
          title: const Text(kOverlayOffTitle),
          content: const Text(kOverlayOffBody),
          actions: [
            TextButton(
              style: dialogButton(),
              key: const ValueKey('companion-overlay-off-cancel'),
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Keep it on'),
            ),
            TextButton(
              style: dialogButton(),
              key: const ValueKey('companion-overlay-off-confirm'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Switch off'),
            ),
          ],
        ),
      );
      if (yes != true || !mounted) return;
    }
    setState(() {
      _problem = null;
      _overlayDeleted = false;
    });
    await host.setOn(on);
  }

  Future<void> _deleteOverlayData() async {
    final host = AppServices.of(context).overlay!;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('companion-overlay-delete-dialog'),
        scrollable: true,
        actionsOverflowButtonSpacing: Space.x8,
        title: const Text(kOverlayDeleteTitle),
        content: const Text(kOverlayDeleteBody),
        actions: [
          TextButton(
            style: dialogButton(),
            key: const ValueKey('companion-overlay-delete-cancel'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep my data'),
          ),
          TextButton(
            style: dialogButton(DialogAction.destructive),
            key: const ValueKey('companion-overlay-delete-confirm'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete for good'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() {
      _problem = null;
      _overlayDeleted = false;
    });
    final done = await host.deleteData();
    if (!mounted) return;
    setState(() => _overlayDeleted = done);
  }

  Future<void> _remove() async {
    final ctl = AppServices.of(context).companion!;
    setState(() {
      _busy = true;
      _problem = null;
    });
    final done = await ctl.deleteEverything();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!done) _problem = ctl.problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final services = AppServices.of(context);
    final me = _me;
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: Space.screenGutter),
      children: [
        if (services.companion?.connectedTo case final who?)
          Padding(
            padding: const EdgeInsets.only(top: Space.x16),
            child: Text(
              'Connected to $who. If that is not you, tap Turn off now.',
              key: const ValueKey('companion-connected'),
              style: RunSoloType.body17.copyWith(
                color: t.inkPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ListenableBuilder(
          listenable: services.companion!,
          builder: (context, _) => !services.companion!.needsReconsent
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(top: Space.x16),
                  child: SectionCard(
                    key: const ValueKey('companion-reconsent'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'NEW: CHECK-INS',
                          style: RunSoloType.micro11.copyWith(
                            color: t.inkSecondary,
                          ),
                        ),
                        const SizedBox(height: Space.x8),
                        _ConsentFacts(
                          moreKey: const ValueKey('companion-reconsent-more'),
                          sent: kCompanionReconsentSent,
                          who: kCompanionReconsentWho,
                          howLong: kCompanionReconsentHowLong,
                          more: [
                            Text(
                              kCompanionCheckins,
                              style: RunSoloType.body15.copyWith(
                                color: t.inkPrimary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: Space.x16),
                        Row(
                          children: [
                            Expanded(
                              child: _ChoiceButton(
                                key: const ValueKey('companion-agree'),
                                label: 'Agree',
                                primary: true,
                                onTap: _busy
                                    ? null
                                    : services.companion!.acceptConsent,
                              ),
                            ),
                            const SizedBox(width: Space.x12),
                            Expanded(
                              child: _ChoiceButton(
                                key: const ValueKey('companion-decline'),
                                label: 'Turn off',
                                onTap: _busy ? null : _remove,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
        ),
        ListenableBuilder(
          listenable: services.companion!,
          builder: (context, _) => !services.companion!.coachOffered
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(top: Space.x16),
                  child: CompanionCoachOffer(
                    key: const ValueKey('companion-coach-offer'),
                    controller: services.companion!,
                  ),
                ),
        ),
        ListenableBuilder(
          listenable: services.companion!,
          builder: (context, _) => !services.companion!.memoryOffered
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(top: Space.x16),
                  child: CompanionMemoryOffer(
                    key: const ValueKey('companion-memory-offer'),
                    controller: services.companion!,
                  ),
                ),
        ),
        const _Heading('What the companion knows'),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: Space.x24),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (me != null) ...[
          for (final (what, answer) in me.lines)
            _FactRow(what: what, answer: answer),
        ],
        if (me != null) ...[
          const _Heading('Check-ins'),
          Text(
            'Your answers to the coach\'s check-ins. Kept 14 days, then '
            'deleted. Delete everything removes them now.',
            style: RunSoloType.body15.copyWith(color: t.inkSecondary),
          ),
          if (me.checkinLines.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Space.x12),
              child: Text(
                'None in the last 14 days',
                key: const ValueKey('companion-checkins-none'),
                style: RunSoloType.body15.copyWith(
                  color: t.inkPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          for (final (what, answer) in me.checkinLines)
            _FactRow(what: what, answer: answer),
        ],
        if (_problem != null)
          Padding(
            padding: const EdgeInsets.only(top: Space.x12),
            child: Text(
              _problem!,
              key: const ValueKey('companion-problem'),
              style: RunSoloType.body15.copyWith(color: t.semDanger),
            ),
          ),
        if (!_loading && me == null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () {
                setState(() => _loading = true);
                _fetch();
              },
              child: const Text('Try again'),
            ),
          ),
        const _Heading('Cards'),
        ListenableBuilder(
          listenable: services.companion!,
          builder: (context, _) => _SwitchRow(
            title: 'Show route shape on cards',
            blurb: kCompanionRouteBlurb,
            switchKey: const ValueKey('companion-route-switch'),
            on: services.companion!.routeShapeOn,
            onChanged: _busy ? null : _setRouteShape,
          ),
        ),
        ListenableBuilder(
          listenable: services.companion!,
          builder: (context, _) => _SwitchRow(
            title: 'Show trail names on cards',
            blurb: kCompanionPlaceNamesBlurb,
            switchKey: const ValueKey('companion-place-names-switch'),
            on: services.companion!.placeNamesOn,
            onChanged: _busy ? null : _setPlaceNames,
          ),
        ),
        ListenableBuilder(
          listenable: services.companion!,
          builder: (context, _) => _SwitchRow(
            title: 'Heart rate on cards',
            blurb: kCompanionHeartRateBlurb,
            switchKey: const ValueKey('companion-heart-rate-switch'),
            on: services.companion!.heartRateOn,
            onChanged: _busy ? null : _setHeartRate,
          ),
        ),
        ListenableBuilder(
          listenable: Listenable.merge([services.companion!, services.overlay]),
          builder: (context, _) => CompanionCoachSettings(
            controller: services.companion!,
            overlayOn: services.overlay?.on ?? false,
          ),
        ),
        ListenableBuilder(
          listenable: services.companion!,
          builder: (context, _) =>
              CompanionMemorySettings(controller: services.companion!),
        ),
        if (services.overlay != null)
          ListenableBuilder(
            listenable: services.overlay!,
            builder: (context, _) {
              final host = services.overlay!;
              if (!host.available) return const SizedBox.shrink();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _Heading('Daily check-in'),
                  _SwitchRow(
                    title: 'Daily check-in & Health Age',
                    blurb: kOverlayBlurb,
                    switchKey: const ValueKey('companion-overlay-switch'),
                    on: host.on,
                    onChanged: _busy || host.busy ? null : _setOverlay,
                  ),
                  // B2 (yes): birth year and sex go to the runner's own server
                  // only while this switch is on; off sends nulls (deleted).
                  if (kOverlaySendsAgeSex && host.on)
                    _SwitchRow(
                      title: 'Health Age uses my birth year and sex',
                      blurb: kOverlayAgeSexBlurb,
                      switchKey: const ValueKey(
                        'companion-overlay-agesex-switch',
                      ),
                      on: host.ageSexOn,
                      onChanged: host.busy ? null : host.setAgeSex,
                    ),
                  const SizedBox(height: Space.x12),
                  // On offer switched off too: the data is still there then.
                  _ChoiceButton(
                    key: const ValueKey('companion-overlay-delete'),
                    label: kOverlayDeleteLabel,
                    onTap: _busy || host.busy ? null : _deleteOverlayData,
                  ),
                  const SizedBox(height: Space.x8),
                  Text(
                    _overlayDeleted ? kOverlayDeleted : kOverlayDeleteBlurb,
                    key: const ValueKey('companion-overlay-delete-note'),
                    style: RunSoloType.body15.copyWith(color: t.inkSecondary),
                  ),
                  // Here, not at the top of the page: that is off screen.
                  if (host.problem != null)
                    Padding(
                      padding: const EdgeInsets.only(top: Space.x8),
                      child: Text(
                        host.problem!,
                        key: const ValueKey('companion-overlay-problem'),
                        style: RunSoloType.body15.copyWith(color: t.semDanger),
                      ),
                    ),
                ],
              );
            },
          ),
        const _Heading('Weather'),
        ListenableBuilder(
          listenable: services.companion!,
          builder: (context, _) => _SwitchRow(
            title: 'Weather in suggestions',
            blurb: kCompanionWeatherBlurb,
            switchKey: const ValueKey('companion-weather-switch'),
            on: services.companion!.weatherOn,
            onChanged: _busy ? null : _setWeather,
          ),
        ),
        const _Heading('Your data'),
        Text(
          'Notes go to you through Telegram. Delete everything wipes your '
          'data from our server and turns the companion off. Turn off does '
          'the same.',
          style: RunSoloType.body15.copyWith(color: t.inkSecondary),
        ),
        const SizedBox(height: Space.x16),
        _ChoiceButton(
          key: const ValueKey('companion-delete'),
          label: 'Delete everything',
          onTap: _busy ? null : _remove,
        ),
        const SizedBox(height: Space.x12),
        _ChoiceButton(
          key: const ValueKey('companion-turn-off'),
          label: 'Turn off',
          onTap: _busy ? null : _remove,
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () =>
                services.transfer.openUrl(Uri.parse(kCompanionPrivacyUrl)),
            child: const Text('Read the privacy page'),
          ),
        ),
        const SizedBox(height: Space.x32),
      ],
    );
  }
}

/// One fact: what on the left, the answer on the right.
class _FactRow extends StatelessWidget {
  const _FactRow({required this.what, required this.answer});
  final String what;
  final String answer;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: Space.x12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.lineHair)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 5,
            child: Text(
              what,
              style: RunSoloType.body15.copyWith(color: t.inkSecondary),
            ),
          ),
          const SizedBox(width: Space.x12),
          Expanded(
            flex: 6,
            child: Text(
              answer,
              textAlign: TextAlign.end,
              style: RunSoloType.body15.copyWith(
                color: t.inkPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A switch row: label, one line of why, and a Switch.
class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.blurb,
    required this.switchKey,
    required this.on,
    required this.onChanged,
  });
  final String title;
  final String blurb;
  final Key switchKey;
  final bool on;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Container(
      constraints: const BoxConstraints(minHeight: 64),
      padding: const EdgeInsets.symmetric(vertical: Space.x8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.lineHair)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: RunSoloType.body17.copyWith(color: t.inkPrimary),
                ),
                Text(
                  blurb,
                  style: RunSoloType.label13.copyWith(color: t.inkSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: Space.x12),
          Switch(key: switchKey, value: on, onChanged: onChanged),
        ],
      ),
    );
  }
}

/// The coach chat sheet as a card: the words, Agree (filled) and Not now at
/// equal size, and a link to the privacy page. Agree records version 3 on the
/// server (with the time); Not now changes nothing.
class CompanionCoachOffer extends StatefulWidget {
  const CompanionCoachOffer({super.key, required this.controller});
  final CompanionController controller;

  @override
  State<CompanionCoachOffer> createState() => _CompanionCoachOfferState();
}

class _CompanionCoachOfferState extends State<CompanionCoachOffer> {
  bool _busy = false;

  Future<void> _agree() async {
    setState(() => _busy = true);
    await widget.controller.acceptCoach();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final c = widget.controller;
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            kCompanionCoachTitle,
            key: const ValueKey('companion-coach-title'),
            style: RunSoloType.body17.copyWith(
              color: t.inkPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: Space.x8),
          Text(
            'The coach answers your training questions in Telegram and '
            'writes briefings before your runs.',
            style: RunSoloType.body15.copyWith(color: t.inkSecondary),
          ),
          const SizedBox(height: Space.x12),
          _ConsentFacts(
            moreKey: const ValueKey('companion-coach-detail'),
            sent: kCompanionCoachSent,
            who: kCompanionCoachWho,
            howLong: kCompanionCoachHowLong,
            more: [
              Text(
                kCompanionCoachBody,
                style: RunSoloType.body15.copyWith(color: t.inkSecondary),
              ),
            ],
          ),
          const SizedBox(height: Space.x16),
          Row(
            children: [
              Expanded(
                child: _ChoiceButton(
                  key: const ValueKey('companion-coach-agree'),
                  label: 'Agree',
                  primary: true,
                  onTap: _busy ? null : _agree,
                ),
              ),
              const SizedBox(width: Space.x12),
              Expanded(
                child: _ChoiceButton(
                  key: const ValueKey('companion-coach-notnow'),
                  label: 'Not now',
                  onTap: _busy ? null : c.dismissCoach,
                ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('companion-coach-more'),
              onPressed: () =>
                  AppServices.of(context).transfer
                      .openUrl(Uri.parse(kCompanionPrivacyUrl)),
              child: const Text('Read the privacy page'),
            ),
          ),
          if (c.problem != null)
            Text(
              c.problem!,
              key: const ValueKey('companion-coach-problem'),
              style: RunSoloType.body15.copyWith(color: t.semDanger),
            ),
        ],
      ),
    );
  }
}

/// Settings > Companion > Coach chat: Turn off (the server deletes the chats and
/// any memory), or Review after a no. Hidden until the runner is linked.
class CompanionCoachSettings extends StatefulWidget {
  const CompanionCoachSettings({
    super.key,
    required this.controller,
    this.overlayOn = false,
  });
  final CompanionController controller;

  /// The server takes a yes to other sports only with the daily check-in on.
  final bool overlayOn;

  @override
  State<CompanionCoachSettings> createState() => _CompanionCoachSettingsState();
}

class _CompanionCoachSettingsState extends State<CompanionCoachSettings> {
  bool _busy = false;

  CompanionController get c => widget.controller;

  Future<void> _sports(bool on) async {
    setState(() => _busy = true);
    await c.setOtherSports(on);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _off() async {
    setState(() => _busy = true);
    await c.turnOffCoach();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    if (c.coachOn) {
      final open = c.coachAvailable;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Heading('Coach chat'),
          Text(
            open
                ? 'On. Open Telegram and message the coach to start. Turning '
                      'it off deletes your chats and any coach memory now. '
                      'Your run cards and check-ins carry on.'
                : 'The coach is not open to you yet. Your choice is saved, '
                      'and nothing is sent to it until it opens. Turning it '
                      'off deletes your chats and any coach memory. Your run '
                      'cards and check-ins carry on.',
            key: const ValueKey('companion-coach-state'),
            style: RunSoloType.body15.copyWith(color: t.inkSecondary),
          ),
          if (open && c.coachLink != null) ...[
            const SizedBox(height: Space.x8),
            _ChoiceButton(
              key: const ValueKey('companion-coach-open-telegram'),
              label: 'Open the coach in Telegram',
              primary: true,
              onTap: () =>
                  AppServices.of(context).transfer
                      .openUrl(Uri.parse(c.coachLink!)),
            ),
          ],
          if (c.otherSportsToCoach case final sports?
              when sports || widget.overlayOn)
            _SwitchRow(
              title: 'Coach may use my other sports',
              blurb: kCompanionSportsBlurb,
              switchKey: const ValueKey('companion-sports-switch'),
              on: sports,
              onChanged: _busy ? null : _sports,
            ),
          const SizedBox(height: Space.x8),
          _ChoiceButton(
            key: const ValueKey('companion-coach-off'),
            label: 'Turn off coach chat',
            onTap: _busy ? null : _off,
          ),
          if (c.problem != null)
            Padding(
              padding: const EdgeInsets.only(top: Space.x8),
              child: Text(
                c.problem!,
                style: RunSoloType.body15.copyWith(color: t.semDanger),
              ),
            ),
        ],
      );
    }
    if (c.coachDeclined) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Heading('Coach chat'),
          Text(
            'Off. Run cards and check-ins carry on without it.',
            style: RunSoloType.body15.copyWith(color: t.inkSecondary),
          ),
          const SizedBox(height: Space.x8),
          _ChoiceButton(
            key: const ValueKey('companion-coach-review'),
            label: 'Review',
            onTap: c.reviewCoach,
          ),
        ],
      );
    }
    return const SizedBox.shrink();
  }
}

/// The memory sheet as a card: the words, the health notes tick (off), the
/// training numbers switch (on), Agree (filled) and Not now. Agree
/// records version 4 with both choices; Not now changes nothing.
class CompanionMemoryOffer extends StatefulWidget {
  const CompanionMemoryOffer({super.key, required this.controller});
  final CompanionController controller;

  @override
  State<CompanionMemoryOffer> createState() => _CompanionMemoryOfferState();
}

class _CompanionMemoryOfferState extends State<CompanionMemoryOffer> {
  bool _health = false;
  // The training-numbers switch is hidden and nothing on the server reads it, so
  // Agree must not record a yes the runner never saw. The pref and field stay.
  final bool _sync = false;
  bool _busy = false;

  Future<void> _agree() async {
    setState(() => _busy = true);
    await widget.controller.acceptMemory(
      healthNotes: _health,
      trainingSync: _sync,
    );
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            kCompanionMemoryTitle,
            key: const ValueKey('companion-memory-title'),
            style: RunSoloType.body17.copyWith(
              color: t.inkPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: Space.x8),
          _ConsentFacts(
            moreKey: const ValueKey('companion-memory-detail'),
            sent: kCompanionMemorySent,
            who: kCompanionMemoryWho,
            howLong: kCompanionMemoryHowLong,
            more: [
              Text(
                kCompanionMemoryBody,
                style: RunSoloType.body15.copyWith(color: t.inkSecondary),
              ),
            ],
          ),
          InkWell(
            key: const ValueKey('companion-memory-health-tick'),
            onTap: _busy ? null : () => setState(() => _health = !_health),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Checkbox(
                    key: const ValueKey('companion-memory-health-box'),
                    value: _health,
                    onChanged: _busy
                        ? null
                        : (v) => setState(() => _health = v ?? false),
                  ),
                  Expanded(
                    child: Text(
                      kCompanionMemoryHealthTick,
                      style: RunSoloType.body17.copyWith(color: t.inkPrimary),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: Space.x16),
          Row(
            children: [
              Expanded(
                child: _ChoiceButton(
                  key: const ValueKey('companion-memory-agree'),
                  label: 'Agree',
                  primary: true,
                  onTap: _busy ? null : _agree,
                ),
              ),
              const SizedBox(width: Space.x12),
              Expanded(
                child: _ChoiceButton(
                  key: const ValueKey('companion-memory-notnow'),
                  label: 'Not now',
                  onTap: _busy ? null : widget.controller.dismissMemory,
                ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('companion-memory-more'),
              onPressed: () =>
                  AppServices.of(context).transfer
                      .openUrl(Uri.parse(kCompanionPrivacyUrl)),
              child: const Text('Read the privacy page'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Settings > Companion > Coach memory. On: the health notes tick, the
/// training numbers switch and Turn off memory (the server deletes every
/// note). Said no to: a Review button that brings the sheet back. Hidden when
/// the runner is not linked or has not agreed to check-ins.
class CompanionMemorySettings extends StatefulWidget {
  const CompanionMemorySettings({super.key, required this.controller});
  final CompanionController controller;

  @override
  State<CompanionMemorySettings> createState() =>
      _CompanionMemorySettingsState();
}

class _CompanionMemorySettingsState extends State<CompanionMemorySettings> {
  bool _busy = false;

  CompanionController get c => widget.controller;

  Future<void> _run(Future<Object?> Function() f) async {
    setState(() => _busy = true);
    await f();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    if (c.memoryOn) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Heading('Coach memory'),
          _SwitchRow(
            title: kCompanionMemoryHealthTick,
            blurb:
                'Niggles, injuries and illness. Off deletes the health '
                'notes and the chat summary now.',
            switchKey: const ValueKey('companion-memory-health-switch'),
            on: c.healthNotesOn,
            onChanged: _busy
                ? null
                : (v) => _run(
                    () => c.setMemoryChoices(
                      healthNotes: v,
                      trainingSync: c.trainingSyncOn,
                    ),
                  ),
          ),
          const SizedBox(height: Space.x12),
          _ChoiceButton(
            key: const ValueKey('companion-memory-off'),
            label: 'Turn off memory',
            onTap: _busy ? null : () => _run(c.turnOffMemory),
          ),
          if (c.problem != null)
            Padding(
              padding: const EdgeInsets.only(top: Space.x8),
              child: Text(
                c.problem!,
                style: RunSoloType.body15.copyWith(color: t.semDanger),
              ),
            ),
        ],
      );
    }
    if (c.memoryDeclined) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Heading('Coach memory'),
          Text(
            'Off. The coach works without keeping notes.',
            style: RunSoloType.body15.copyWith(color: t.inkSecondary),
          ),
          const SizedBox(height: Space.x8),
          _ChoiceButton(
            key: const ValueKey('companion-memory-review'),
            label: 'Review',
            onTap: c.reviewMemory,
          ),
        ],
      );
    }
    return const SizedBox.shrink();
  }
}

/// What turning weather on means, in plain words, before it turns on.
/// Pops true for "Turn on weather", false for "Not now".
class CompanionWeatherSheet extends StatelessWidget {
  const CompanionWeatherSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    // The words scroll if the screen is small or the text is large; the two
    // buttons stay pinned underneath so they are always reachable.
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(Space.screenGutter),
        child: Column(
          key: const ValueKey('companion-weather-sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      kCompanionWeatherSheetTitle,
                      style: RunSoloType.title28.copyWith(color: t.inkPrimary),
                    ),
                    const SizedBox(height: Space.x16),
                    _ConsentFacts(
                      moreKey: const ValueKey('companion-weather-more'),
                      sent: kCompanionWeatherSent,
                      who: kCompanionWeatherWho,
                      howLong: kCompanionWeatherHowLong,
                      more: [
                        for (final p in kCompanionWeatherSheet) ...[
                          Text(
                            p,
                            style: RunSoloType.body15.copyWith(
                              color: t.inkPrimary,
                            ),
                          ),
                          const SizedBox(height: Space.x12),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: Space.x24),
            Row(
              children: [
                Expanded(
                  child: _ChoiceButton(
                    key: const ValueKey('companion-weather-on'),
                    label: 'Turn on',
                    onTap: () => Navigator.of(context).pop(true),
                  ),
                ),
                const SizedBox(width: Space.x12),
                Expanded(
                  child: _ChoiceButton(
                    key: const ValueKey('companion-weather-not-now'),
                    label: 'Not now',
                    onTap: () => Navigator.of(context).pop(false),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
