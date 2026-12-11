import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import '../data/chat_models.dart';

/// The speaker, as the player needs it.
abstract interface class AudioOut {
  Stream<Duration> get position;

  Stream<void> get completed;

  Future<void> play(String path);

  Future<void> pause();

  Future<void> resume();

  Future<void> stop();

  Future<void> dispose();
}

class DeviceAudioOut implements AudioOut {
  DeviceAudioOut() : _player = AudioPlayer()..setReleaseMode(ReleaseMode.stop);

  final AudioPlayer _player;

  @override
  Stream<Duration> get position => _player.onPositionChanged;

  @override
  Stream<void> get completed => _player.onPlayerComplete;

  @override
  Future<void> play(String path) => _player.play(DeviceFileSource(path));

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> resume() => _player.resume();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> dispose() => _player.dispose();
}

/// The note playing (or paused) and how far in it is.
@immutable
class VoicePlayback {
  const VoicePlayback(
    this.messageId, {
    required this.playing,
    this.position = Duration.zero,
  });

  final String messageId;
  final bool playing;
  final Duration position;

  VoicePlayback copyWith({bool? playing, Duration? position}) => VoicePlayback(
    messageId,
    playing: playing ?? this.playing,
    position: position ?? this.position,
  );
}

/// Plays voice notes, one at a time; a note not on the phone yet is fetched first.
class VoicePlayer {
  VoicePlayer({required this.out, required this.file}) {
    _subs
      ..add(
        out.position.listen((d) {
          final now = this.now.value;
          if (now != null) this.now.value = now.copyWith(position: d);
        }),
      )
      ..add(out.completed.listen((_) => now.value = null));
  }

  final AudioOut out;

  /// The note's audio file on this phone (fetching it if needed); null when it cannot be had.
  final Future<String?> Function(ChatMessage) file;

  final now = ValueNotifier<VoicePlayback?>(null);

  /// The last note that could not be played (its message id).
  final failed = ValueNotifier<String?>(null);

  final _subs = <StreamSubscription<Object?>>[];

  Future<void> toggle(ChatMessage m) async {
    final current = now.value;
    if (current != null && current.messageId == m.id) {
      if (current.playing) {
        await out.pause();
      } else {
        await out.resume();
      }
      now.value = current.copyWith(playing: !current.playing);
      return;
    }
    if (current != null) await out.stop();
    now.value = null;
    final path = await file(m);
    if (path == null) {
      failed.value = m.id;
      return;
    }
    failed.value = null;
    now.value = VoicePlayback(m.id, playing: true);
    try {
      await out.play(path);
    } catch (e) {
      debugPrint('[voice] play failed: $e');
      now.value = null;
      failed.value = m.id;
    }
  }

  Future<void> stop() async {
    if (now.value == null) return;
    await out.stop();
    now.value = null;
  }

  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await out.dispose();
    now.dispose();
    failed.dispose();
  }
}
