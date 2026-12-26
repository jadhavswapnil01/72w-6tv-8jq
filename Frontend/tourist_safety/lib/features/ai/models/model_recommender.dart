// FULL REPLACEMENT -> lib/features/ai/models/model_recommender.dart
//
// Keeps the old public API (modelReserveBytes, estimatedRamBytes, runsOn, recommend) so
// existing callers and tests keep compiling, and adds the four-tier planner.

import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:saarthi_core/saarthi_core.dart';

import 'model_entry.dart';
import 'model_profile.dart';

export 'model_profile.dart'
    show ModelTier, ModelTierX, DeviceClass, TierOverrides, TierSpec;

const _mib = 1024 * 1024;

/// Headroom for the runtime beside the weights, in RAM and on disk.
const modelReserveBytes = 300 * _mib;

/// RAM a model needs while it runs: its weights plus a fifth, plus the reserve.
/// (Kept for callers that only have a size; planner code uses [ramBytesFor].)
int estimatedRamBytes(int sizeBytes) =>
    (sizeBytes * 1.2).round() + modelReserveBytes;

/// Whether [entry] can run on [device]: LiteRT-LM files need API 30, an NPU build needs its
/// own SoC, the RAM estimate must fit in half the RAM (the rest is the phone's, and Saarthi's
/// guardian), and the file plus the reserve must fit in free storage.
bool runsOn(ModelEntry entry, DeviceStats device, {TierOverrides? rules}) {
  if (entry.fileType == ModelFileType.litertlm && device.sdkInt < 30)
    return false;
  final soc = entry.npuSoc;
  if (soc != null && soc.toLowerCase() != device.socModel?.toLowerCase())
    return false;
  if (ramBytesFor(entry, profileOf(entry, rules)) * 2 > device.totalRamBytes)
    return false;
  if (entry.sizeBytes + modelReserveBytes > device.freeStorageBytes)
    return false;
  return true;
}

/// Old "For this phone" list: what runs here, smallest first. The hub now uses [planTiers].
List<ModelEntry> recommend(List<ModelEntry> entries, DeviceStats device) =>
    entries.where((e) => runsOn(e, device)).toList()
      ..sort((a, b) => a.sizeBytes.compareTo(b.sizeBytes));

@immutable
class TierPick {
  const TierPick(this.tier, this.entry, {this.estTps, this.measured = false});

  final ModelTier tier;
  final ModelEntry entry;

  /// Decode tokens/s: estimated, or measured on this phone when [measured].
  final double? estTps;
  final bool measured;
}

@immutable
class TierPlan {
  const TierPlan(this.picks, this.deviceClass, [this.lists = const {}, this.suggested]);

  /// The one model each tier stands for.
  final Map<ModelTier, TierPick> picks;

  /// The tier Saarthi sets up when they do not choose.
  final ModelTier? suggested;
  final DeviceClass deviceClass;

  /// Every model shown under a tier, its pick first. A model is under one tier only.
  final Map<ModelTier, List<TierPick>> lists;

  TierPick? pick(ModelTier t) => picks[t];

  List<TierPick> listOf(ModelTier t) => lists[t] ?? [?picks[t]];
}

/// How many models each tier lists, and the size ceiling of the Fastest ones.
const tierListSizes = {
  ModelTier.fastest: 3,
  ModelTier.moderate: 3,
  ModelTier.accurate: 3,
  ModelTier.best: 3,
};
const fastestMaxBytes = 700 * _mib;

/// A third of the memory, and about four and a half words a second.
const comfortable = TierSpec(0.33, 6);

/// Chooses the four tier models for [device] from [all].
///
/// 1. Fastest: the same small model for everyone ([TierOverrides.fastestIds]); only if it
///    cannot run here, the smallest model that can.
/// 2. Best available, then Good accuracy, then Moderate: the strongest model that fits the tier's share of the memory and
///    writes fast enough for it, weaker than the tier above and stronger than the fastest.
///    Server `pins` win when they match the phone.
/// 3. What is suggested: the strongest of them that is [comfortable] here.
/// NPU builds are skipped: the app runs models on the CPU (or GPU by opt-in) only.
TierPlan planTiers(
  List<ModelEntry> all,
  DeviceStats device, {
  TierOverrides rules = const TierOverrides(),
  Map<String, double> measuredTps = const {},
  bool hasToken = false,
}) {
  final cls = deviceClassOf(device, rules: rules);
  final usable = [
    for (final e in all)
      if (!e.embedder && e.npuSoc == null && runsOn(e, device, rules: rules)) e,
  ];

  double tpsOf(ModelEntry e) =>
      measuredTps[e.variantId] ??
      estimateTps(e, profileOf(e, rules), cls, rules);
  int scoreOf(ModelEntry e) {
    final p = profileOf(e, rules);
    return p.quality +
        (p.hindi >= 2 ? 3 : 0); // tourists in India: Hindi ability counts
  }

  ModelEntry? smallestOf(String id) {
    final c = usable.where((e) => e.id == id).toList()
      ..sort((a, b) => a.sizeBytes.compareTo(b.sizeBytes));
    return c.firstOrNull;
  }

  ModelEntry? pinned(ModelTier t) {
    for (final pin in rules.pins) {
      final id = pin.tiers[t];
      if (id == null || !pin.when.matches(device, cls)) continue;
      final e = smallestOf(id);
      if (e != null) return e;
    }
    return null;
  }

  TierPick pickOf(ModelTier t, ModelEntry e) => TierPick(
    t,
    e,
    estTps: tpsOf(e),
    measured: measuredTps.containsKey(e.variantId),
  );

  final picks = <ModelTier, TierPick>{};

  ModelEntry? fastest = pinned(ModelTier.fastest);
  for (final id in rules.fastestIds) {
    if (fastest != null) break;
    fastest = smallestOf(id);
  }
  fastest ??=
      (usable.toList()..sort((a, b) => a.sizeBytes.compareTo(b.sizeBytes)))
          .firstOrNull;
  if (fastest != null) picks[ModelTier.fastest] = pickOf(ModelTier.fastest, fastest);

  // From the strongest the phone can run down, each one weaker than the one above it and stronger than the fastest. So a card never promises
  // more than the one before it and gives less; a tier nothing is left for is not shown.
  final least = fastest == null ? -1 : scoreOf(fastest);
  final used = {?fastest?.variantId};
  int? scoreAt(Iterable<ModelTier> tiers) => tiers
      .map((t) => picks[t])
      .nonNulls
      .map((p) => scoreOf(p.entry))
      .firstOrNull;
  int below(ModelTier t) =>
      scoreAt(ModelTier.values.take(t.index).toList().reversed) ?? -1;
  int above(ModelTier t) =>
      scoreAt(ModelTier.values.skip(t.index + 1)) ?? 1 << 30;
  int strongest(ModelEntry a, ModelEntry b) {
    final q = scoreOf(b).compareTo(scoreOf(a));
    return q != 0 ? q : a.sizeBytes.compareTo(b.sizeBytes);
  }

  bool fits(ModelEntry e, TierSpec spec) =>
      ramBytesFor(e, profileOf(e, rules)) <=
          device.totalRamBytes * spec.ramFraction &&
      tpsOf(e) >= spec.minTps;

  for (final tier in const [
    ModelTier.best,
    ModelTier.accurate,
    ModelTier.moderate,
  ]) {
    final choice =
        pinned(tier) ??
        ([
          for (final e in usable)
            if (!used.contains(e.variantId) &&
                fits(e, rules.spec(tier)) &&
                scoreOf(e) > least &&
                scoreOf(e) < above(tier))
              e,
        ]..sort(strongest)).firstOrNull;
    if (choice == null) continue;
    picks[tier] = pickOf(tier, choice);
    used.add(choice.variantId);
  }

  // The others of each tier: they fit its rules too, and are no better than its pick and no worse than the tier below.
  final lists = {
    for (final e in picks.entries) e.key: [e.value],
  };
  for (final tier in const [
    ModelTier.best,
    ModelTier.accurate,
    ModelTier.moderate,
    ModelTier.fastest,
  ]) {
    final list = lists[tier];
    if (list == null) continue;
    final top = scoreOf(list.first.entry);
    final others = [
      for (final e in usable)
        if (!used.contains(e.variantId) &&
            (tier == ModelTier.fastest
                ? e.sizeBytes <= fastestMaxBytes
                : fits(e, rules.spec(tier)) &&
                      scoreOf(e) <= top &&
                      scoreOf(e) > below(tier)))
          e,
    ]..sort(strongest);
    for (final e in others) {
      if (list.length >= tierListSizes[tier]!) break;
      // A second build of the same model would be repetitive.
      if (list.any((p) => p.entry.id == e.id)) continue;
      list.add(pickOf(tier, e));
      used.add(e.variantId);
    }
  }

  // What Saarthi suggests is the strongest of them that is comfortable here: it writes as fast as one reads and leaves the memory to the others.
  final suggested =
      ModelTier.values.reversed
          .where((t) => picks[t] != null && fits(picks[t]!.entry, comfortable))
          .firstOrNull ??
      ModelTier.values.where(picks.containsKey).firstOrNull;
  return TierPlan(picks, cls, lists, suggested);
}
