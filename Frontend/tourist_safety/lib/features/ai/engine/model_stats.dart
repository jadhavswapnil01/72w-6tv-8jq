import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Speed measured on this phone for one model.
@immutable
class ModelStat {
  const ModelStat({
    required this.ttftMs,
    required this.tokensPerSec,
    required this.samples,
    this.readPerSec,
  });

  /// Time from sending the prompt to the first piece of the answer (model already loaded).
  final int ttftMs;

  /// Pieces per second while writing. A piece is a token for most engines, so this is approximate.
  final double tokensPerSec;
  final int samples;

  /// Tokens it reads in a second before the first word: a long question or a long chat costs that much waiting.
  final double? readPerSec;

  Map<String, Object?> toJson() => {
    'ttft': ttftMs,
    'tps': tokensPerSec,
    'n': samples,
    'read': ?readPerSec,
  };

  factory ModelStat.fromJson(Map<String, Object?> j) => ModelStat(
    ttftMs: (j['ttft']! as num).toInt(),
    tokensPerSec: (j['tps']! as num).toDouble(),
    samples: (j['n']! as num).toInt(),
    readPerSec: (j['read'] as num?)?.toDouble(),
  );

  /// "~7 tok/s, first word in 1.8 s" for the model hub.
  String get label =>
      '~${tokensPerSec.toStringAsFixed(tokensPerSec < 10 ? 1 : 0)} tok/s, first word in ${(ttftMs / 1000).toStringAsFixed(1)} s';
}

/// Rolling averages of time-to-first-token and tokens per second per model on this phone, recorded
/// from real answers. The model hub can show them and the tiering can use them to demote a model
/// that is too slow here.
class ModelStats {
  ModelStats._();

  static final instance = ModelStats._();

  static const _key = 'ai_model_stats';

  /// Changes whenever a measurement is recorded.
  final updates = ValueNotifier<int>(0);

  Future<Map<String, ModelStat>> all() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw == null) return {};
    try {
      return {
        for (final e in (jsonDecode(raw) as Map<String, Object?>).entries)
          e.key: ModelStat.fromJson((e.value! as Map).cast<String, Object?>()),
      };
    } catch (_) {
      return {};
    }
  }

  Future<ModelStat?> of(String variantId) async => (await all())[variantId];

  /// Records one answer: [pieces] written in [writeMs] after a first piece at [ttftMs]. Very short
  /// answers say little about speed and are ignored. [read]: how many tokens it was given, where that is all it did before the first piece.
  Future<void> record(
    String variantId, {
    required int ttftMs,
    required int pieces,
    required int writeMs,
    int? read,
  }) async {
    if (pieces < 12 || writeMs < 200) return;
    final tps = (pieces - 1) * 1000 / writeMs;
    final map = await all();
    final old = map[variantId];
    // Exponential moving average once there are a few samples; the plain mean before that.
    final n = (old?.samples ?? 0) + 1;
    final w = n <= 4 ? 1 / n : 0.25;
    // A few tokens are read before the clock says anything.
    final reading = read == null || read < 60 || ttftMs < 1 ? null : read * 1000 / ttftMs;
    map[variantId] = ModelStat(
      ttftMs: old == null
          ? ttftMs
          : (old.ttftMs + (ttftMs - old.ttftMs) * w).round(),
      tokensPerSec: old == null
          ? tps
          : old.tokensPerSec + (tps - old.tokensPerSec) * w,
      samples: n,
      readPerSec: reading == null
          ? old?.readPerSec
          : old?.readPerSec == null
          ? reading
          : old!.readPerSec! + (reading - old.readPerSec!) * w,
    );
    await (await SharedPreferences.getInstance()).setString(
      _key,
      jsonEncode({for (final e in map.entries) e.key: e.value.toJson()}),
    );
    updates.value++;
  }
}
