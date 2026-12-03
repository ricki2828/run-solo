import 'package:flutter/material.dart';

import '../model/health_age.dart';
import '../overlay_controller.dart';
import '../theme/overlay_theme.dart';

/// Health Age. Leads with the 28-day change, then the number with its band.
/// Three honest states: a number, an offset only (no age or sex on the
/// server), or what is still missing.
class HealthAgeTile extends StatelessWidget {
  const HealthAgeTile({super.key, required this.controller});

  final OverlayController controller;

  static const String disclaimer = 'A wellness estimate. Not a medical device.';

  /// A signed number of years with a real minus sign: "−2.8 y", "+0.4 y".
  static String years(double v) {
    final r = (v * 10).round() / 10;
    final s = r.abs().toStringAsFixed(1);
    return r < 0 ? '−$s y' : (r > 0 ? '+$s y' : '$s y');
  }

  /// What a `why` code means, in plain words.
  static String needText(String code) => switch (code) {
    'need_vo2' => 'A recent fitness (VO2) estimate from a run or a Cooper test',
    'need_answers' => 'Check-in answers on 4 of the last 7 days',
    'need_profile' => 'Your birth year and sex, with "Health Age uses my birth year and sex" on',
    'need_run' => 'A run in the last 28 days',
    _ => 'A little more data',
  };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!controller.visible) return const SizedBox.shrink();
        final th = OverlayTheme.of(context);
        final snap = controller.snapshot!;
        final h = snap.healthAge;
        return Container(
          key: const ValueKey('overlay-health-age-tile'),
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: th.surface,
            border: Border.all(color: th.hair),
            borderRadius: BorderRadius.circular(14),
          ),
          child: h == null || !h.hasNumber
              ? _Missing(why: snap.why)
              : _Number(h: h),
        );
      },
    );
  }
}

class _Missing extends StatelessWidget {
  const _Missing({required this.why});
  final List<String> why;

  @override
  Widget build(BuildContext context) {
    final th = OverlayTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('HEALTH AGE', style: th.micro),
        const SizedBox(height: 6),
        Text(
          'Not enough yet',
          key: const ValueKey('overlay-health-age-missing'),
          style: th.title,
        ),
        const SizedBox(height: 6),
        Text('Still needed:', style: th.label),
        for (final w in why.isEmpty ? const ['other'] : why)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 7),
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: th.inkMuted,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(HealthAgeTile.needText(w), style: th.body),
                ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        Text(HealthAgeTile.disclaimer, style: th.label),
      ],
    );
  }
}

class _Number extends StatelessWidget {
  const _Number({required this.h});
  final HealthAge h;

  @override
  Widget build(BuildContext context) {
    final th = OverlayTheme.of(context);
    final change = h.changeVs28d;
    final hasValue = h.value != null;
    final String caption;
    if (change == null) {
      caption = '28-day change shows after four weeks';
    } else if (change.abs() < 0.05) {
      caption = 'no change in 28 days';
    } else if (change < 0) {
      caption = 'younger than 28 days ago';
    } else {
      caption = 'older than 28 days ago';
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('HEALTH AGE', style: th.micro),
        const SizedBox(height: 6),
        if (change != null) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                HealthAgeTile.years(change),
                key: const ValueKey('overlay-health-age-change'),
                style: th.number,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(caption, style: th.label.copyWith(color: th.ink)),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        if (hasValue)
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                h.value!.toStringAsFixed(1),
                key: const ValueKey('overlay-health-age-value'),
                style: change == null
                    ? th.number
                    : th.title.copyWith(fontSize: 28),
              ),
              const SizedBox(width: 6),
              Text('±${_band(h.bandY)} y', style: th.body),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  h.chronoAge == null ? '' : 'you are ${h.chronoAge}',
                  style: th.label,
                ),
              ),
            ],
          )
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                HealthAgeTile.years(h.offsetY!),
                key: const ValueKey('overlay-health-age-offset'),
                style: change == null
                    ? th.number
                    : th.title.copyWith(fontSize: 28),
              ),
              const SizedBox(width: 8),
              Text('vs your age', style: th.body),
              const SizedBox(width: 8),
              Text('±${_band(h.bandY)} y', style: th.label),
            ],
          ),
        if (change == null) ...[
          const SizedBox(height: 4),
          Text(caption, style: th.label),
        ],
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: Text(HealthAgeTile.disclaimer, style: th.label)),
            if (h.factors.isNotEmpty)
              TextButton(
                key: const ValueKey('overlay-why-button'),
                onPressed: () => showWhyThisNumber(context, h),
                child: Text(
                  'Why this number',
                  style: th.label.copyWith(
                    color: th.ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  static String _band(double b) =>
      b == b.roundToDouble() ? b.toInt().toString() : b.toStringAsFixed(1);
}

String _factorName(String key) => switch (key) {
  'vo2' => 'Fitness (VO2)',
  'z13' => 'Easy and steady running',
  'z45' => 'Hard running',
  'alcohol' => 'Alcohol',
  'sleep' => 'Enough sleep',
  'food' => 'Ate healthy',
  'rhr' => 'Resting HR',
  'hrv' => 'HRV',
  'sleep_dur' => 'Sleep',
  'sleep_reg' => 'Sleep timing',
  'steps' => 'Steps',
  'strength' => 'Strength',
  _ => 'Other',
};

String _statusWords(FactorStatus s) => switch (s) {
  FactorStatus.ok => 'Counted',
  FactorStatus.estimated => 'Estimated',
  FactorStatus.missing => 'Missing',
};

/// The "Why this number" sheet: each factor, the years it adds or takes off,
/// and whether it was counted, estimated or missing.
Future<void> showWhyThisNumber(BuildContext context, HealthAge h) {
  final th = OverlayTheme.of(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: th.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => SafeArea(
      child: Padding(
        key: const ValueKey('overlay-why-sheet'),
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Why this number', style: th.title),
            const SizedBox(height: 4),
            if (h.label.isNotEmpty) Text(h.label, style: th.label),
            const SizedBox(height: 12),
            for (final f in h.factors)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Expanded(child: Text(_factorName(f.key), style: th.body)),
                    Text(
                      f.status == FactorStatus.missing
                          ? 'not counted'
                          : HealthAgeTile.years(f.years),
                      style: th.body.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: th.surfaceSunken,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: th.hair),
                      ),
                      child: Text(_statusWords(f.status), style: th.label),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Text(HealthAgeTile.disclaimer, style: th.label),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text('Close', style: th.label.copyWith(color: th.ink)),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
