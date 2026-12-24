import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'assistant_language.dart';

/// Speaking to Saarthi and hearing it answer.
///
/// Both use the phone's own recognisers and voices (Google's speech services on most Android
/// phones). With no internet, recognition works only when the language's offline pack is installed
/// (Settings > Google > Speech > Offline speech recognition); [listen] asks for on-device
/// recognition when [offline], and reports [VoiceUnavailable] when the phone cannot do it.
class VoiceIo {
  VoiceIo._();

  static final instance = VoiceIo._();

  final _stt = SpeechToText();
  final _tts = FlutterTts();
  bool _sttReady = false;
  bool _ttsReady = false;

  /// True while the microphone is open.
  final listening = ValueNotifier<bool>(false);

  /// True while an answer is being read out.
  final speaking = ValueNotifier<bool>(false);

  Future<bool> _initStt() async {
    if (_sttReady) return true;
    try {
      _sttReady = await _stt.initialize(
        onStatus: (s) {
          if (s == 'done' || s == 'notListening') listening.value = false;
        },
        onError: (e) {
          debugPrint('[voice] stt error: ${e.errorMsg}');
          listening.value = false;
        },
      );
    } catch (e) {
      debugPrint('[voice] stt init failed: $e');
    }
    return _sttReady;
  }

  /// Starts listening. [onText] gets the words so far (partial) and finally the whole utterance
  /// (`final` true). [language] picks the recogniser's locale; the phone's default otherwise.
  Future<void> listen({
    required void Function(String text, bool isFinal) onText,
    AssistantLanguage language = AssistantLanguage.english,
    bool offline = false,
  }) async {
    if (!await _initStt())
      throw const VoiceUnavailable(
        'Speech recognition is not available on this phone.',
      );
    await stopSpeaking();
    final locale = await _localeFor(language);
    listening.value = true;
    await _stt.listen(
      onResult: (r) {
        onText(r.recognizedWords, r.finalResult);
        if (r.finalResult) listening.value = false;
      },
      listenOptions: SpeechListenOptions(
        localeId: locale,
        listenFor: const Duration(seconds: 30),
        pauseFor: const Duration(seconds: 4),
        partialResults: true,
        cancelOnError: true,
        onDevice: offline,
        listenMode: ListenMode.dictation,
      ),
    );
  }

  Future<void> stopListening() async {
    if (_sttReady) await _stt.stop();
    listening.value = false;
  }

  /// The recogniser's id for [language] (the plugin lists ids like `hi_IN`), or null for default.
  Future<String?> _localeFor(AssistantLanguage language) async {
    final want = language.speechLocale?.replaceAll('-', '_').toLowerCase();
    if (want == null) return null;
    try {
      final locales = await _stt.locales();
      for (final l in locales) {
        if (l.localeId.replaceAll('-', '_').toLowerCase() == want)
          return l.localeId;
      }
      final lang = want.split('_').first;
      for (final l in locales) {
        if (l.localeId.toLowerCase().startsWith(lang)) return l.localeId;
      }
    } catch (e) {
      debugPrint('[voice] locales unavailable: $e');
    }
    return null;
  }

  Completer<bool>? _recording;
  Future<void> _records = Future.value();

  /// The phone's voice reports the end of what it reads and of what it records in one place.
  void _ended(bool well) {
    final r = _recording;
    if (r == null || r.isCompleted) {
      speaking.value = false;
    } else {
      r.complete(well);
    }
  }

  Future<void> _voice(AssistantLanguage language) async {
    if (!_ttsReady) {
      _tts
        ..setCompletionHandler(() => _ended(true))
        ..setCancelHandler(() => _ended(false))
        ..setErrorHandler((_) => _ended(false));
      await _tts.setSpeechRate(0.46);
      _ttsReady = true;
    }
    final locale = language.speechLocale ?? 'en-IN';
    try {
      final available = await _tts.isLanguageAvailable(locale);
      if (available == true || available == 1) await _tts.setLanguage(locale);
    } catch (_) {}
  }

  Future<void> speak(String text, {AssistantLanguage? language}) async {
    if (text.trim().isEmpty) return;
    await _voice(language ?? AssistantLanguage.detect(text));
    speaking.value = true;
    await _tts.speak(text);
  }

  /// Reads [text] into the sound file [path] instead of aloud, one after the other. False when this phone's voice cannot, or when
  /// something was read aloud meanwhile: that goes first.
  Future<bool> record(String text, String path, {AssistantLanguage language = AssistantLanguage.english}) {
    final r = _records.then((_) => _record(text, path, language));
    _records = r.then((_) {});
    return r;
  }

  Future<bool> _record(String text, String path, AssistantLanguage language) async {
    if (speaking.value || text.trim().isEmpty) return false;
    final part = File('$path.part');
    try {
      await part.parent.create(recursive: true);
      await _voice(language);
      final end = _recording = Completer<bool>();
      await _tts.synthesizeToFile(text, part.path, true);
      final well = await end.future.timeout(
        const Duration(seconds: 25),
        onTimeout: () async {
          await _tts.stop();
          return false;
        },
      );
      if (!well || !part.existsSync() || part.lengthSync() < 2000) return false;
      await part.rename(path);
      return true;
    } catch (e) {
      debugPrint('[voice] not recorded: $e');
      return false;
    } finally {
      _recording = null;
      if (part.existsSync()) part.deleteSync();
    }
  }

  Future<void> stopSpeaking() async {
    if (!_ttsReady || _recording != null && !speaking.value) return;
    await _tts.stop();
    speaking.value = false;
  }
}

class VoiceUnavailable implements Exception {
  const VoiceUnavailable(this.message);

  final String message;

  @override
  String toString() => message;
}
