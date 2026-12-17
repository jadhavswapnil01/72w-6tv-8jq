// lib/core/logging/diag_log.dart
//
// Diagnostic logs for problems only a phone can show (a blank map, a failed call).
//
// Off by default. When the developer switch "Send diagnostic logs" is on:
//  - the app's own log lines (debugPrint, uncaught errors) are kept in a small ring buffer,
//  - on Android the warnings and errors the system logged for THIS app's process are added; that is
//    where Google Maps reports a rejected key ("Authorization failure"), which Dart never sees,
//  - the new lines go to `POST /app/logs` every couple of minutes and on "Send now"; the server prints
//    them with the prefix APPLOG, where the read-only `diagnose` workflow can search for it.
// Lines are scrubbed first (keys, tokens, e-mail addresses, phone-like numbers) and the device is a random
// id made on this phone, never a phone number or account. Nothing is recorded while the switch is off.
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, AppLifecycleState;
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';

class DiagLog {
  DiagLog._() : maxLines = 400;

  @visibleForTesting
  DiagLog.forTest({this.maxLines = 400});

  static final DiagLog instance = DiagLog._();

  static const _flagKey = 'diag_log_enabled_v1';
  static const _deviceKey = 'diag_log_device_v1';
  static const _channel = MethodChannel('saarthi/diag');

  final int maxLines;
  final Queue<String> _buffer = Queue<String>();
  int _unsent = 0;
  final Set<String> _nativeSent = <String>{};
  final ValueNotifier<bool> enabled = ValueNotifier(false);
  final ValueNotifier<String> status = ValueNotifier('');
  Timer? _timer;
  bool _installed = false;

  /// Hooks the log sinks. Call once, early in main(), after [installReleaseLogging].
  void install() {
    if (_installed) return;
    _installed = true;
    final previousPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null && enabled.value) add(message);
      previousPrint(message, wrapWidth: wrapWidth);
    };
    final previousError = FlutterError.onError;
    FlutterError.onError = (details) {
      if (enabled.value) add('FlutterError: ${details.exceptionAsString()}\n${_head(details.stack)}');
      if (previousError != null) previousError(details);
    };
    final previousDispatch = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      if (enabled.value) add('Uncaught: $error\n${_head(stack)}');
      return previousDispatch?.call(error, stack) ?? false;
    };
  }

  /// Reads the stored switch; call at start-up.
  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _apply(prefs.getBool(_flagKey) ?? false);
  }

  Future<void> setEnabled(bool on) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_flagKey, on);
    _apply(on);
    if (on) unawaited(sendNow());
  }

  /// How often lines go up: every 2 minutes on screen, every 10 in the background, where each send wakes the
  /// phone to read the system log and use the network (the lines wait in the buffer meanwhile).
  static const _sendEvery = Duration(minutes: 2);
  static const _sendEveryInBackground = Duration(minutes: 10);

  AppLifecycleListener? _life;
  bool _background = false;

  void _schedule() {
    _timer?.cancel();
    _timer = Timer.periodic(_background ? _sendEveryInBackground : _sendEvery, (_) => unawaited(sendNow()));
  }

  void _onLifecycle(AppLifecycleState state) {
    final background = state == AppLifecycleState.paused || state == AppLifecycleState.hidden || state == AppLifecycleState.detached;
    if (background == _background) return;
    _background = background;
    if (!enabled.value) return;
    unawaited(sendNow()); // what happened up to now goes at once, then the slower pace
    _schedule();
  }

  void _apply(bool on) {
    enabled.value = on;
    _timer?.cancel();
    _timer = null;
    if (on) {
      add('diagnostic logs on');
      try {
        _life ??= AppLifecycleListener(onStateChange: _onLifecycle);
      } catch (_) {
        // no app binding yet (unit tests): the foreground pace applies
      }
      _schedule();
    } else {
      _buffer.clear();
      _unsent = 0;
      _nativeSent.clear();
    }
  }

  /// Adds one line (scrubbed). Does nothing while the switch is off.
  void add(String message) {
    if (!enabled.value) return;
    for (final raw in message.split('\n')) {
      final line = scrub(raw).trim();
      if (line.isEmpty) continue;
      _buffer.addLast('${DateTime.now().toIso8601String().substring(11, 19)} $line');
      if (_unsent < _buffer.length) _unsent++;
      while (_buffer.length > maxLines) {
        _buffer.removeFirst();
      }
      if (_unsent > _buffer.length) _unsent = _buffer.length;
    }
  }

  /// Lines not yet sent, oldest first.
  List<String> takeUnsent() {
    final all = _buffer.toList();
    final fresh = all.sublist(all.length - min(_unsent, all.length));
    _unsent = 0;
    return fresh;
  }

  /// Removes what must never leave the phone: API keys, bearer tokens, e-mail addresses, phone numbers.
  static String scrub(String line) {
    var s = line;
    s = s.replaceAll(RegExp(r'AIza[0-9A-Za-z_\-]{20,}'), '[key]');
    s = s.replaceAll(RegExp(r'(bearer|token|authorization|api[_-]?key|secret|password)([=:"\s]+)[A-Za-z0-9._\-+/=]{8,}', caseSensitive: false), r'$1$2[hidden]');
    s = s.replaceAll(RegExp(r'[\w.+\-]+@[\w\-]+\.[\w.\-]+'), '[email]');
    s = s.replaceAll(RegExp(r'\+?\d[\d\s\-]{8,}\d'), '[number]');
    return s;
  }

  static String _head(StackTrace? st) => (st?.toString() ?? '').split('\n').take(6).join('\n');

  Future<String> _deviceId() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_deviceKey);
    if (id == null || id.isEmpty) {
      final r = Random.secure();
      id = List.generate(10, (_) => r.nextInt(36).toRadixString(36)).join();
      await prefs.setString(_deviceKey, id);
    }
    return id;
  }

  Future<Map<String, String>> _nativeInfo() async {
    if (!Platform.isAndroid) return const {};
    try {
      return await _channel.invokeMapMethod<String, String>('info') ?? const {};
    } catch (_) {
      return const {};
    }
  }

  Future<void> _collectNative() async {
    if (!Platform.isAndroid) return;
    try {
      final lines = await _channel.invokeListMethod<String>('logcat') ?? const [];
      for (final l in lines) {
        final s = scrub(l).trim();
        if (s.isEmpty || !_nativeSent.add(s)) continue;
        if (_nativeSent.length > 2000) _nativeSent.clear();
        _buffer.addLast('sys $s');
        if (_unsent < _buffer.length) _unsent++;
        while (_buffer.length > maxLines) {
          _buffer.removeFirst();
        }
        if (_unsent > _buffer.length) _unsent = _buffer.length;
      }
    } on PlatformException {
      // no system log on this device: the Dart lines still go
    } on MissingPluginException {
      // tests, desktop
    }
  }

  bool _sending = false;

  /// Uploads the lines not sent yet. Returns how many the server took (0 when there was nothing to send).
  Future<int> sendNow({http.Client? client, String? baseUrl}) async {
    if (!enabled.value || _sending) return 0;
    _sending = true;
    final c = client ?? http.Client();
    var pending = 0;
    try {
      await _collectNative();
      final base = baseUrl ?? AppConfig.apiBase;
      final lines = takeUnsent();
      pending = lines.length;
      if (lines.isEmpty) {
        status.value = 'Nothing new to send';
        return 0;
      }
      final info = await _nativeInfo();
      var build = 0;
      try {
        build = int.tryParse((await PackageInfo.fromPlatform()).buildNumber) ?? 0;
      } catch (_) {
        // the build number is a convenience, never a reason to lose the lines
      }
      final r = await c
          .post(
            Uri.parse('$base/app/logs'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'device': await _deviceId(),
              'app_build': build,
              'os': info['os'] ?? Platform.operatingSystem,
              'model': info['model'] ?? '',
              'lines': lines.length > 400 ? lines.sublist(lines.length - 400) : lines,
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (r.statusCode == 200) {
        status.value = 'Sent ${lines.length} lines at ${DateTime.now().toIso8601String().substring(11, 16)}';
        pending = 0;
        return lines.length;
      }
      pending = 0;
      _unsent = min(_buffer.length, _unsent + lines.length); // keep them for the next try
      status.value = 'Server said ${r.statusCode}. Will try again.';
      return 0;
    } catch (_) {
      _unsent = min(_buffer.length, _unsent + pending); // keep them for the next try
      status.value = 'Could not send. Will try again.';
      return 0;
    } finally {
      _sending = false;
      if (client == null) c.close();
    }
  }
}
