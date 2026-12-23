// lib/features/dev/console/dev_api.dart
//
// What the developer section asks the server (`/v2/dev`). The server decides who may see it: for every other account
// these addresses do not exist, and the app shows no trace of the section.
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../ai/assistant/chat_v2_api.dart';

typedef Json = Map<String, Object?>;

extension Read on Json {
  Json part(String k) => switch (this[k]) {
    final Map m => m.cast<String, Object?>(),
    _ => const {},
  };
  List<Json> rows(String k) => [for (final x in this[k] as List? ?? const []) if (x is Map) x.cast<String, Object?>()];
  List<String> words(String k) => [for (final x in this[k] as List? ?? const []) '$x'];
  String? text(String k) => switch (this[k]) {
    null || '' => null,
    final v => '$v',
  };
  num? number(String k) => this[k] is num ? this[k]! as num : null;
  bool yes(String k) => this[k] == true;
  DateTime? time(String k) => DateTime.tryParse(text(k) ?? '')?.toLocal();
}

class DevApi {
  const DevApi();

  static DevApi instance = const DevApi();

  Future<Json> get(String path, [Map<String, String>? query]) => call('GET', path, query: query);
  Future<Json> post(String path, [Object? body]) => call('POST', path, body: body);
  Future<Json> delete(String path) => call('DELETE', path);

  Future<Json> call(String method, String path, {Object? body, Map<String, String>? query}) async =>
      switch (await ChatV2Api.instance.send(method, '/v2/dev$path', body: body, query: query)) {
        final Map m => m.cast<String, Object?>(),
        _ => const {},
      };
}

/// Whether this account sees the section. What the server said last stays on the phone, so the row in Settings does not
/// come and go; signing out forgets it.
class DevAccess {
  DevAccess._();

  static final instance = DevAccess._();
  static const _kept = 'dev_section';

  final ValueNotifier<bool> shown = ValueNotifier(false);
  DateTime? _asked;

  Future<void> refresh() async {
    final now = DateTime.now();
    if (_asked != null && now.difference(_asked!) < const Duration(minutes: 10)) return;
    _asked = now;
    try {
      final prefs = await SharedPreferences.getInstance();
      shown.value = prefs.getBool(_kept) ?? false;
      final flags = await ChatV2Api.instance.send('GET', '/v2/me/flags');
      if (flags is! Map) return;
      shown.value = flags['dev'] == true;
      await (shown.value ? prefs.setBool(_kept, true) : prefs.remove(_kept));
    } catch (e) {
      _asked = null; // no internet: what is known stays, and the next visit asks again
      debugPrint('[dev] $e');
    }
  }

  Future<void> clear() async {
    _asked = null;
    shown.value = false;
    await (await SharedPreferences.getInstance()).remove(_kept);
  }
}
