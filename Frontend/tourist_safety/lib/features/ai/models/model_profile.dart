// NEW FILE -> lib/features/ai/models/model_profile.dart
//
// What a model is worth (quality), how heavy it is on RAM, how fast it should run on a
// phone of a given class, and the server-driven overrides (TierOverrides) that can change
// any of it without an app update.
//
// Numbers here are ESTIMATES. They are replaced by measured tokens/s (ModelBench) as soon
// as the user has run the model once on their phone.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../../core/device/device_stats.dart' show nominalRamGb;
import 'model_entry.dart';

const _mb = 1024 * 1024;

/// The four slots on the "For this phone" tab.
enum ModelTier { fastest, moderate, accurate, best }

extension ModelTierX on ModelTier {
  String get label => switch (this) {
    ModelTier.fastest => 'Fastest',
    ModelTier.moderate => 'Moderate',
    ModelTier.accurate => 'Good accuracy',
    ModelTier.best => 'Best available',
  };

  String get tagline => switch (this) {
    ModelTier.fastest => 'Same small model on every phone. Answers in seconds.',
    ModelTier.moderate => 'Still quick, and better answers than the smallest.',
    ModelTier.accurate =>
      'Better answers, slower. Still comfortable on this phone.',
    ModelTier.best => 'The strongest model this phone can run without hanging.',
  };
}

/// Rough phone classes, from RAM and (when known) the chip.
enum DeviceClass { basic, mid, upper, flagship }

/// Usable memory bandwidth in GB/s for CPU inference (XNNPACK), by class. Decode speed is
/// bandwidth-bound, so tokens/s ~ bandwidth / bytes read per token.
const defaultBandwidthGBs = {
  DeviceClass.basic: 3.0,
  DeviceClass.mid: 6.0,
  DeviceClass.upper: 14.0,
  DeviceClass.flagship: 30.0,
};

@immutable
class TierSpec {
  const TierSpec(this.ramFraction, this.minTps);

  /// Largest share of the phone's total RAM the model may need.
  final double ramFraction;

  /// Slowest estimated (or measured) decode speed that still counts as usable.
  final double minTps;
}

const defaultTierSpecs = {
  ModelTier.moderate: TierSpec(0.28, 8),
  ModelTier.accurate: TierSpec(0.40, 4),
  ModelTier.best: TierSpec(0.50, 2),
};

@immutable
class ModelProfile {
  const ModelProfile({
    required this.paramsB,
    required this.quality,
    required this.activeFactor,
    required this.hindi,
    this.peakRamMb,
    this.contextMax,
    this.note,
  });

  /// Parameters, in billions (effective parameters for Gemma "E2B"/"E4B").
  final double paramsB;

  /// 0..100, comparable across families. Estimated; the server can override.
  final int quality;

  /// Share of the file read per generated token (Gemma 3n/4 keep most weights in
  /// per-layer embeddings that are not read every token).
  final double activeFactor;

  /// Hindi / Indian-language ability: 0 weak, 1 basic, 2 good.
  final int hindi;

  /// Measured peak CPU memory, MB, when known.
  final int? peakRamMb;
  final int? contextMax;
  final String? note;

  ModelProfile patched(ProfilePatch? p) => p == null
      ? this
      : ModelProfile(
          paramsB: p.paramsB ?? paramsB,
          quality: p.quality ?? quality,
          activeFactor: p.activeFactor ?? activeFactor,
          hindi: p.hindi ?? hindi,
          peakRamMb: p.peakRamMb ?? peakRamMb,
          contextMax: p.contextMax ?? contextMax,
          note: p.note ?? note,
        );
}

@immutable
class ProfilePatch {
  const ProfilePatch({
    this.paramsB,
    this.quality,
    this.activeFactor,
    this.hindi,
    this.peakRamMb,
    this.contextMax,
    this.note,
  });

  final double? paramsB;
  final int? quality;
  final double? activeFactor;
  final int? hindi;
  final int? peakRamMb;
  final int? contextMax;
  final String? note;

  factory ProfilePatch.fromJson(Map<String, Object?> j) => ProfilePatch(
    paramsB: (j['params_b'] as num?)?.toDouble(),
    quality: (j['quality'] as num?)?.toInt(),
    activeFactor: (j['active_factor'] as num?)?.toDouble(),
    hindi: (j['hindi'] as num?)?.toInt(),
    peakRamMb: (j['peak_ram_mb'] as num?)?.toInt(),
    contextMax: (j['context_max'] as num?)?.toInt(),
    note: j['note'] as String?,
  );
}

/// A phone matcher used by server rules (tier pins, GPU allow/deny, chip caps).
@immutable
class DeviceMatch {
  const DeviceMatch({
    this.soc,
    this.model,
    this.minRamGb,
    this.maxRamGb,
    this.deviceClass,
  });

  final RegExp? soc;
  final RegExp? model;
  final double? minRamGb;
  final double? maxRamGb;
  final DeviceClass? deviceClass;

  factory DeviceMatch.fromJson(Map<String, Object?> j) => DeviceMatch(
    soc: _re(j['soc']),
    model: _re(j['model']),
    minRamGb: (j['min_ram_gb'] as num?)?.toDouble(),
    maxRamGb: (j['max_ram_gb'] as num?)?.toDouble(),
    deviceClass: DeviceClass.values.asNameMap()[j['class']],
  );

  bool matches(DeviceStats d, DeviceClass cls) {
    final ram = nominalRamGb(d.totalRamBytes);
    if (soc != null && !soc!.hasMatch(d.socModel ?? '')) return false;
    if (model != null && !model!.hasMatch(d.model)) return false;
    if (minRamGb != null && ram < minRamGb!) return false;
    if (maxRamGb != null && ram > maxRamGb!) return false;
    if (deviceClass != null && deviceClass != cls) return false;
    return true;
  }

  static RegExp? _re(Object? v) {
    if (v is! String || v.isEmpty) return null;
    try {
      return RegExp(v, caseSensitive: false);
    } catch (_) {
      return null;
    }
  }
}

@immutable
class TierPin {
  const TierPin(this.when, this.tiers);

  final DeviceMatch when;

  /// Model ids (not variant ids) to use for a tier on matching phones.
  final Map<ModelTier, String> tiers;

  factory TierPin.fromJson(Map<String, Object?> j) => TierPin(
    DeviceMatch.fromJson(
      (j['when'] as Map?)?.cast<String, Object?>() ?? const {},
    ),
    {
      for (final t in ModelTier.values)
        if ((j[t.name] ?? (j['tiers'] as Map?)?[t.name]) is String)
          t: (j[t.name] ?? (j['tiers'] as Map)[t.name]) as String,
    },
  );
}

/// Everything the server can change without an app update. All optional.
@immutable
class TierOverrides {
  const TierOverrides({
    this.version = 0,
    this.fastestIds = const ['qwen3.5-0.8b', 'lfm2.5-350m', 'gemma-3-270m-it'],
    this.bandwidth = const {},
    this.specs = const {},
    this.profiles = const {},
    this.socCaps = const [],
    this.pins = const [],
    this.gpuAllow = const [],
    this.gpuDeny = const [],
    this.extraModels = const [],
    this.mirrors = const {},
  });

  final int version;

  /// Tier 1: same on every phone. First id that can run here wins.
  final List<String> fastestIds;
  final Map<DeviceClass, double> bandwidth;
  final Map<ModelTier, TierSpec> specs;
  final Map<String, ProfilePatch> profiles;
  final List<(DeviceMatch, DeviceClass)> socCaps;
  final List<TierPin> pins;
  final List<DeviceMatch> gpuAllow;
  final List<DeviceMatch> gpuDeny;

  /// Full ModelEntry JSON (same shape as ModelEntry.toJson) for models added server-side.
  final List<Map<String, Object?>> extraModels;

  /// variantId -> URL of a mirror you host. The SHA-256 in the entry still verifies it.
  final Map<String, String> mirrors;

  TierSpec spec(ModelTier t) =>
      specs[t] ?? defaultTierSpecs[t] ?? const TierSpec(0.5, 2);

  factory TierOverrides.fromJson(Map<String, Object?> j) {
    List<T> list<T>(Object? v, T Function(Map<String, Object?>) f) => [
      for (final m in (v as List? ?? const []).whereType<Map>())
        ?_try(() => f(m.cast<String, Object?>())),
    ];
    final classes = DeviceClass.values.asNameMap();
    final tiers = ModelTier.values.asNameMap();
    return TierOverrides(
      version: (j['version'] as num?)?.toInt() ?? 0,
      fastestIds: [
        for (final id in (j['fastest'] as List? ?? const []))
          if (id is String) id,
      ].ifEmpty(const TierOverrides().fastestIds),
      bandwidth: {
        for (final e in ((j['bandwidth_gbs'] as Map?) ?? const {}).entries)
          if (classes[e.key] != null && e.value is num)
            classes[e.key]!: (e.value as num).toDouble(),
      },
      specs: {
        for (final e in ((j['tiers'] as Map?) ?? const {}).entries)
          if (tiers[e.key] != null && e.value is Map)
            tiers[e.key]!: TierSpec(
              ((e.value as Map)['ram_fraction'] as num?)?.toDouble() ?? 0.4,
              ((e.value as Map)['min_tps'] as num?)?.toDouble() ?? 3,
            ),
      },
      profiles: {
        for (final e in ((j['models'] as Map?) ?? const {}).entries)
          if (e.value is Map)
            e.key as String: ProfilePatch.fromJson(
              (e.value as Map).cast<String, Object?>(),
            ),
      },
      socCaps: list(j['soc_caps'], (m) {
        final cls = classes[m['max_class']];
        if (cls == null) throw const FormatException('class');
        return (DeviceMatch.fromJson(m), cls);
      }),
      pins: list(j['pins'], TierPin.fromJson),
      gpuAllow: list(j['gpu_allow'], DeviceMatch.fromJson),
      gpuDeny: list(j['gpu_deny'], DeviceMatch.fromJson),
      extraModels: [
        for (final m
            in (j['extra_models'] as List? ?? const []).whereType<Map>())
          m.cast<String, Object?>(),
      ],
      mirrors: {
        for (final e in ((j['mirrors'] as Map?) ?? const {}).entries)
          if (e.value is String) e.key as String: e.value as String,
      },
    );
  }

  static T? _try<T>(T Function() f) {
    try {
      return f();
    } catch (_) {
      return null;
    }
  }
}

extension _IfEmpty<T> on List<T> {
  List<T> ifEmpty(List<T> other) => isEmpty ? other : this;
}

// ---------------------------------------------------------------------------------------
// Device class
// ---------------------------------------------------------------------------------------

DeviceClass deviceClassOf(DeviceStats d, {TierOverrides? rules}) {
  final gb = nominalRamGb(d.totalRamBytes);
  var c = gb >= 12
      ? DeviceClass.flagship
      : gb >= 8
      ? DeviceClass.upper
      : gb >= 6
      ? DeviceClass.mid
      : DeviceClass.basic;
  DeviceClass? cap = _builtinSocCap(d.socModel);
  for (final (match, max)
      in rules?.socCaps ?? const <(DeviceMatch, DeviceClass)>[]) {
    if (match.matches(d, c)) cap = max;
  }
  if (cap != null && cap.index < c.index) c = cap;
  return c;
}

/// A big-RAM phone with a mid-range chip is not a fast phone. SOC_MODEL exists on Android 12+.
DeviceClass? _builtinSocCap(String? soc) {
  final s = (soc ?? '').toUpperCase();
  if (s.isEmpty) return null;
  if (RegExp(r'^SM(6|4)\d').hasMatch(s)) return DeviceClass.basic;
  if (RegExp(r'^SM7\d').hasMatch(s)) return DeviceClass.mid;
  if (RegExp(r'^MT(61|62|65)\d').hasMatch(s)) return DeviceClass.basic;
  if (RegExp(r'^MT6[78]\d').hasMatch(s)) return DeviceClass.mid;
  if (RegExp(r'^(UMS|SC)\d').hasMatch(s)) return DeviceClass.basic;
  return null;
}

// ---------------------------------------------------------------------------------------
// Profiles
// ---------------------------------------------------------------------------------------

/// (family pattern, quality bonus, active factor, Hindi ability). First match wins.
final _rules = <(RegExp, int, double, int)>[
  (RegExp(r'gemma-?4'), 14, 0.6, 2),
  (RegExp(r'gemma-?3n'), 8, 0.6, 2),
  (RegExp(r'gemma-?3'), 4, 1.0, 2),
  (RegExp(r'qwen-?3\.5'), 8, 1.0, 2),
  (RegExp(r'qwen-?3'), 3, 1.0, 2),
  (RegExp(r'qwen'), 0, 1.0, 1),
  (RegExp(r'phi-?4'), 3, 1.0, 1),
  (RegExp(r'lfm'), 4, 1.0, 1),
  (RegExp(r'tinyllama'), -10, 1.0, 0),
  (RegExp(r'llama-?3'), 1, 1.0, 1),
  (RegExp(r'deepseek'), -4, 1.0, 0),
  (RegExp(r'smollm'), 0, 1.0, 1),
];

/// Peak CPU memory measured by Google on a Galaxy S26 Ultra (LiteRT-LM model cards).
/// File size is a poor RAM guide for these mixed-bit builds.
final _peaks = <(RegExp, int)>[
  (RegExp(r'gemma-?4.*e2b'), 1850),
  (RegExp(r'gemma-?4.*e4b'), 3450),
];

final _paramsRe = RegExp(r'(?:^|[^a-z0-9.])e?(\d+(?:\.\d+)?)(b|m)(?![a-z0-9])');

String _key(ModelEntry e) => '${e.id}-${e.displayName}-${e.family}'
    .toLowerCase()
    .replaceAll('_', '-')
    .replaceAll(' ', '-');

ModelProfile profileOf(ModelEntry e, [TierOverrides? rules]) {
  final text = _key(e);
  var params = 0.0;
  final m = _paramsRe.firstMatch(text);
  if (m != null) {
    final n = double.parse(m[1]!);
    params = m[2] == 'm' ? n / 1000 : n;
  }
  final meta = e.meta['paramsB'];
  if (params <= 0 && meta is num) params = meta.toDouble();
  if (params <= 0) params = math.max(0.1, e.sizeBytes / 1e9 / 0.55);

  var bonus = 0;
  var active = 1.0;
  var hindi = 1;
  for (final (re, b, a, h) in _rules) {
    if (re.hasMatch(text)) {
      bonus = b;
      active = a;
      hindi = h;
      break;
    }
  }
  // None that small wrote Hindi or Marathi one could use.
  if (params < 2) hindi = math.min(hindi, 1);
  final v = e.variantId.toLowerCase();
  final quant = v.contains('int8') || v.contains('q8')
      ? 3
      : (v.contains('mixed') ? 1 : 0);
  int? peak;
  for (final (re, mb) in _peaks) {
    if (re.hasMatch(text)) peak = mb;
  }
  int? peakMeta(Object? v) => v is num ? v.toInt() : null;
  final ctxMeta = e.meta['ctx'];
  // One of ours, tried before it was offered (measured_models.dart): what was measured, not what its name lets one guess.
  if (e.meta case {'quality': final num quality, 'reads': final num reads, 'hindi': final num hindi}) {
    return ModelProfile(
      paramsB: params,
      quality: quality.toInt(),
      activeFactor: reads.toDouble(),
      hindi: hindi.toInt(),
      peakRamMb: peakMeta(e.meta['peakRamMb']),
      contextMax: peakMeta(ctxMeta),
    ).patched(rules?.profiles[e.id]);
  }
  final base = ModelProfile(
    paramsB: params,
    quality:
        (20 + 22 * (math.log(1 + params) / math.ln2)).round() + bonus + quant,
    activeFactor: active,
    hindi: hindi,
    peakRamMb: peak,
    contextMax: ctxMeta is num ? ctxMeta.toInt() : null,
  );
  return base.patched(rules?.profiles[e.id]);
}

/// RAM the model needs while running, bytes (weights + runtime reserve).
int ramBytesFor(ModelEntry e, ModelProfile p) {
  final peak = p.peakRamMb;
  if (peak != null) return (peak * 1.1).round() * _mb + 300 * _mb;
  return (e.sizeBytes * 1.2).round() + 300 * _mb;
}

/// Estimated decode speed, tokens per second, on a phone of class [cls].
double estimateTps(
  ModelEntry e,
  ModelProfile p,
  DeviceClass cls,
  TierOverrides? rules,
) {
  final bw = rules?.bandwidth[cls] ?? defaultBandwidthGBs[cls]!;
  final activeGb = math.max(0.1, e.sizeBytes / 1e9 * p.activeFactor);
  return bw / activeGb;
}
