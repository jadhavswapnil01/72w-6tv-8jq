// NEW FILE -> lib/features/ai/models/model_bench.dart
//
// Real speed of each model on THIS phone, measured from normal answers (no benchmark run
// needed). The planner prefers these over estimates; the tile shows them.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

@immutable
class BenchResult {
  const BenchResult({
    required this.tps,
    required this.ttftSeconds,
    required this.backend,
    required this.samples,
  });

  /// Decode speed, tokens (stream pieces) per second.
  final double tps;

  /// Time to first token, seconds (includes prompt reading).
  final double ttftSeconds;
  final String backend;
  final int samples;

  Map<String, Object?> toJson() => {
    'tps': tps,
    'ttft': ttftSeconds,
    'backend': backend,
    'n': samples,
  };

  factory BenchResult.fromJson(Map<String, Object?> j) => BenchResult(
    tps: (j['tps'] as num).toDouble(),
    ttftSeconds: (j['ttft'] as num).toDouble(),
    backend: j['backend'] as String? ?? 'cpu',
    samples: (j['n'] as num?)?.toInt() ?? 1,
  );
}

class ModelBench {
  ModelBench._();

  static final instance = ModelBench._();

  static const _key = 'ai_bench';

  final results = ValueNotifier<Map<String, BenchResult>>(const {});
  Future<void>? _loaded;

  Future<void> load() => _loaded ??= () async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw == null) return;
      results.value = {
        for (final e in (jsonDecode(raw) as Map).entries)
          e.key as String: BenchResult.fromJson(
            (e.value as Map).cast<String, Object?>(),
          ),
      };
    } catch (e) {
      debugPrint('[bench] unreadable: $e');
    }
  }();

  /// variantId -> tokens/s, for the tier planner.
  Map<String, double> get tpsMap => {
    for (final e in results.value.entries) e.key: e.value.tps,
  };

  /// Records one answer. Short answers are ignored (too noisy); results are smoothed.
  Future<void> record(
    String variantId, {
    required int tokens,
    required Duration firstToken,
    required Duration total,
    required String backend,
  }) async {
    await load();
    final decode = total - firstToken;
    if (tokens < 12 || decode.inMilliseconds < 500) return;
    final tps = (tokens - 1) / (decode.inMilliseconds / 1000);
    final ttft = firstToken.inMilliseconds / 1000;
    final old = results.value[variantId];
    final next = old == null || old.backend != backend
        ? BenchResult(tps: tps, ttftSeconds: ttft, backend: backend, samples: 1)
        : BenchResult(
            tps: old.tps * 0.6 + tps * 0.4,
            ttftSeconds: old.ttftSeconds * 0.6 + ttft * 0.4,
            backend: backend,
            samples: old.samples + 1,
          );
    results.value = {...results.value, variantId: next};
    await (await SharedPreferences.getInstance()).setString(
      _key,
      jsonEncode({
        for (final e in results.value.entries) e.key: e.value.toJson(),
      }),
    );
  }

  Future<void> forget(String variantId) async {
    if (!results.value.containsKey(variantId)) return;
    results.value = {...results.value}..remove(variantId);
    await (await SharedPreferences.getInstance()).setString(
      _key,
      jsonEncode({
        for (final e in results.value.entries) e.key: e.value.toJson(),
      }),
    );
  }
}
