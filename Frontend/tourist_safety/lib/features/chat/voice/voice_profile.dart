import '../transport/chat_transport_selector.dart';

enum VoiceCodec { aacLc, opus }

/// How a voice note is recorded (design D4): good quality for the backend, small enough for one
/// Bluetooth envelope (24 KB) when there is no internet.
class VoiceProfile {
  const VoiceProfile._(
    this.codec,
    this.bitRate,
    this.maxLength,
    this.extension,
  );

  final VoiceCodec codec;
  final int bitRate;
  final Duration maxLength;
  final String extension;

  int get sampleRate => 16000;

  /// The audio's size at full length (before its container).
  int get maxBytes => bitRate * maxLength.inSeconds ~/ 8;

  static const online = VoiceProfile._(
    VoiceCodec.aacLc,
    24000,
    Duration(minutes: 2),
    'm4a',
  );

  /// Opus at 8 kbps: speech stays clear and 20 s is about 20 KB.
  static const nearby = VoiceProfile._(
    VoiceCodec.opus,
    8000,
    Duration(seconds: 20),
    'ogg',
  );

  /// Android 8 and 9 have no Opus encoder: AAC-LC at its lowest usable rate, for half as long.
  static const nearbyAac = VoiceProfile._(
    VoiceCodec.aacLc,
    16000,
    Duration(seconds: 10),
    'm4a',
  );

  static VoiceProfile forRoute(
    ChatRoute route, {
    required bool opusSupported,
  }) => switch (route) {
    ChatRoute.internet => online,
    ChatRoute.mesh => opusSupported ? nearby : nearbyAac,
  };
}
