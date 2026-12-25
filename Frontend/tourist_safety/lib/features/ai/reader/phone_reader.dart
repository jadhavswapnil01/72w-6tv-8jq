// lib/features/ai/reader/phone_reader.dart
//
// Our own Reader on the phone: what a message asks, which kind of place it looks for, whether somebody is in danger, in every language of
// the app and without internet. The same model as on the server, made small (training/phone.py). It loads by itself on Wi-Fi once there is
// a trip or a guide on the phone; without it a few words decide (alone.dart).
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/net/connectivity_service.dart';
import '../../../core/net/small_file.dart';
import '../../../services/api_service.dart';
import '../../flex/media.dart';
import '../../guide/city_pack.dart' show CityPacks;
import '../../trips/trip_api.dart';
import '../assistant/chat_v2_api.dart';
import 'pieces.dart';

/// What it makes of a message. The chances of each list of [asks] and [kinds] are together 1.
@immutable
class PhoneReading {
  const PhoneReading({required this.asks, required this.kinds, required this.danger});

  final Map<String, double> asks, kinds;
  final double danger;

  /// From here on its word counts: right 99 times in 100 on messages it had not seen.
  static const sure = 0.8;

  /// From here on somebody may be in danger (training/phone.py DANGER).
  static const alarm = 0.85;

  bool get inDanger => danger >= alarm;

  /// What is asked, or null when it is not sure.
  String? get what => _top(asks);

  /// The kind of place, by the server's name for it.
  String? get kind => _top(kinds);

  static String? _top(Map<String, double> of) {
    if (of.isEmpty) return null;
    final best = of.entries.reduce((a, b) => a.value >= b.value ? a : b);
    return best.value >= sure ? best.key : null;
  }
}

class PhoneReader {
  PhoneReader._();
  static final instance = PhoneReader._();

  static const _askedKey = 'phone_reader_asked';

  late final SmallFile file = SmallFile(
    folder: 'phone_reader',
    offKey: 'phone_reader_off',
    group: 'saarthi_reader',
    source: _source,
    onReady: () => unawaited(_close()),
  );

  /// How large the one on the server is, once it was asked for.
  int? bytes;

  static Future<SmallSource?> _source() async {
    final j = (await ChatV2Api.instance.send('GET', '/models/small/reader') as Map).cast<String, Object?>();
    final version = j['version'] as String?;
    if (version == null) return null;
    final api = ApiService();
    return (
      version: version,
      url: '${api.baseUrl}/models/small/reader/$version.onnx',
      bytes: instance.bytes = (j['bytes'] as num).toInt(),
      sha256: '${j['sha256']}',
      headers: await api.getHeaders(includeAuth: true),
    );
  }

  /// Whether there is one for them: on the phone, switched off, or on the server.
  Future<bool> offered() async {
    await file.known();
    if (file.ready || file.state.value.phase == SmallPhase.off) return true;
    try {
      return await _source() != null;
    } catch (_) {
      return false;
    }
  }

  /// Worth having: they travel, or keep a guide. Looks once a day, and never starts a download by itself on mobile data.
  Future<void> maybe() async {
    await file.known();
    final net = ConnectivityService.instance.current;
    if (file.state.value.phase == SmallPhase.off || net.offline || net.transport != Transport.wifi) return;
    try {
      final prefs = await SharedPreferences.getInstance(), now = DateTime.now().millisecondsSinceEpoch;
      if (now - (prefs.getInt(_askedKey) ?? 0) < const Duration(hours: 20).inMilliseconds) return;
      final travels = (await TripApi.instance.kept())?.plan.items.isNotEmpty ?? false;
      if (!travels && (await CityPacks.instance.onPhone()).isEmpty) return;
      await prefs.setInt(_askedKey, now);
      await file.want(newer: true);
    } catch (e) {
      debugPrint('[reader] $e');
    }
  }

  Future<void> turn(bool on) async {
    if (!on) await _close();
    await file.turn(on);
  }

  // Reading ---------------------------------------------------------------------------------------------------------------------------

  Future<({Pieces pieces, Map<String, List<String>> names, double calm})?>? _open;
  Timer? _tired;
  ({String said, String? before, PhoneReading reading})? _last;

  /// Null while it is not on the phone, or when the phone cannot run it. [before]: their last question and the answer to it.
  Future<PhoneReading?> read(String message, {(String, String)? before}) async {
    final said = _plain(message, 240);
    // As it was taught (training/teach.py before_text).
    final earlier = before == null ? null : '${_plain(before.$1, 200)}\n${_plain(before.$2, 160)}';
    if (said.isEmpty) return null;
    if (_last case final l? when l.said == said && l.before == earlier) return l.reading;
    await file.known();
    if (!file.ready) return null;
    _tired?.cancel();
    try {
      final m = await (_open ??= _load());
      if (m == null) return null;
      final c = cut(m.pieces, said, before: earlier);
      final out = (await Media.channel.invokeMapMethod<String, Object?>('reader.read', {'ids': c.ids, 'mine': c.mine}))?.cast<String, Float32List>();
      if (out == null) return null;
      Map<String, double> one(String of, [double calm = 1]) => Map.fromIterables(m.names[of]!, _shares(out[of]!, calm));
      final asks = one('asks', m.calm);
      if (before != null) {
        // What was said before is known: nothing stands alone.
        final rest = 1 - (asks.remove('follow') ?? 0);
        if (rest > 0) asks.updateAll((_, p) => p / rest);
      }
      final reading = PhoneReading(asks: asks, kinds: one('kind'), danger: 1 / (1 + math.exp(-out['flags']![m.names['flags']!.indexOf('danger')])));
      _last = (said: said, before: earlier, reading: reading);
      return reading;
    } catch (e) {
      debugPrint('[reader] $e');
      return null;
    } finally {
      // Two minutes after the last message its memory is given back.
      _tired = Timer(const Duration(minutes: 2), () => unawaited(_close()));
    }
  }

  static String _plain(String s, int most) {
    final t = s.trim().split(RegExp(r'\s+')).join(' ').runes;
    return String.fromCharCodes(t.take(most));
  }

  static List<double> _shares(Float32List z, double calm) {
    final top = z.reduce(math.max), e = [for (final v in z) math.exp((v - top) / calm)], all = e.fold(0.0, (a, b) => a + b);
    return [for (final v in e) v / all];
  }

  Future<({Pieces pieces, Map<String, List<String>> names, double calm})?> _load() async {
    final about = await Media.channel.invokeMapMethod<String, String>('reader.open', {'path': (await file.file()).path});
    if (about == null) return null;
    final words = about['words']!, labels = jsonDecode(about['labels']!) as Map<String, dynamic>;
    return (
      pieces: await Isolate.run(() => Pieces.read(words)),
      names: {
        for (final k in const ['asks', 'kind', 'flags']) k: (labels[k] as List).cast<String>(),
      },
      calm: (labels['temperature'] as num?)?.toDouble() ?? 1,
    );
  }

  Future<void> _close() async {
    _tired?.cancel();
    if (_open == null) return;
    _open = null;
    _last = null;
    await Media.channel.invokeMethod<void>('reader.close');
  }
}
