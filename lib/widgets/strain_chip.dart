/// The strain Health Supreme scored for a run, as a small chip.
library;

import 'package:flutter/material.dart';

import '../state/session_strain_store.dart';

/// `11.4`, or `~11.4` when under 95 % of the run had band HR.
String strainText(StrainRecord r) => '';

/// Whether to say "waiting for band": no value, Health installed, run ended
/// under 24 h ago.
bool strainWaiting({
  required StrainRecord? record,
  required bool hsInstalled,
  required DateTime runEnd,
  required DateTime now,
}) => false;

class StrainChip extends StatelessWidget {
  const StrainChip({super.key, required this.record, this.ink});
  final StrainRecord? record;
  final Color? ink;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class StrainWaitingNote extends StatelessWidget {
  const StrainWaitingNote({
    super.key,
    required this.runEnd,
    required this.now,
    required this.installed,
    this.ink,
  });
  final DateTime runEnd;
  final DateTime now;
  final Future<bool> Function() installed;
  final Color? ink;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
