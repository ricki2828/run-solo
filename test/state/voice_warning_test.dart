import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/state/voice_warning.dart';

void main() {
  const loud = MediaVolume(volume: 7, max: 15, muted: false);
  const zero = MediaVolume(volume: 0, max: 15, muted: false);
  const muted = MediaVolume(volume: 7, max: 15, muted: true);

  test('no reading (iOS, tests, a failed channel) warns of nothing', () {
    expect(voiceWarning(cues: true, media: null), isNull);
    expect(voiceWarning(cues: false, media: null), isNull);
  });

  test('voice cues off comes first, whatever the volume', () {
    expect(voiceWarning(cues: false, media: loud), VoiceWarning.cuesOff);
    expect(voiceWarning(cues: false, media: zero), VoiceWarning.cuesOff);
  });

  test('media volume at zero or muted warns', () {
    expect(voiceWarning(cues: true, media: zero), VoiceWarning.volumeOff);
    expect(voiceWarning(cues: true, media: muted), VoiceWarning.volumeOff);
    expect(voiceWarning(cues: true, media: loud), isNull);
  });
}
