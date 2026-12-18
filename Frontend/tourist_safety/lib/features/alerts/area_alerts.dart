import 'dart:async';
import 'dart:convert';

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:saarthi_core/saarthi_core.dart' show SaarthiCore, ZoneFenceStatus;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/location/geo.dart';
import '../ai/assistant/chat_v2_api.dart';

/// What a traveller can say about a zone or an alert.
enum AlertFeedback {
  useful('useful'),
  notRelevant('not_relevant'),
  wrong('wrong');

  const AlertFeedback(this.wire);

  final String wire;
}

/// Area alerts from the server (alerts engine v2): the phone tells it roughly where to look (a position rounded
/// to about 500 m, and the trip's next stops), and the server pushes the zones that matter, at most 3 a day
/// unless one is dangerous where the traveller is. The server keeps this for a day and never stores it.
class AreaAlerts {
  AreaAlerts._();

  static final instance = AreaAlerts._();

  static const _enabledKey = 'area_alerts_enabled';
  static const _tipsKey = 'travel_tips_enabled';
  static const _briefKey = 'morning_brief_enabled';
  static const _minGap = Duration(minutes: 15);
  static const _movedMetres = 2000.0;

  /// The traveller's choice (Settings > Safety). On by default.
  final enabled = ValueNotifier<bool>(true);

  /// Travel tips while Saarthi is closed: the arrival brief on reaching a trip city, and a short tip after a stay
  /// at a known sight (quiet, at most 3 a day). On by default.
  final tips = ValueNotifier<bool>(true);

  /// The morning brief: one push at breakfast on a trip day (weather, today's stops, Plan B). On by default;
  /// it rides on the area alerts watch, so it needs those on.
  final brief = ValueNotifier<bool>(true);

  /// Zone alerts while Saarthi is closed (Android geofences, set up by the native core); null until known or
  /// where the phone cannot do it.
  final fences = ValueNotifier<ZoneFenceStatus?>(null);
  bool _loaded = false;
  DateTime? _lastSent;
  (double, double)? _lastAt;
  String? _lastTrip;
  Map<String, Object?>? _lastBody;
  bool _off = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      enabled.value = prefs.getBool(_enabledKey) ?? true;
      tips.value = prefs.getBool(_tipsKey) ?? true;
      brief.value = prefs.getBool(_briefKey) ?? true;
    } catch (_) {}
    await syncFences();
  }

  /// Tells the core to watch (or stop watching) zones while the app is closed; it refreshes the set when it is
  /// old or empty. Call again after the traveller allows location all the time.
  Future<void> syncFences() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await SaarthiCore.setZoneFences(enabled.value);
      fences.value = await SaarthiCore.setFenceTips(tips.value);
    } catch (e) {
      debugPrint('[alerts] zone fences: $e');
    }
  }

  Future<void> setTips(bool on) async {
    tips.value = on;
    try {
      await (await SharedPreferences.getInstance()).setBool(_tipsKey, on);
    } catch (_) {}
    await syncFences();
  }

  Future<void> setBrief(bool on) async {
    brief.value = on;
    try {
      await (await SharedPreferences.getInstance()).setBool(_briefKey, on);
    } catch (_) {}
    final body = _lastBody;
    if (body == null || !enabled.value || _off) return;
    try {
      await ChatV2Api.instance.send('PUT', '/v2/alerts/watch', body: {...body, 'brief': on});
      _lastBody = {...body, 'brief': on};
    } catch (e) {
      debugPrint('[alerts] brief: $e');
    }
  }

  /// The latest fence status (after the background refresh has had a moment).
  Future<void> refreshFenceStatus() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      fences.value = await SaarthiCore.getZoneFenceStatus();
    } catch (_) {}
  }

  Future<void> setEnabled(bool on) async {
    enabled.value = on;
    await (await SharedPreferences.getInstance()).setBool(_enabledKey, on);
    _lastSent = null;
    await syncFences();
    if (!on) {
      try {
        await ChatV2Api.instance.send('DELETE', '/v2/alerts/watch');
      } catch (e) {
        debugPrint('[alerts] unwatch failed: $e');
      }
    }
  }

  /// Sends the watch when it is due: every 15 minutes at most, sooner after a move of 2 km or a trip change.
  Future<void> update({double? lat, double? lng, List<Map<String, dynamic>> trip = const []}) async {
    await load();
    if (!enabled.value || _off) return;
    final at = lat != null && lng != null ? (_round(lat, 0.005), _round(lng, 0.005)) : null;
    final stops = [
      for (final d in trip.take(12))
        if (d['latitude'] is num && d['longitude'] is num)
          {
            'lat': _round((d['latitude'] as num).toDouble(), 0.001),
            'lng': _round((d['longitude'] as num).toDouble(), 0.001),
            if (d['name'] is String) 'name': d['name'],
            if (d['date_range_start'] != null) 'start': '${d['date_range_start']}',
            if (d['date_range_end'] != null) 'end': '${d['date_range_end']}',
          },
    ];
    final tripKey = jsonEncode(stops);
    final last = _lastSent;
    final moved = at != null &&
        (_lastAt == null || distanceM(_lastAt!.$1, _lastAt!.$2, at.$1, at.$2) > _movedMetres);
    if (last != null && DateTime.now().difference(last) < _minGap && !moved && tripKey == _lastTrip) return;
    try {
      final body = <String, Object?>{
        if (at != null) 'lat': at.$1,
        if (at != null) 'lng': at.$2,
        'trip': stops,
        'brief': brief.value,
      };
      await ChatV2Api.instance.send('PUT', '/v2/alerts/watch', body: body);
      _lastBody = body;
      _lastSent = DateTime.now();
      _lastAt = at ?? _lastAt;
      _lastTrip = tripKey;
    } on ChatV2Exception catch (e) {
      // An older server has no alerts engine: stop asking until the app restarts.
      if (e.message == 'Not Found' || e.message.contains('new Saarthi server')) _off = true;
      debugPrint('[alerts] watch: ${e.message}');
    } catch (e) {
      debugPrint('[alerts] watch failed: $e');
    }
  }

  /// Useful, Not relevant (fewer like it) or Wrong (Saarthi checks again). True when the server took it.
  Future<bool> feedback(int zoneId, AlertFeedback kind) async {
    try {
      final j = await ChatV2Api.instance.send('POST', '/v2/alerts/feedback', body: {
        'zone_id': zoneId,
        'kind': kind.wire,
      });
      return j is Map && j['ok'] == true;
    } catch (e) {
      debugPrint('[alerts] feedback failed: $e');
      return false;
    }
  }

  /// What the engine told this traveller lately, newest first.
  Future<List<Map<String, Object?>>> inbox() async {
    final j = await ChatV2Api.instance.send('GET', '/v2/alerts/inbox');
    return [
      for (final i in (j is Map ? j['items'] as List? : null) ?? const [])
        if (i is Map) i.cast<String, Object?>(),
    ];
  }

  static double _round(double v, double step) => (v / step).round() * step;
}
