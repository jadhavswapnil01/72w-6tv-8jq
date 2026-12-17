import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/config/app_config.dart';
import 'update_models.dart';

/// Asks the server whether a newer build exists. Quiet by design: no network, a server error or an
/// answer it does not understand all mean "nothing to offer", and it never asks more than every 6 hours.
class UpdateService {
  UpdateService({
    String? baseUrl,
    Future<int> Function()? currentBuild,
    DateTime Function()? now,
    http.Client? client,
  })  : _baseUrl = baseUrl,
        _currentBuild = currentBuild ?? _installedBuild,
        _now = now ?? DateTime.now,
        _client = client;

  static final UpdateService instance = UpdateService();

  static const checkEvery = Duration(hours: 6);
  static const laterFor = Duration(hours: 24);
  static const _kLastCheck = 'update.last_check_ms';
  static const _kRequired = 'update.last_required';
  static const _kLaterBuild = 'update.later_build';
  static const _kLaterUntil = 'update.later_until_ms';

  final String? _baseUrl;
  final Future<int> Function() _currentBuild;
  final DateTime Function() _now;
  final http.Client? _client;

  String get _base => (_baseUrl ?? AppConfig.apiBase).replaceAll(RegExp(r'/+$'), '');

  static Future<int> _installedBuild() async => int.tryParse((await PackageInfo.fromPlatform()).buildNumber) ?? 0;

  /// Where to download [offer] from.
  Uri downloadUri(UpdateOffer offer) => Uri.parse('$_base${offer.url}');

  /// The latest release and the few before it, from the last answer of the server (newest first): the update page
  /// shows them when there is nothing newer.
  List<ReleaseNotes> recent = const [];

  /// The offer to show now, or null. [force] ignores the 6-hour pause and a "Later" (the Settings button).
  Future<UpdateOffer?> checkIfDue({bool force = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final nowMs = _now().millisecondsSinceEpoch;
      final pausedUntil = (prefs.getInt(_kLastCheck) ?? 0) + checkEvery.inMilliseconds;
      // A required update is asked about every time: it must not wait behind the pause.
      if (!force && nowMs < pausedUntil && prefs.getBool(_kRequired) != true) return null;

      final build = await _currentBuild();
      final headers = {if (_base.contains('ngrok')) 'ngrok-skip-browser-warning': 'true'};
      final get = (_client ?? http.Client()).get;
      final r = await get(Uri.parse('$_base/app/version?platform=android&build=$build'), headers: headers)
          .timeout(const Duration(seconds: 8));
      if (r.statusCode != 200) return null;
      await prefs.setInt(_kLastCheck, nowMs);
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      recent = [for (final j in (body['recent'] as List? ?? const [])) ?ReleaseNotes.tryParse(j)];
      final offer = UpdateOffer.tryParse(body);
      await prefs.setBool(_kRequired, offer?.required ?? false);
      if (offer == null) return null;
      final hidden = prefs.getInt(_kLaterBuild) == offer.build && nowMs < (prefs.getInt(_kLaterUntil) ?? 0);
      return (hidden && !offer.required && !force) ? null : offer;
    } catch (e) {
      debugPrint('[update] check skipped: $e');
      return null;
    }
  }

  static const _kInstalling = 'update.installing_notes';
  static const _kWelcomed = 'update.welcomed_build';

  /// Keeps what [offer] brings, so the first start on the new build can say what is new.
  Future<void> rememberInstalling(UpdateOffer offer) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kInstalling, jsonEncode([for (final r in offer.timeline) r.toJson()]));
  }

  /// Once, on the first start after an update was installed: the releases it brought (newest first).
  /// Empty otherwise.
  Future<List<ReleaseNotes>> justUpdated() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kInstalling);
      if (raw == null) return const [];
      final build = await _currentBuild();
      final list = [
        for (final r in (jsonDecode(raw) as List)) ?ReleaseNotes.tryParse(r),
      ];
      if (list.isEmpty || list.first.build != build) {
        if (list.isNotEmpty && list.first.build < build) await prefs.remove(_kInstalling); // stale
        return const [];
      }
      if (prefs.getInt(_kWelcomed) == build) return const [];
      await prefs.setInt(_kWelcomed, build);
      await prefs.remove(_kInstalling);
      return list;
    } catch (e) {
      debugPrint('[update] what is new skipped: $e');
      return const [];
    }
  }

  /// "Later": this build is not offered again for 24 hours (a newer build, or a required one, still is).
  Future<void> postpone(UpdateOffer offer) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kLaterBuild, offer.build);
    await prefs.setInt(_kLaterUntil, _now().add(laterFor).millisecondsSinceEpoch);
  }
}
