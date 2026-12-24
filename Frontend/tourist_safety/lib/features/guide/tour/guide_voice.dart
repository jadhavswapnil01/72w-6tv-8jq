import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../ai/assistant/assistant_language.dart';
import '../../ai/assistant/voice_io.dart';

/// The guide's voice. A story is first read into a sound file by the phone's own voice, which takes a moment and no internet, and then
/// played: so it can be wound back, made faster, and waits during a call. A phone whose voice cannot do that reads it straight out.
class GuideVoice extends ChangeNotifier {
  GuideVoice._() {
    VoiceIo.instance.speaking.addListener(_onPlain);
  }

  static GuideVoice instance = GuideVoice._();

  @visibleForTesting
  GuideVoice.forTest();

  static const speeds = [1.0, 1.25, 1.5, 0.8];
  static const _patience = Duration(seconds: 9);

  AudioPlayer? _player;
  String? _id, _text;
  bool _playing = false, _loading = false, _plain = false, _begun = false;
  Duration _at = Duration.zero, _length = Duration.zero;
  double _speed = 1;
  int _gen = 0;

  /// Told when a story was heard to its end.
  void Function(String id)? onEnd;

  /// What is being read, or was paused; null when the guide is quiet.
  String? get id => _id;
  bool get playing => _playing;

  /// The sound is being made.
  bool get loading => _loading;
  Duration get at => _at;
  Duration get length => _length;
  double get speed => _speed;

  /// Whether it can be wound.
  bool get winds => _id != null && !_plain && !_loading && _length > Duration.zero;

  AudioPlayer _open() {
    if (_player case final p?) return p;
    final p = _player = AudioPlayer();
    p
      ..positionUpdater = TimerPositionUpdater(getPosition: p.getCurrentPosition, interval: const Duration(milliseconds: 250))
      ..onPositionChanged.listen((d) {
        if (_plain || _loading || _id == null || d == _at) return;
        _at = d;
        notifyListeners();
      })
      ..onDurationChanged.listen((d) {
        if (_plain) return;
        _length = d;
        notifyListeners();
      })
      ..onPlayerComplete.listen((_) => _plain ? null : _ended());
    unawaited(p.setReleaseMode(ReleaseMode.stop));
    unawaited(
      p.setAudioContext(
        AudioContext(
          // Music waits while a story is told and carries on afterwards; a call makes the story wait.
          android: const AudioContextAndroid(
            stayAwake: true,
            contentType: AndroidContentType.speech,
            usageType: AndroidUsageType.media,
            audioFocus: AndroidAudioFocus.gainTransient,
          ),
        ),
      ),
    );
    return p;
  }

  /// Reads [text] out; [id] comes back with [onEnd].
  Future<void> play(String id, String text) async {
    final gen = ++_gen;
    _id = id;
    _text = text;
    _playing = _loading = true;
    _plain = _begun = false;
    _at = _length = Duration.zero;
    notifyListeners();
    await VoiceIo.instance.stopSpeaking();
    await _player?.stop();
    final file = await _recorded(text).timeout(_patience, onTimeout: () => null);
    if (gen != _gen) return;
    _loading = false;
    if (_playing) await _begin(gen, file);
    notifyListeners();
  }

  Future<void> _begin(int gen, String? file) async {
    _begun = true;
    if (file != null) {
      try {
        final p = _open();
        await p.play(DeviceFileSource(file));
        await p.setPlaybackRate(_speed);
        final long = await p.getDuration();
        if (gen == _gen && long != null) _length = long;
        return;
      } catch (e) {
        debugPrint('[guide] not played: $e');
        if (gen != _gen) return;
      }
    }
    _plain = true;
    await VoiceIo.instance.speak(_text!, language: AssistantLanguage.english);
  }

  /// Makes the sound of a story that comes later, so that it begins at once.
  Future<void> prepare(String text) async => _recorded(text);

  Future<String?> _recorded(String text) async {
    try {
      final dir = Directory('${(await getTemporaryDirectory()).path}/guide_voice');
      final f = File('${dir.path}/${sha1.convert(utf8.encode(text))}.wav');
      if (f.existsSync()) return f.path;
      _tidy(dir);
      return await VoiceIo.instance.record(text, f.path) ? f.path : null;
    } catch (e) {
      debugPrint('[guide] no recording: $e');
      return null;
    }
  }

  static bool _tidied = false;

  /// Yesterday's stories go: they are made again in a moment.
  static void _tidy(Directory dir) {
    if (_tidied || !dir.existsSync()) return;
    _tidied = true;
    final old = DateTime.now().subtract(const Duration(days: 1));
    for (final f in dir.listSync().whereType<File>()) {
      if (f.statSync().modified.isBefore(old)) f.deleteSync();
    }
  }

  /// The phone's voice, reading straight out, came to its end.
  void _onPlain() {
    if (_plain && _playing && !VoiceIo.instance.speaking.value) _ended();
  }

  void _ended() {
    final id = _id;
    if (id == null || !_playing) return;
    _playing = false;
    _at = _length;
    _id = null;
    notifyListeners();
    onEnd?.call(id);
  }

  Future<void> pause() async {
    if (!_playing) return;
    _playing = false;
    notifyListeners();
    _plain ? await VoiceIo.instance.stopSpeaking() : await _player?.pause();
  }

  Future<void> resume() async {
    final (id, text) = (_id, _text);
    if (_playing || id == null || text == null) return;
    // Read straight out, a story cannot go on in the middle.
    if (_plain || !_begun) return play(id, text);
    _playing = true;
    notifyListeners();
    await _player?.resume();
  }

  Future<void> stop() async {
    _gen++;
    if (_id == null) return;
    final plain = _plain;
    _id = _text = null;
    _playing = _loading = false;
    notifyListeners();
    plain ? await VoiceIo.instance.stopSpeaking() : await _player?.stop();
  }

  Future<void> wind(Duration by) => seek(_at + by);

  Future<void> seek(Duration to) async {
    if (!winds) return;
    // Its very end would be no place to stop at.
    final last = _length - const Duration(milliseconds: 300);
    final d = to < Duration.zero ? Duration.zero : (to > last ? last : to);
    _at = d;
    notifyListeners();
    await _player?.seek(d);
  }

  Future<void> faster() async {
    _speed = speeds[(speeds.indexOf(_speed) + 1) % speeds.length];
    notifyListeners();
    if (_begun && !_plain) await _player?.setPlaybackRate(_speed);
  }
}
