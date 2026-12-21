import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/routes.dart';
import '../app/services.dart';
import '../platform/deep_link_channel.dart';
import '../platform/deep_links.dart';
import '../platform/gateway.dart';
import '../state/block_plan.dart' show PlanStart;
import '../state/deep_link_guard.dart';
import '../state/settings.dart';
import '../theme/ledger_tokens.dart';
import '../theme/theme.dart';
import '../widgets/chrome.dart';
import 'companion_screen.dart';
import 'history_screen.dart';
import 'home_screen.dart';
import 'permissions_screen.dart';
import 'recovery_dialog.dart';
import 'settings_screen.dart';
import 'start_screen.dart' show StartArgs;
import 'progress_screen.dart';

/// Bottom-nav shell. On first frame it runs the recovery check (plan §3:
/// orphaned journals are offered on app open only) and, if the run is still
/// live in the service, jumps straight back to the record screen.
///
/// With [onboarding] (decided in `main()` before the first frame) the shell
/// opens on the onboarding flow instead of Home, so a first launch goes
/// splash, intro, onboarding with no Home frame in between.
class ShellScreen extends StatefulWidget {
  const ShellScreen({
    super.key,
    this.now,
    this.checkRecoveryOnOpen = true,
    this.onboarding = false,
  });
  final DateTime Function()? now;
  final bool checkRecoveryOnOpen;
  final bool onboarding;

  @override
  State<ShellScreen> createState() => _ShellScreenState();
}

class _ShellScreenState extends State<ShellScreen>
    with SingleTickerProviderStateMixin {
  AppTab _tab = AppTab.home;

  /// The page fades up when the tab changes (a hard cut reads as a glitch next
  /// to the gliding nav bar). Opacity only, 160 ms, no layout.
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: MotionDurations.quick,
    value: 1,
  );

  void _selectTab(AppTab tab) {
    if (tab == _tab) return;
    setState(() => _tab = tab);
    if (MediaQuery.disableAnimationsOf(context)) {
      _fade.value = 1;
    } else {
      _fade.forward(from: 0.35);
    }
  }

  bool _checked = false;
  late bool _onboarding = widget.onboarding;

  /// A link waiting for Start to be reachable, and whether it may be applied:
  /// only after the live-run check, onboarding and the recovery dialog.
  String? _pendingLink;
  bool _linksOpen = false;

  @override
  void initState() {
    super.initState();
    DeepLinkChannel.listen((raw) {
      _pendingLink = raw;
      _drainLink();
    });
    // Without the open check (tests) nothing can be live or recovering.
    if (!widget.checkRecoveryOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openLinks());
    }
  }

  @override
  void dispose() {
    DeepLinkChannel.stop();
    _fade.dispose();
    super.dispose();
  }

  /// Start taking links: the link that opened the app, then any that follow.
  Future<void> _openLinks({bool discard = false}) async {
    _linksOpen = true;
    final first = await DeepLinkChannel.take();
    if (!mounted) return;
    if (first != null && !discard) _pendingLink = first;
    await _drainLink();
  }

  /// A `runsupreme://start` link opens Start, pre-filled, replacing a Start
  /// already open. It never starts a run, and it is dropped while a run is
  /// live or recording is being recovered (checked against the recorder, not
  /// the controller, which only knows once attached).
  bool _draining = false;

  /// One link at a time: a newer link overwrites a waiting one, and a second
  /// call while one is applying just returns (the loop picks the newest up).
  Future<void> _drainLink() async {
    if (_draining) return;
    _draining = true;
    try {
      while (true) {
        final raw = _pendingLink;
        if (raw == null || !_linksOpen || _onboarding || !mounted) break;
        _pendingLink = null;
        await _applyLink(raw);
      }
    } finally {
      _draining = false;
    }
  }

  Future<void> _applyLink(String raw) async {
    final link = parseRunLink(raw);
    if (link == null) return;
    final RecorderStatus status;
    try {
      status = await AppServices.of(context).recorder.status();
    } catch (_) {
      return; // Cannot tell whether a run is live: fail closed.
    }
    if (!mounted) return;
    // Never navigate away from a run or its verdict: any recorder state but
    // idle, or a recording / verdict / lap-fix screen anywhere in the stack.
    if (deepLinkBlocked(
      state: status.state,
      routeNames: routeStack.namesOf(Navigator.of(context)),
    )) {
      return;
    }
    AppSettings plain(AppSettings s) =>
        s.copyWith(lastMode: RecordMode.free, goalRun: false);
    final AppSettings Function(AppSettings)? preset = switch (link.workout) {
      null => null,
      RunWorkout.easy => PlanStart.easyRun,
      _ => plain,
    };
    unawaited(
      Navigator.of(context).pushNamedAndRemoveUntil(
        Routes.start,
        (route) => route.isFirst,
        arguments: StartArgs(preset: preset, note: runLinkNote(link)),
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_checked || !widget.checkRecoveryOnOpen) return;
    _checked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _onOpen());
  }

  Future<void> _onOpen() async {
    final services = AppServices.of(context);
    final status = await services.recorder.status();
    if (!mounted) return;
    if (status.state == RecorderState.recording ||
        status.state == RecorderState.paused) {
      // A live run wins; onboarding waits for the next launch, as before.
      setState(() => _onboarding = false);
      await services.recording.attach();
      // A link never interferes with a live run: queued links are dropped.
      unawaited(_openLinks(discard: true));
      if (mounted) await Navigator.of(context).pushNamed(Routes.recording);
      return;
    }
    // Recovery is offered once onboarding is done (_finishOnboarding).
    if (_onboarding) return;
    // A resumed run ends on its verdict: a link must not replace that screen.
    final resumed = await RecoveryDialog.checkAndShow(context);
    if (mounted) setState(() {});
    if (mounted) unawaited(_openLinks(discard: resumed));
  }

  Future<void> _finishOnboarding() async {
    setState(() => _onboarding = false);
    if (!widget.checkRecoveryOnOpen) {
      unawaited(_drainLink());
      return;
    }
    // A resumed run ends on its verdict: a link must not replace that screen.
    final resumed = await RecoveryDialog.checkAndShow(context);
    if (mounted) setState(() {});
    if (mounted) unawaited(_openLinks(discard: resumed));
  }

  @override
  Widget build(BuildContext context) {
    if (_onboarding) return _OnboardingRoute(onDone: _finishOnboarding);
    // The four tab screens are on Ledger; pushed screens keep the app theme
    // until their sweep.
    return Theme(
      data: ledgerTheme(Theme.of(context)),
      child: Scaffold(
        body: FadeTransition(
          opacity: _fade,
          child: IndexedStack(
            index: _tab.index,
            children: [
              // Hidden tabs stay mounted: stop their tickers (and with them
              // Home's rotation, also under the recording screen).
              for (final (i, screen) in [
                HomeScreen(
                  now: widget.now,
                  onShowHistory: () => _selectTab(AppTab.history),
                  onShowProgress: () => _selectTab(AppTab.trend),
                ),
                HistoryScreen(onStart: () => _selectTab(AppTab.home)),
                const ProgressScreen(),
                SettingsScreen(now: widget.now),
              ].indexed)
                TickerMode(enabled: i == _tab.index, child: screen),
            ],
          ),
        ),
        bottomNavigationBar: BottomNav(current: _tab, onSelect: _selectTab),
      ),
    );
  }
}

class _OnboardingRoute extends StatelessWidget {
  const _OnboardingRoute({required this.onDone});
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    return _OnboardingIntro(
      onContinue: () async {
        // Screen 2 (plan D3): birth year, asked once, skippable.
        // Continue or Skip pop true; system back does not move on.
        final next = await Navigator.of(
          context,
        ).push<bool>(MaterialPageRoute(builder: (_) => const _BirthYearStep()));
        if (next != true || !context.mounted) return;
        // Dogfood builds only (COMPANION=1): one consent step, nothing
        // pre-selected. Skipped once answered.
        final companion = AppServices.of(context).companion;
        if (companion != null) {
          await companion.load();
          if (!context.mounted) return;
          if (!companion.asked) {
            await Navigator.of(context).push<bool>(
              MaterialPageRoute(
                builder: (_) => const CompanionScreen(onboarding: true),
              ),
            );
            // Back without answering stays on the intro.
            if (!context.mounted || !companion.asked) return;
          }
        }
        await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => const PermissionsScreen(onboarding: true),
          ),
        );
        // Only when the checklist finished it (Continue or Skip for now):
        // system back from the checklist lands on the intro, not Home.
        if (context.mounted &&
            AppServices.of(context).settings.settings.onboardingDone) {
          onDone();
        }
      },
    );
  }
}

/// Onboarding screen 1 (design brief §4.1): line, units, Continue.
class _OnboardingIntro extends StatelessWidget {
  const _OnboardingIntro({required this.onContinue});
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) => Theme(
    data: ledgerTheme(Theme.of(context)),
    child: Builder(builder: _screen),
  );

  Widget _screen(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final text = Theme.of(context).textTheme;
    final services = AppServices.of(context);
    return ListenableBuilder(
      listenable: services.settings,
      builder: (context, _) {
        final units = services.settings.settings.units;
        return Scaffold(
          body: PinnedFooterLayout(
            content: [
              const SizedBox(height: Space.x48),
              const TrackBendDrawMark(height: 96),
              const SizedBox(height: Space.x32),
              Text('TRACK PROGRESS.\nGET BETTER.', style: text.displayMedium),
              const SizedBox(height: Space.x16),
              Text(
                'See your scores. Get a clear next session.',
                style: text.bodyLarge?.copyWith(color: t.inkSecondary),
              ),
              const SizedBox(height: Space.x24),
            ],
            footer: [
              Row(
                children: [
                  for (final u in Units.values) ...[
                    Expanded(
                      child: _UnitChip(
                        label: u == Units.km ? 'km' : 'mi',
                        selected: units == u,
                        onTap: () => services.settings.update(
                          (s) => s.copyWith(units: u),
                        ),
                      ),
                    ),
                    if (u == Units.km) const SizedBox(width: Space.x12),
                  ],
                ],
              ),
              const SizedBox(height: Space.x24),
              FilledButton(
                onPressed: onContinue,
                child: const Text('CONTINUE'),
              ),
              const SizedBox(height: Space.x24),
            ],
          ),
        );
      },
    );
  }
}

class _UnitChip extends StatelessWidget {
  const _UnitChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Radii.button),
        child: Container(
          height: 56,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: t.bgRaised,
            borderRadius: BorderRadius.circular(Radii.button),
            border: Border.all(
              color: selected
                  ? t.inkPrimary
                  : onLedger(t)
                  ? Colors.transparent
                  : t.lineHair,
              width: 2,
            ),
          ),
          child: Text(
            label,
            style: RunSoloType.title28.copyWith(
              color: selected ? t.inkPrimary : t.inkSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Onboarding screen 2: birth year for the 220 − age max HR fallback.
/// Skippable; the default 190 applies until a strap or a typed value wins.
class _BirthYearStep extends StatefulWidget {
  const _BirthYearStep();

  @override
  State<_BirthYearStep> createState() => _BirthYearStepState();
}

class _BirthYearStepState extends State<_BirthYearStep> {
  final _ctl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: ledgerTheme(Theme.of(context)),
    child: Builder(builder: _screen),
  );

  Widget _screen(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final text = Theme.of(context).textTheme;
    final services = AppServices.of(context);
    return Scaffold(
      body: PinnedFooterLayout(
        content: [
          const SizedBox(height: Space.x48),
          Text('YOUR BIRTH YEAR', style: text.displayMedium),
          const SizedBox(height: Space.x16),
          Text(
            'Sets a starting max heart rate (220 minus age) for the '
            'zones. A strap reading or a typed value in Settings '
            'overrides it. Also used to compare your fitness with '
            'people your age. Optional.',
            style: text.bodyLarge?.copyWith(color: t.inkSecondary),
          ),
          const SizedBox(height: Space.x24),
          TextField(
            key: const ValueKey('birth-year'),
            controller: _ctl,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            maxLength: 4,
            style: RunSoloType.display44.copyWith(color: t.inkPrimary),
            decoration: InputDecoration(
              hintText: 'e.g. 1985',
              hintStyle: RunSoloType.body17.copyWith(
                color: t.inkMuted,
                fontStyle: FontStyle.italic,
              ),
              counterText: '',
              errorText: _error,
              filled: true,
              fillColor: t.bgRaised,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: Space.x16,
                vertical: Space.x12,
              ),
              // Ledger: a filled field; focus and error keep their rings.
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(Radii.button),
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(Radii.button),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(Radii.button),
                borderSide: BorderSide(color: t.accentArc, width: 3),
              ),
              errorBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(Radii.button),
                borderSide: BorderSide(color: t.semDanger, width: 2),
              ),
              focusedErrorBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(Radii.button),
                borderSide: BorderSide(color: t.semDanger, width: 3),
              ),
            ),
          ),
          const SizedBox(height: Space.x24),
        ],
        footer: [
          FilledButton(
            onPressed: () async {
              final v = int.tryParse(_ctl.text);
              final year = services.now().year;
              if (v == null || !MaxHrRules.validBirthYear(v, year)) {
                setState(() => _error = 'Enter a four-digit year.');
                return;
              }
              await services.settings.update((s) => s.copyWith(birthYear: v));
              if (context.mounted) Navigator.of(context).pop(true);
            },
            child: const Text('CONTINUE'),
          ),
          const SizedBox(height: Space.x12),
          Center(
            child: TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(
                'Skip',
                style: text.labelLarge?.copyWith(color: t.inkSecondary),
              ),
            ),
          ),
          const SizedBox(height: Space.x24),
        ],
      ),
    );
  }
}
