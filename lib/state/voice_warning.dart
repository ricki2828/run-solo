/// Whether the runner will hear the coach, asked on the Ready screen: the
/// voice setting and the phone's media volume (Android only).
library;

import 'package:flutter/services.dart';

/// The media stream, which the spoken cues and beeps play on.
class MediaVolume {
  const MediaVolume({
    required this.volume,
    required this.max,
    required this.muted,
  });

  final int volume;
  final int max;
  final bool muted;
}

enum VoiceWarning { cuesOff, volumeOff }

/// Null [media] is "cannot tell" (iOS, tests, a failed call): no warning.
VoiceWarning? voiceWarning({required bool cues, MediaVolume? media}) {
  if (media == null) return null;
  if (!cues) return VoiceWarning.cuesOff;
  if (media.muted || media.volume <= 0) return VoiceWarning.volumeOff;
  return null;
}

abstract class MediaAudio {
  /// Null when it cannot be read. Never throws.
  Future<MediaVolume?> read();

  /// Unmutes the media stream and sets it to about half. Never throws.
  Future<void> raise();

  /// "Pause music for spoken coaching", kept by native. Never throws.
  Future<void> setPauseMusic(bool on);
}

class NoMediaAudio implements MediaAudio {
  const NoMediaAudio();

  @override
  Future<MediaVolume?> read() async => null;

  @override
  Future<void> raise() async {}

  @override
  Future<void> setPauseMusic(bool on) async {}
}

/// MainActivity.kt's `app.runsolo/audio`; iOS has no handler, so reads null.
class ChannelMediaAudio implements MediaAudio {
  const ChannelMediaAudio();

  static const MethodChannel _channel = MethodChannel('app.runsolo/audio');

  @override
  Future<MediaVolume?> read() async {
    try {
      final m = await _channel.invokeMapMethod<String, Object?>('mediaVolume');
      if (m == null) return null;
      return MediaVolume(
        volume: m['volume']! as int,
        max: m['max']! as int,
        muted: m['muted']! as bool,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> raise() async {
    try {
      await _channel.invokeMethod<void>('raiseMediaVolume');
    } catch (_) {
      // The volume keys still work.
    }
  }

  @override
  Future<void> setPauseMusic(bool on) async {
    try {
      await _channel.invokeMethod<void>('setPauseMusic', on);
    } catch (_) {
      // Native keeps its last value (default on).
    }
  }
}
