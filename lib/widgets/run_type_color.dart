import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../platform/gateway.dart';
import '../state/history_store.dart';
import '../theme/theme.dart';

/// The Aurora run-type colour: only ever on the session name and the
/// figures, never on the title's time-of-day word.
Color runTypeColor(RunSummary run, RunSoloTokens t) => switch (run.mode) {
  RecordMode.free || RecordMode.treadmill => t.typeFree,
  RecordMode.laps when run.spec?.templateId == engine.SessionSpec.broncoId =>
    t.typeTests,
  RecordMode.laps => t.typeLaps,
  RecordMode.cooper => t.typeTests,
  RecordMode.trail => t.typeTrail,
  RecordMode.intervals when run.spec?.isGoal == true || run.isParkrun =>
    t.typeGoal,
  RecordMode.intervals => t.typeIntervals,
};
