// lib/features/trips/trip_money.dart
//
// The purses of the trips on this phone: what is entered shows at once, also without internet, and is sent when it is back. Every change
// can be sent twice without harm (Backend/server/intel/trips/money.py).
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/net/connectivity_service.dart';
import '../../core/session/session_manager.dart';
import '../ai/assistant/chat_v2_api.dart';
import 'money.dart';

typedef MoneyChange = Map<String, Object?>;

class TripMoney {
  TripMoney._() {
    ConnectivityService.instance.restored.listen((_) => unawaited(send()));
    SessionManager.instance.onWipe('trip money', () async {
      _base.clear();
      _waiting.clear();
      served = false;
      purses.value = const {};
      await (await SharedPreferences.getInstance()).remove(_key);
    });
  }

  static final instance = TripMoney._();
  static const _key = 'trip_money_v1';
  static final _dice = Random();

  /// By trip. One that is not in here has cost nothing yet.
  final purses = ValueNotifier<Map<String, Purse>>(const {});

  /// The server keeps purses: false until an answer has said so (the app can be newer than it).
  bool served = false;

  /// As the server has them, and what it does not have yet, in order.
  final _base = <String, MoneyChange>{};
  final _waiting = <({String trip, String n, MoneyChange change})>[];
  Future<void>? _reading, _sending;

  static String newId(String kind) => '${kind}_${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}${_dice.nextInt(1 << 20).toRadixString(36)}';

  Purse of(String trip) => purses.value[trip] ?? const Purse();

  /// What was kept on the phone.
  Future<void> ready() => _reading ??= _read();

  Future<void> _read() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw == null) return;
      final j = (jsonDecode(raw) as Map).cast<String, Object?>();
      served = true;
      for (final MapEntry(:key, :value) in (j['purses'] as Map? ?? const {}).entries) {
        _base.putIfAbsent('$key', () => (value as Map).cast<String, Object?>());
      }
      _waiting.insertAll(0, [
        for (final w in (j['waiting'] as List? ?? const []).whereType<Map>())
          (trip: '${w['trip']}', n: '${w['n']}', change: (w['change'] as Map).cast<String, Object?>()),
      ]);
      _show();
    } catch (e) {
      debugPrint('[money] not read: $e');
    }
  }

  Future<void> _keep() async => (await SharedPreferences.getInstance()).setString(
    _key,
    jsonEncode({
      'purses': _base,
      'waiting': [
        for (final w in _waiting) {'trip': w.trip, 'n': w.n, 'change': w.change},
      ],
    }),
  );

  void _show() {
    final now = {..._base};
    for (final w in _waiting) {
      now[w.trip] = _applied(now[w.trip] ?? const {}, w.change);
    }
    purses.value = {for (final e in now.entries) e.key: Purse.of(e.value)};
  }

  /// The same as `apply` on the server.
  static MoneyChange _applied(MoneyChange p, MoneyChange c) {
    List<MoneyChange> list(String k) => [for (final x in (p[k] as List? ?? const []).whereType<Map>()) x.cast<String, Object?>()];
    switch (c['do']) {
      case 'put':
        final e = (c['expense']! as Map).cast<String, Object?>(), spent = list('spent'), at = spent.indexWhere((x) => x['id'] == e['id']);
        at < 0 ? spent.add(e) : spent[at] = e;
        return {...p, 'spent': spent};
      case 'drop':
        return {
          ...p,
          'spent': [
            for (final x in list('spent'))
              if (x['id'] != c['id']) x,
          ],
        };
      case 'budget':
        return {...p, 'budget': c['paise']};
      case 'people':
        final people = [for (final x in (c['people']! as List).whereType<Map>()) x.cast<String, Object?>()], stay = {for (final x in people) x['id']};
        final used = {
          for (final e in list('spent')) ...[e['by'], ...?(e['among'] as List?)],
        };
        return {
          ...p,
          'people': [
            ...people,
            for (final x in list('people'))
              if (used.contains(x['id']) && !stay.contains(x['id'])) x,
          ],
        };
      case 'skip':
        return {
          ...p,
          'skip': {...?(p['skip'] as List?), c['item']}.toList(),
        };
    }
    return p;
  }

  static int _rev(Map<Object?, Object?>? purse) => (purse?['rev'] as num?)?.toInt() ?? 0;

  /// The trip was deleted.
  Future<void> forget(String trip) async {
    await ready();
    _base.remove(trip);
    _waiting.removeWhere((w) => w.trip == trip);
    _show();
    await _keep();
  }

  /// What the server says the trips cost.
  Future<void> take(Object? sent) async {
    if (sent is! Map) return;
    await ready();
    served = true;
    for (final MapEntry(:key, :value) in sent.entries) {
      // An answer that was on its way while something was added is older than what is here.
      if (value is Map && _rev(value) >= _rev(_base['$key'])) _base['$key'] = value.cast<String, Object?>();
    }
    _show();
    await _keep();
    if (_waiting.isNotEmpty) unawaited(send());
  }

  /// Shows [changes] at once and sends them.
  Future<void> change(String trip, List<MoneyChange> changes) async {
    await ready();
    _waiting.addAll([for (final c in changes) (trip: trip, n: newId('c'), change: c)]);
    _show();
    await _keep();
    unawaited(send());
  }

  Future<void> put(String trip, Expense e) => change(trip, [
    {'do': 'put', 'expense': e.toJson()},
  ]);
  Future<void> drop(String trip, Expense e) => change(trip, [
    {'do': 'drop', 'id': e.id},
  ]);
  Future<void> budget(String trip, int? paise) => change(trip, [
    {'do': 'budget', 'paise': paise},
  ]);
  Future<void> skip(String trip, String item) => change(trip, [
    {'do': 'skip', 'item': item},
  ]);
  Future<void> people(String trip, List<Person> all) => change(trip, [
    {
      'do': 'people',
      'people': [for (final p in all) p.toJson()],
    },
  ]);

  /// Sends what waits. What the server refuses for good (the trip is gone) is let go.
  Future<void> send() => _sending ??= _send().whenComplete(() => _sending = null);

  Future<void> _send() async {
    await ready();
    var most = 100;
    while (_waiting.isNotEmpty && ConnectivityService.instance.current.serverUsable) {
      final trip = _waiting.first.trip, some = _waiting.where((w) => w.trip == trip).take(most).toList(), sent = {for (final w in some) w.n};
      try {
        final now = await ChatV2Api.instance.send(
          'POST',
          '/v2/trips/${Uri.encodeComponent(trip)}/money',
          body: {
            'changes': [for (final w in some) w.change],
          },
        );
        if (now is Map) _base[trip] = now.cast<String, Object?>();
      } on ChatV2Exception catch (e) {
        final code = e.status ?? 0;
        if (code < 400 || code >= 500 || const {401, 408, 429}.contains(code)) return;
        debugPrint('[money] refused: $code');
        if (some.length > 1) {
          most = 1; // which of them it was: the others are kept
          continue;
        }
      } catch (e) {
        debugPrint('[money] not sent: $e');
        return;
      }
      _waiting.removeWhere((w) => sent.contains(w.n));
      _show();
      await _keep();
    }
  }
}
