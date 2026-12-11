import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/chat/crypto/chat_crypto.dart';
import 'package:tourist_safety/features/chat/transport/chat_transport_selector.dart';
import 'package:tourist_safety/features/chat/voice/voice_profile.dart';
import 'package:tourist_safety/features/chat/voice/waveform.dart';

void main() {
  group('profiles', () {
    test('online: AAC-LC, 16 kHz mono, 24 kbps, up to 2 minutes', () {
      final p = VoiceProfile.forRoute(ChatRoute.internet, opusSupported: true);
      expect(
        (p.codec, p.sampleRate, p.bitRate, p.maxLength, p.extension),
        (VoiceCodec.aacLc, 16000, 24000, const Duration(minutes: 2), 'm4a'),
      );
    });

    test(
      'offline: Opus, up to 20 seconds; AAC for 10 s where Android has no Opus encoder',
      () {
        final opus = VoiceProfile.forRoute(ChatRoute.mesh, opusSupported: true);
        expect(
          (opus.codec, opus.maxLength, opus.extension),
          (VoiceCodec.opus, const Duration(seconds: 20), 'ogg'),
        );
        final aac = VoiceProfile.forRoute(ChatRoute.mesh, opusSupported: false);
        expect(
          (aac.codec, aac.maxLength),
          (VoiceCodec.aacLc, const Duration(seconds: 10)),
        );
      },
    );

    test(
      'a full-length offline note fits one Bluetooth envelope, with room for its container and details',
      () {
        for (final p in [VoiceProfile.nearby, VoiceProfile.nearbyAac]) {
          final worst =
              p.maxBytes * 1.1 +
              600; // container overhead, message JSON with waveform
          expect(
            worst,
            lessThan(ChatCrypto.maxEnvelope - ChatCrypto.overhead),
            reason: p.extension,
          );
        }
      },
    );
  });

  group('waveform', () {
    test(
      'loudness in dBFS becomes 0..1 bars: silence at -60 and below, full at 0',
      () {
        expect(levelsFromDb([-160, -60, -30, 0, 5], bars: 5), [
          0,
          0,
          0.5,
          1,
          1,
        ]);
      },
    );

    test(
      'a long note is squeezed into the bar count by its peaks; a short one is stretched',
      () {
        final long = levelsFromDb([
          for (var i = 0; i < 100; i++) i.isEven ? -60.0 : 0.0,
        ], bars: 10);
        expect(
          long,
          List.filled(10, 1.0),
          reason: 'each bar shows its loudest moment',
        );
        expect(levelsFromDb([-60, 0], bars: 4), [0, 0, 1, 1]);
        expect(levelsFromDb([], bars: 4), isEmpty);
      },
    );

    test('bars travel as base64, one byte each, within 64 characters', () {
      final bars = levelsFromDb([
        for (var i = 0; i < 300; i++) -60.0 + (i % 61),
      ], bars: waveformBars);
      final text = encodeWave(bars);
      expect(text.length, lessThanOrEqualTo(64));
      final back = decodeWave(text);
      expect(back, hasLength(waveformBars));
      for (var i = 0; i < bars.length; i++) {
        expect(back[i], closeTo(bars[i], 1 / 255));
      }
      expect(decodeWave(null), isEmpty);
      expect(decodeWave('not base64!'), isEmpty);
    });
  });
}
