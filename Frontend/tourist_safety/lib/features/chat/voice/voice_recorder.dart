import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';

import '../transport/chat_transport_selector.dart';
import 'voice_profile.dart';
import 'waveform.dart';

/// The microphone permission: given, refused this time (asking again shows Android's question),
/// or refused for good (only Settings can give it now).
enum MicAccess { granted, denied, blocked }

/// A finished recording, ready to send.
class VoiceClip {
  const VoiceClip({
    required this.path,
    required this.durationMs,
    required this.waveform,
  });

  final String path;
  final int durationMs;

  /// Encoded bars ([encodeWave]).
  final String waveform;
}

/// Records one voice note at a time with the profile the current route needs, reporting live
/// loudness for the recording UI and stopping by itself at the profile's length limit.
class VoiceRecorder {
  VoiceRecorder({AudioRecorder? recorder})
    : _recorder = recorder ?? AudioRecorder();

  final AudioRecorder _recorder;
  final _levels = StreamController<double>.broadcast();
  final _samples = <double>[];
  StreamSubscription<Amplitude>? _amp;
  Timer? _limit;
  Stopwatch? _clock;
  String? _path;
  VoiceProfile? _profile;
  Completer<VoiceClip?>? _autoStopped;

  /// Live loudness, 0..1, about ten times a second while recording.
  Stream<double> get levels => _levels.stream;

  bool get recording => _path != null;

  Duration get elapsed => _clock?.elapsed ?? Duration.zero;

  /// The current note's length limit.
  Duration get maxLength => _profile?.maxLength ?? Duration.zero;

  /// Completes when the length limit stopped the note (the UI then sends it).
  Future<VoiceClip?> get autoStopped => _autoStopped?.future ?? Future.value();

  /// Asks for the microphone if needed.
  Future<MicAccess> access() async {
    var status = await Permission.microphone.status;
    if (!status.isGranted) status = await Permission.microphone.request();
    if (status.isGranted) return MicAccess.granted;
    // After "Don't allow" twice Android stops showing the question: only Settings can grant it.
    return status.isPermanentlyDenied ? MicAccess.blocked : MicAccess.denied;
  }

  Future<void> start(ChatRoute route) async {
    if (recording) return;
    final opus =
        route == ChatRoute.mesh &&
        await _recorder.isEncoderSupported(AudioEncoder.opus);
    final profile = _profile = VoiceProfile.forRoute(
      route,
      opusSupported: opus,
    );
    // Kept with the user's chat files (deleted at sign-out), not in temp: a note waiting for the
    // internet must still be there when it goes.
    final dir = Directory(
      p.join((await getApplicationSupportDirectory()).path, 'chat_voice'),
    );
    await dir.create(recursive: true);
    final path = p.join(dir.path, '${const Uuid().v7()}.${profile.extension}');
    await _recorder.start(
      RecordConfig(
        encoder: profile.codec == VoiceCodec.opus
            ? AudioEncoder.opus
            : AudioEncoder.aacLc,
        bitRate: profile.bitRate,
        sampleRate: profile.sampleRate,
        numChannels: 1,
        autoGain: true,
        noiseSuppress: true,
      ),
      path: path,
    );
    _path = path;
    _samples.clear();
    _clock = Stopwatch()..start();
    _autoStopped = Completer();
    _amp = _recorder
        .onAmplitudeChanged(const Duration(milliseconds: 100))
        .listen((a) {
          _samples.add(a.current);
          final bars = levelsFromDb([a.current], bars: 1);
          if (bars.isNotEmpty && !_levels.isClosed) _levels.add(bars.first);
        });
    _limit = Timer(profile.maxLength, () async {
      final clip = await stop();
      if (!(_autoStopped?.isCompleted ?? true)) _autoStopped!.complete(clip);
    });
  }

  /// Ends the note; null when it was too short to keep (under half a second) or failed.
  Future<VoiceClip?> stop() async {
    final path = _path;
    if (path == null) return null;
    final ms = _clock?.elapsedMilliseconds ?? 0;
    _reset();
    String? saved;
    try {
      saved = await _recorder.stop();
    } catch (e) {
      debugPrint('[voice] stop failed: $e');
    }
    final file = File(saved ?? path);
    if (ms < 500 || !await file.exists()) {
      if (await file.exists()) await file.delete();
      return null;
    }
    final clip = VoiceClip(
      path: file.path,
      durationMs: ms,
      waveform: encodeWave(levelsFromDb(_samples)),
    );
    if (!(_autoStopped?.isCompleted ?? true)) _autoStopped!.complete(clip);
    return clip;
  }

  /// Throws the note away.
  Future<void> cancel() async {
    if (_path == null) return;
    _reset();
    try {
      await _recorder.cancel();
    } catch (e) {
      debugPrint('[voice] cancel failed: $e');
    }
    if (!(_autoStopped?.isCompleted ?? true)) _autoStopped!.complete(null);
  }

  void _reset() {
    _limit?.cancel();
    unawaited(_amp?.cancel());
    _amp = null;
    _clock?.stop();
    _path = null;
  }

  Future<void> dispose() async {
    await cancel();
    await _levels.close();
    await _recorder.dispose();
  }
}
