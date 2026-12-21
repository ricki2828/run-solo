import 'package:flutter/services.dart';

/// `runsupreme://` links from Android (MainActivity). [take] returns the link
/// that opened the app, once; [listen] gets one that arrives while it runs.
/// Strings only: parsing and clamping is `parseRunLink`.
abstract final class DeepLinkChannel {
  static const MethodChannel channel = MethodChannel('app.runsupreme/links');

  static Future<String?> take() async {
    try {
      return await channel.invokeMethod<String>('take');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  static void listen(void Function(String link) onLink) {
    channel.setMethodCallHandler((call) async {
      final arg = call.arguments;
      if (call.method == 'link' && arg is String) onLink(arg);
      return null;
    });
  }

  static void stop() => channel.setMethodCallHandler(null);
}
