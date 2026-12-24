// lib/features/me/me_store.dart
//
// The one state every screen reads. With internet the server works it out: it knows more places, and what was said in the chat. Without,
// the phone does it itself from what it noted natively (saarthi_core: me/Outbox) and the saved plan. Only for accounts that have the
// switch "understanding"; for the others nothing is noted and [state] stays null.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/router.dart' show rootNavigatorKey;
import '../../core/location/location_service.dart';
import '../../core/net/connectivity_service.dart';
import '../../core/notifications/app_notifications.dart';
import '../ai/assistant/chat_v2_api.dart';
import '../decisions/decisions.dart';
import '../dev/dev_access.dart';
import '../guide/city_pack.dart';
import '../trips/trip_api.dart';
import '../trips/trip_plan.dart';
import 'derive.dart';
import 'me_question.dart';
import 'me_question_notes.dart';
import 'me_state.dart';
import 'naming.dart';
import 'timeline.dart';

/// A stay or a way of an older day.
class MeDay {
  MeDay.of(Map<String, Object?> j)
    : id = (j['id'] as num).toInt(),
      stay = j['what'] == 'stay',
      start = DateTime.parse('${'${j['start']}'.substring(0, 19)}Z'),
      end = DateTime.parse('${'${j['end']}'.substring(0, 19)}Z'),
      name = j['name'] as String?,
      town = j['town'] as String?,
      near = j['near'] == true,
      km = (j['km'] as num?)?.toDouble(),
      by = j['by'] as String?;

  final int id;
  final bool stay, near;
  final DateTime start, end;
  final String? name, town, by;
  final double? km;
}

class MeStore with WidgetsBindingObserver {
  MeStore._();

  static final instance = MeStore._();
  static const _channel = MethodChannel('saarthi_core/me');
  static const _key = 'me_state_v1', _pausedKey = 'me_paused', flag = 'understanding';
  static const _window = Duration(hours: 36), _fresh = Duration(minutes: 1), _tick = Duration(minutes: 4);

  /// Null: this account does not have it, or nothing is known yet.
  final ValueNotifier<MeState?> state = ValueNotifier(null);

  /// The plan the phone's own state was worked out with.
  TripPlan? plan;

  bool _started = false;
  bool? _switched;
  DateTime? _at;
  Future<void>? _running;
  Timer? _timer;

  bool get on => DevAccess.instance.has(flag);

  /// From the main screen on. Asks nothing of accounts that do not have it.
  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    DevAccess.instance.on.addListener(_onSwitch);
    LocationService.instance.lastFix.addListener(_onFix);
    Decisions.instance.items.addListener(() => unawaited(refresh(now: true))); // also told when a notification was answered
    final taps = AppNotifications.instance.dispatcher;
    taps.onAction(QuestionNotes.openStay, () => _open('add_stay'));
    taps.onAction(QuestionNotes.openChat, () => _open('chat'));
    taps.onAction(QuestionNotes.openRail, () => _open('rail'));
    TripApi.instance.changed.addListener(() => unawaited(refresh(now: true)));
    _onSwitch();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _onSwitch();
      unawaited(refresh());
    } else if (state == AppLifecycleState.paused) {
      _timer?.cancel();
    }
  }

  void _onSwitch() {
    final has = on;
    _timer?.cancel();
    if (has) _timer = Timer.periodic(_tick, (_) => unawaited(refresh()));
    if (_switched == has) return;
    _switched = has;
    unawaited(_note());
    if (has) {
      unawaited(_restore().then((_) => refresh(now: true)));
    } else {
      state.value = null;
    }
  }

  void _onFix() => unawaited(refresh());

  /// A button of the notification that needs the app.
  void _open(String what) {
    final context = rootNavigatorKey.currentContext;
    if (context == null) return;
    final q = state.value?.question, ask = q?.answers.where((a) => a.open == what).firstOrNull?.ask;
    unawaited(openForAnswer(context, what, ask, item: q?.item));
  }

  /// The phone notes something only for accounts that have it and did not pause it.
  Future<void> _note() async {
    final paused = (await SharedPreferences.getInstance()).getBool(_pausedKey) ?? false;
    await _native<void>('switch', on && !paused);
  }

  Future<void> _paused(bool yes) async {
    await (await SharedPreferences.getInstance()).setBool(_pausedKey, yes);
    await _note();
  }

  Future<T?> _native<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      debugPrint('[me] $method: ${e.message}');
      return null;
    }
  }

  /// Works it out again when the last time is a while ago, or [now].
  Future<void> refresh({bool now = false}) async {
    if (!on) return;
    final at = _at;
    if (!now && at != null && DateTime.now().difference(at) < _fresh) return;
    if (now) await _running; // the one under way began before what is new
    await (_running ??= _refresh().whenComplete(() => _running = null));
  }

  Future<void> _refresh() async {
    _at = DateTime.now();
    if (ConnectivityService.instance.current.serverUsable) {
      try {
        await _native<bool>('send').timeout(const Duration(seconds: 6), onTimeout: () => null); // it goes on by itself
        return _take(await ChatV2Api.instance.send('GET', '/v2/me/state'));
      } catch (e) {
        debugPrint('[me] $e');
      }
    }
    final own = await _own();
    if (on && own != null) state.value = own;
  }

  void _take(Object? j) {
    if (j is! Map || !on) return;
    final s = MeState.fromJson(j.cast<String, Object?>()), before = state.value?.question;
    state.value = s;
    if (before != null && before.kind != s.question?.kind) unawaited(QuestionNotes.cancel(before.kind));
    unawaited(SharedPreferences.getInstance().then((p) => p.setString(_key, jsonEncode(s.toJson()))));
  }

  /// What was known last, while the new one is on its way; after some hours it says nothing about now.
  Future<void> _restore() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw == null || state.value != null) return;
    try {
      final s = MeState.fromJson((jsonDecode(raw) as Map).cast<String, Object?>());
      if (indiaClock(DateTime.now()).difference(s.at) < const Duration(hours: 2)) state.value = s;
    } catch (_) {
      // written by another version
    }
  }

  /// The phone's own answer.
  Future<MeState?> _own() async {
    final since = DateTime.now().subtract(_window).millisecondsSinceEpoch;
    final raw = await _native<String>('since', since);
    final fixes = <Fix>[], motions = <Motion>[], words = <Word>[];
    for (final o in (raw == null ? const [] : jsonDecode(raw) as List).cast<Map<dynamic, dynamic>>()) {
      final d = o['data'];
      if (d is! Map) continue;
      final at = indiaClock(DateTime.fromMillisecondsSinceEpoch((o['at'] as num).toInt()));
      double? number(String key) => (d[key] as num?)?.toDouble();
      switch (o['kind']) {
        case 'position':
          fixes.add(Fix(at, number('lat')!, number('lng')!, number('acc') ?? 100));
        case 'activity':
          motions.add(Motion(at, '${d['how']}'));
        default:
          words.add(Word(at, '${d['what']}', item: d['item'] as String?, name: d['name'] as String?, lat: number('lat'), lng: number('lng')));
      }
    }
    final seen = Seen(fixes, motions, indiaClock(DateTime.now())), last = seen.last;
    final plan = this.plan = (await TripApi.instance.kept())?.plan;
    if (last == null && (plan == null || plan.isEmpty)) return null;
    final pack = last == null ? null : await CityPacks.instance.near(last.lat, last.lng, withinKm: 25);
    final stays = seen.parts.whereType<Stay>().toList();
    return derive(
      plan,
      seen,
      words,
      known: [
        for (final p in pack?.places ?? const <PackPlace>[])
          if (p.lat != null && p.lng != null && stays.any((s) => metres(s.lat, s.lng, p.lat!, p.lng!) < 1200)) Spot(p.name, p.lat!, p.lng!, category: p.category),
      ],
      town: pack?.lat == null ? _lastTown(last) : TownSpot(pack!.name, pack.lat!, pack.lng!),
    );
  }

  /// The town the server named, while they are still around it.
  TownSpot? _lastTown(Fix? last) {
    final t = state.value?.town;
    if (last == null || t?.lat == null || metres(last.lat, last.lng, t!.lat!, t.lng!) > 15000) return null;
    return TownSpot(t.name, t.lat!, t.lng!);
  }

  /// The server's answer and the phone's own, for the developer section.
  Future<(MeState?, MeState?)> both() async {
    await _native<bool>('send').timeout(const Duration(seconds: 6), onTimeout: () => null);
    final j = await ChatV2Api.instance.send('GET', '/v2/me/state');
    return (j is Map ? MeState.fromJson(j.cast<String, Object?>()) : null, await _own());
  }

  /// What they tapped: an answer to a question, or a correction. Counts before what the phone thinks, at once, also without internet.
  Future<void> said(String what, {String? item, String? name, double? lat, double? lng}) async {
    final data = {'what': what, 'item': ?item, 'name': ?name, 'lat': ?lat, 'lng': ?lng};
    // Noted on the phone too: for its own view, and in case the message is lost. With the same time it counts once.
    final at = DateTime.fromMillisecondsSinceEpoch(DateTime.now().millisecondsSinceEpoch, isUtc: true);
    await _native<void>('note', jsonEncode({'kind': 'answer', 'at': at.millisecondsSinceEpoch, 'source': 'you', 'data': data}));
    if (ConnectivityService.instance.current.serverUsable) {
      try {
        final j = await ChatV2Api.instance.send('POST', '/v2/me/said', body: {...data, 'at': at.toIso8601String()});
        await _running; // an older answer must not come after this one
        _at = DateTime.now();
        return _take(j);
      } catch (e) {
        debugPrint('[me] $e');
      }
    }
    final own = await _own();
    await _running;
    if (on && own != null) state.value = own;
  }

  /// An answer to the open question, or null to put it away. What it changed on the plan, if anything. Throws a text to show.
  Future<String?> answer(MeQuestion q, String? word) async {
    final at = DateTime.fromMillisecondsSinceEpoch(DateTime.now().millisecondsSinceEpoch, isUtc: true);
    unawaited(QuestionNotes.cancel(q.kind));
    final words = word != null && MeQuestion.said.contains(q.kind);
    if (!ConnectivityService.instance.current.serverUsable) {
      if (words) await said(word, item: q.item);
      if (word != null && !words) throw 'No internet: answer when you are online';
      return null;
    }
    if (words) {
      final data = {'what': word, 'item': ?q.item};
      await _native<void>('note', jsonEncode({'kind': 'answer', 'at': at.millisecondsSinceEpoch, 'source': 'you', 'data': data}));
    }
    return _asked('/v2/me/question', {'kind': q.kind, 'item': ?q.item, 'answer': ?word, 'at': at.toIso8601String()});
  }

  /// Takes back what the last answer changed on the plan.
  Future<void> undo(MeQuestion q) => _asked('/v2/me/question/undo', {'kind': q.kind, 'item': ?q.item});

  Future<String?> _asked(String path, Map<String, Object?> body) async {
    try {
      final j = await ChatV2Api.instance.send('POST', path, body: body) as Map, did = j['did'] as Map?;
      await _running; // an older state must not come after this one
      _at = DateTime.now();
      _take(j['state']);
      if (did != null) {
        await TripApi.instance.get();
        TripApi.instance.changed.value++;
      }
      return did == null ? null : '${did['text']}';
    } on ChatV2Exception catch (e) {
      throw e.message;
    }
  }

  /// The developer's own [day] once more: the state wherever it changed.
  Future<List<MeState>> replay(DateTime day) async {
    final j = await ChatV2Api.instance.send('GET', '/v2/me/replay', query: {'day': day.toIso8601String().substring(0, 10)}) as Map;
    return [for (final s in j['states'] as List) MeState.fromJson((s as Map).cast<String, Object?>())];
  }

  // ---- older days ---------------------------------------------------------------------------------------------------

  Future<({bool paused, List<MeDay> days})> history({DateTime? before}) async {
    final j = await ChatV2Api.instance.send('GET', '/v2/me/history', query: {'before': ?before?.toIso8601String().substring(0, 19)}) as Map;
    final paused = j['paused'] == true; // perhaps on another phone
    await _paused(paused);
    return (paused: paused, days: [for (final d in j['items'] as List) MeDay.of((d as Map).cast<String, Object?>())]);
  }

  /// One of them, or everything there is.
  Future<void> forget([int? id]) async {
    if (id == null) await _native<void>('switch', false); // what the phone holds goes first, or it would send it again
    try {
      await ChatV2Api.instance.send('DELETE', '/v2/me/history', query: {'id': ?id?.toString()});
    } finally {
      if (id == null) await _note();
    }
    await refresh(now: true);
  }

  Future<void> pause(bool yes) async {
    await ChatV2Api.instance.send('PUT', '/v2/me/pause', query: {'yes': '$yes'});
    await _paused(yes);
    await refresh(now: true);
  }

  Future<void> clear() async {
    state.value = null;
    plan = null;
    _switched = null;
    _at = null;
    _timer?.cancel();
    await _native<void>('switch', false);
    final kept = await SharedPreferences.getInstance();
    await kept.remove(_key);
    await kept.remove(_pausedKey);
  }
}
