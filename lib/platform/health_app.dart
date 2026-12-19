import 'package:flutter/services.dart';

/// Health Supreme on this phone: is it installed, and open it. Android answers
/// by package (MainActivity); anything else, or an error, is "not installed".
abstract final class HealthApp {
  static const MethodChannel channel = MethodChannel(
    'app.runsupreme/health_app',
  );

  static Future<bool> installed() async {
    try {
      return await channel.invokeMethod<bool>('installed') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Opens Health on a typed `healthsupreme://` [link] (see deep_links.dart).
  /// Falls back to the plain launcher when [link] is null or invalid, no
  /// activity there handles it (an older Health) or the call fails.
  static Future<void> openLink(String? link) async {
    if (link != null) {
      try {
        if (await channel.invokeMethod<bool>('openLink', link) ?? false) return;
      } on PlatformException {
        // Fall through to the launcher.
      } on MissingPluginException {
        // As above.
      }
    }
    await open();
  }

  /// Opens Health on its first screen (Today). Quiet if it just went away.
  static Future<void> open() async {
    try {
      await channel.invokeMethod<void>('open');
    } on PlatformException {
      // Nothing to say: the chip goes on the next resume.
    } on MissingPluginException {
      // As above.
    }
  }
}
