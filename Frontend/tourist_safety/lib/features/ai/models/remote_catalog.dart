// NEW FILE -> lib/features/ai/models/remote_catalog.dart
//
// Server-driven catalogue: tier rules, per-model quality/RAM overrides, per-phone pins,
// GPU allow/deny rules, extra models and CDN mirrors. Cached on the phone, so the hub and
// the offline setup keep working with no network. With no server answer at all, the
// built-in defaults in TierOverrides apply.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart' show ModelFileType;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../services/api_service.dart';
import 'model_entry.dart';
import 'model_profile.dart';

class RemoteCatalog {
  RemoteCatalog._();

  static final instance = RemoteCatalog._();

  static const _cacheKey = 'ai_catalog_cache';
  static const _stampKey = 'ai_catalog_cache_at';
  static const _ttl = Duration(hours: 12);

  /// The rules in force now: built-in until the cache (then the server) is read.
  final current = ValueNotifier<TierOverrides>(const TierOverrides());

  Future<void>? _started;
  Future<void>? _refreshing;
  bool _hasCache = false;

  /// Reads the cache at once, then refreshes from the server in the background.
  Future<void> start() => _started ??= () async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_cacheKey);
    if (raw != null) {
      _hasCache = _apply(raw);
    }
    final age =
        DateTime.now().millisecondsSinceEpoch - (prefs.getInt(_stampKey) ?? 0);
    if (!_hasCache || age > _ttl.inMilliseconds) unawaited(refresh());
  }();

  /// For callers that need the server's rules before acting (offline setup): waits up to
  /// [wait] for a first answer when nothing is cached.
  Future<TierOverrides> ensure({
    Duration wait = const Duration(seconds: 4),
  }) async {
    await start();
    if (!_hasCache) {
      await (_refreshing ?? refresh()).timeout(wait, onTimeout: () {});
    }
    return current.value;
  }

  Future<void> refresh() => _refreshing ??= () async {
    try {
      final api = ApiService();
      final res = await http
          .get(
            Uri.parse('${api.baseUrl}/models/catalog'),
            headers: await api.getHeaders(),
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200 && _apply(res.body)) {
        _hasCache = true;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_cacheKey, res.body);
        await prefs.setInt(_stampKey, DateTime.now().millisecondsSinceEpoch);
      }
    } catch (e) {
      debugPrint('[catalog] refresh failed: $e');
    } finally {
      _refreshing = null;
    }
  }();

  bool _apply(String raw) {
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return false;
      current.value = TierOverrides.fromJson(json.cast<String, Object?>());
      return true;
    } catch (e) {
      debugPrint('[catalog] unreadable catalog: $e');
      return false;
    }
  }

  /// The built-in [base] list plus the server's extra models, with mirrors applied.
  /// A mirrored entry is no longer "gated": your CDN needs no Hugging Face token, and the
  /// entry's SHA-256 still verifies the file.
  List<ModelEntry> merge(
    List<ModelEntry> base,
    TierOverrides rules,
    int sdkInt,
  ) {
    final byVariant = {for (final e in base) e.variantId: e};
    for (final json in rules.extraModels) {
      try {
        final e = ModelEntry.fromJson(json);
        if (e.fileType == ModelFileType.litertlm && sdkInt < 30) continue;
        byVariant[e.variantId] = e;
      } catch (e) {
        debugPrint('[catalog] skipped a server model: $e');
      }
    }
    return [
      for (final e in byVariant.values)
        if (rules.mirrors[e.variantId] case final url?)
          e.copyWith(url: url, gated: false)
        else
          e,
    ];
  }
}
