import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../app/format.dart';
import '../app/routes.dart';
import '../app/services.dart';
import '../platform/gateway.dart';
import '../state/history_store.dart';
import '../state/max_hr.dart';
import '../state/resting_hr.dart';
import '../theme/theme.dart';
import 'section_card.dart';

/// The panel's figures for [d] from the runner's own settings, or null when
/// it is not a test or a hard effort ([engine.HowHard]).
engine.HowHard? howHardOf(
  RunDetail d,
  AppServices services, {
  int? storeRestingHr,
}) {
  // A test with no result (paused, cut short) is not shown as a test.
  if (d.summary.mode == RecordMode.cooper &&
      d.analysis.cooper?.invalid != null) {
    return null;
  }
  final max = services.maxHr;
  return engine.HowHard.of(
    d.run,
    runModeOf(d.summary.mode),
    maxHr: max.maxHr,
    maxKnown: max.source != MaxHrSource.fallback,
    zones: services.hrZones,
    restingHr: storeRestingHr ?? services.settings.settings.restingHr,
  );
}

String _minutes(int seconds) =>
    seconds < 60 ? '$seconds s' : '${(seconds / 60).round()} min';

/// Two lines, so a narrow screen never breaks one figure in two: the share
/// and drift, then the zones with any time in them.
String howHardLine(engine.HowHard h) {
  final share = [
    '${h.percent}% of ${h.ofReserve ? 'heart rate reserve' : 'max HR'}',
    if (h.driftPct case final d?) 'drift $d%',
  ].join(' · ');
  final zones = [
    if (h.z4Seconds > 0) 'Z4 ${_minutes(h.z4Seconds)}',
    if (h.z5Seconds > 0) 'Z5 ${_minutes(h.z5Seconds)}',
  ].join(' · ');
  return '$share\n${zones.isEmpty ? 'No time in Z4 or Z5' : zones}';
}

/// Where the resting HR behind the figures came from, in one line.
String restingSourceLine({
  StoreRestingHr? store,
  int? typed,
  bool storeEmpty = false,
}) {
  if (storeEmpty) {
    return 'Health Connect: no resting HR in the '
        '${StoreRestingHr.windowDays} days. '
        '${restingSourceLine(typed: typed)}';
  }
  if (store != null && !store.enough) {
    return 'Health Connect: only ${store.days} '
        '${store.days == 1 ? 'day' : 'days'} of resting HR. '
        '${restingSourceLine(typed: typed)}';
  }
  if (store != null) {
    final span = store.first == store.last
        ? Fmt.dayMonth(store.last)
        : '${Fmt.dayMonth(store.first)} to ${Fmt.dayMonth(store.last)}';
    return 'Resting HR ${store.bpm}: Health Connect median, '
        '${store.days} days, $span.';
  }
  if (typed != null) return 'Resting HR $typed, typed in Settings.';
  return 'Add resting HR for reserve.';
}

/// "How hard": beside a 12-minute test or a hard effort. Resting HR comes
/// from Health Connect, else the typed one; with neither, % of max.
class HowHardCard extends StatefulWidget {
  const HowHardCard({
    super.key,
    required this.detail,
    this.padding = const EdgeInsets.only(bottom: Space.x16),
  });
  final RunDetail detail;
  final EdgeInsets padding;

  @override
  State<HowHardCard> createState() => _HowHardCardState();
}

class _HowHardCardState extends State<HowHardCard> {
  StoreRestingHr? _store;

  /// The store is there and the runner has not opted in, or the read is not
  /// allowed.
  bool _offer = false;

  /// Read, and nothing plausible in the window.
  bool _empty = false;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked || howHardOf(widget.detail, AppServices.of(context)) == null) {
      return;
    }
    _asked = true;
    _read();
  }

  Future<void> _read() async {
    final services = AppServices.of(context);
    final health = services.health;
    final end = widget.detail.run.end;
    final status = await health.status();
    if (status.availability != HealthAvailability.available || !mounted) return;
    // Only after the in-app tap: a permission granted in the store's own
    // settings is not enough.
    if (!services.settings.settings.restingFromStore) {
      setState(() => _offer = true);
      return;
    }
    final read = await health.readRestingHr(
      end.subtract(const Duration(days: StoreRestingHr.windowDays)),
      end,
    );
    if (!mounted) return;
    setState(() {
      _offer = !read.granted;
      _store = read.granted ? StoreRestingHr.of(read.samples, end) : null;
      _empty = read.granted && _store == null;
    });
  }

  Future<void> _allow() async {
    final services = AppServices.of(context);
    if (!await services.health.requestRestingAccess()) return;
    await services.settings.update((s) => s.copyWith(restingFromStore: true));
    if (mounted) await _read();
  }

  @override
  Widget build(BuildContext context) {
    final services = AppServices.of(context);
    final max = services.maxHr;
    // A stored value at or above max cannot make a reserve: not used.
    final usable = _store != null && _store!.bpm < max.maxHr ? _store : null;
    // Too few days: said in the line, but not used.
    final stored = usable != null && usable.enough ? usable : null;
    final h = howHardOf(widget.detail, services, storeRestingHr: stored?.bpm);
    if (h == null) return const SizedBox.shrink();
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final fallback = max.source == MaxHrSource.fallback;
    final small = RunSoloType.label13.copyWith(color: t.inkSecondary);
    return Padding(
      padding: widget.padding,
      child: SectionCard(
        key: const ValueKey('how-hard'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              h.isTest ? 'How hard the 12 minutes were' : 'How hard',
              style: RunSoloType.heading19.copyWith(color: t.inkPrimary),
            ),
            const SizedBox(height: Space.x8),
            Text(
              howHardLine(h),
              style: RunSoloType.body15.copyWith(color: t.inkPrimary),
            ),
            const SizedBox(height: Space.x4),
            InkWell(
              onTap: () => Navigator.of(context).pushNamed(Routes.settings),
              child: Text(
                fallback
                    ? 'Max HR ${max.maxHr} is a default. Set yours'
                    : 'From this run\'s heart rate, max ${max.maxHr}. '
                          '${restingSourceLine(store: usable, typed: services.settings.settings.restingHr, storeEmpty: _empty)}'
                          // The share is capped at 100: a max set too low.
                          '${h.percent >= 100 ? ' Your max HR may be set too low.' : ''}',
                style: small,
              ),
            ),
            if (_offer)
              TextButton(
                key: const ValueKey('how-hard-health'),
                onPressed: _allow,
                child: const Text('Use resting HR from Health Connect'),
              ),
          ],
        ),
      ),
    );
  }
}
