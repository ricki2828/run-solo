/// "Use Health Supreme for strap HR" (Wave 2A slice 2, `live_hr_v1`).
///
/// The recorder is Kotlin (a foreground service), so the choice is stored
/// natively and read there when a run starts. This is only the toggle's
/// window onto it. Absent channel, error or an unverified Health all mean
/// "not available": the setting is hidden and the recorder uses the strap
/// exactly as before.
library;

import 'package:flutter/services.dart';

import 'health_app.dart';

/// What the Settings toggle needs.
class HsLiveHrState {
  const HsLiveHrState({required this.available, required this.enabled});

  /// Health Supreme is installed and passed the package + signing-cert pin.
  final bool available;

  /// What the next run will do (default ON when [available], unless the
  /// user switched it off).
  final bool enabled;

  static const HsLiveHrState unavailable = HsLiveHrState(
    available: false,
    enabled: false,
  );

  /// Strict: anything but the exact shape is [unavailable].
  static HsLiveHrState fromReply(Object? reply) {
    if (reply is! Map) return unavailable;
    final available = reply['available'];
    final enabled = reply['enabled'];
    if (available is! bool || enabled is! bool) return unavailable;
    return HsLiveHrState(available: available, enabled: available && enabled);
  }
}

abstract final class HsLiveHr {
  static Future<HsLiveHrState> state() async {
    try {
      return HsLiveHrState.fromReply(
        await HealthApp.channel.invokeMethod<Object?>('liveHrState'),
      );
    } on PlatformException {
      return HsLiveHrState.unavailable;
    } on MissingPluginException {
      return HsLiveHrState.unavailable;
    }
  }

  /// The user's explicit choice; takes effect from the next run.
  static Future<void> set(bool on) async {
    try {
      await HealthApp.channel.invokeMethod<void>('setLiveHrOverride', on);
    } on PlatformException {
      // The toggle re-reads the state, so a failed write shows as unchanged.
    } on MissingPluginException {
      // As above.
    }
  }
}
