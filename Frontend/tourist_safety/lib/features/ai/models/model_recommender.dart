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
    show ModelTier, ModelTierX, DeviceClass, TierOverrides;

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
  const TierPlan(this.picks, this.deviceClass, [this.lists = const {}]);

  /// The one model each tier stands for (what Saarthi sets up and benchmarks).
  final Map<ModelTier, TierPick> picks;
  final DeviceClass deviceClass;

  /// Every model shown under a tier, best first: Fastest up to 3 (each under 700 MB), Moderate up to 4, Good accuracy
  /// up to 10, Best available 1. A model is under one tier only.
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

/// Chooses the four tier models for [device] from [all].
///
/// 1. Fastest: the same small model for everyone ([TierOverrides.fastestIds]); only if it
///    cannot run here, the smallest model that can.
/// 2-4. Moderate / Good accuracy / Best available: the highest-quality model that fits the
///    tier's RAM share and speed floor on this phone, strictly better than the tier below.
///    Server `pins` win when they match the phone.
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
  var floor = -1;
  if (fastest != null) {
    picks[ModelTier.fastest] = pickOf(ModelTier.fastest, fastest);
    floor = scoreOf(fastest);
  }

  for (final tier in const [
    ModelTier.moderate,
    ModelTier.accurate,
    ModelTier.best,
  ]) {
    final spec = rules.spec(tier);
    var choice = pinned(tier);
    if (choice == null) {
      final pool =
          [
            for (final e in usable)
              if (ramBytesFor(e, profileOf(e, rules)) <=
                      device.totalRamBytes * spec.ramFraction &&
                  tpsOf(e) >= spec.minTps &&
                  scoreOf(e) > floor)
                e,
          ]..sort((a, b) {
            final q = scoreOf(b).compareTo(scoreOf(a));
            return q != 0 ? q : a.sizeBytes.compareTo(b.sizeBytes);
          });
      choice = pool.firstOrNull;
    }
    if (choice != null) {
      picks[tier] = pickOf(tier, choice);
      if (scoreOf(choice) > floor) floor = scoreOf(choice);
    }
  }

  // A tier is empty only when the phone can run next to nothing. When the strict rules (speed floor,
  // RAM share, strictly better than the tier below) left one empty, fill it from what is left, then
  // from what any tier holds, so a phone that runs at least one model shows one in every tier.
  if (usable.isNotEmpty) {
    final taken = {for (final p in picks.values) p.entry.variantId};
    int strongest(ModelEntry a, ModelEntry b) {
      final q = scoreOf(b).compareTo(scoreOf(a));
      return q != 0 ? q : b.sizeBytes.compareTo(a.sizeBytes);
    }

    int quickest(ModelEntry a, ModelEntry b) {
      final t = tpsOf(b).compareTo(tpsOf(a));
      return t != 0 ? t : a.sizeBytes.compareTo(b.sizeBytes);
    }

    for (final tier in const [
      ModelTier.best,
      ModelTier.accurate,
      ModelTier.moderate,
    ]) {
      if (picks.containsKey(tier)) continue;
      final unused = usable.where((e) => !taken.contains(e.variantId)).toList();
      final pool = unused.isNotEmpty ? unused : usable.toList();
      final choice =
          (pool..sort(tier == ModelTier.moderate ? quickest : strongest)).first;
      picks[tier] = pickOf(tier, choice);
      taken.add(choice.variantId);
    }
  }

  // The rest of each tier's list, from what is left: the strongest first where the phone allows it.
  final used = {for (final p in picks.values) p.entry.variantId};
  final lists = {
    for (final e in picks.entries) e.key: [e.value],
  };
  List<ModelEntry> pool(ModelTier t, bool Function(ModelEntry) extra) {
    final spec = rules.spec(t);
    return [
      for (final e in usable)
        if (!used.contains(e.variantId) &&
            ramBytesFor(e, profileOf(e, rules)) <=
                device.totalRamBytes * spec.ramFraction &&
            tpsOf(e) >= spec.minTps &&
            extra(e))
          e,
    ]..sort((a, b) {
      final q = scoreOf(b).compareTo(scoreOf(a));
      return q != 0 ? q : a.sizeBytes.compareTo(b.sizeBytes);
    });
  }

  void fill(ModelTier t, bool Function(ModelEntry) extra) {
    final list = lists.putIfAbsent(t, () => []);
    for (final e in pool(t, extra)) {
      if (list.length >= tierListSizes[t]!) break;
      // One model per build family and size class would be repetitive: skip a second variant of the same model id.
      if (list.any((p) => p.entry.id == e.id)) continue;
      list.add(pickOf(t, e));
      used.add(e.variantId);
    }
  }

  // Short of the target (a phone that fits few models, or strict bands), top up from what is left.
  void topUp(ModelTier t, int Function(ModelEntry, ModelEntry) order) {
    final list = lists.putIfAbsent(t, () => []);
    final rest = [
      for (final e in usable)
        if (!used.contains(e.variantId)) e,
    ]..sort(order);
    for (final e in rest) {
      if (list.length >= tierListSizes[t]!) break;
      if (list.any((p) => p.entry.id == e.id)) continue;
      list.add(pickOf(t, e));
      used.add(e.variantId);
    }
  }

  int strongestFirst(ModelEntry a, ModelEntry b) {
    final q = scoreOf(b).compareTo(scoreOf(a));
    return q != 0 ? q : b.sizeBytes.compareTo(a.sizeBytes);
  }

  // Best available leads with the strongest models the phone can run (Gemma 4 where it fits).
  topUp(ModelTier.best, strongestFirst);
  final bestScore = picks[ModelTier.best] == null
      ? 1 << 30
      : scoreOf(picks[ModelTier.best]!.entry);
  final accurateTop = picks[ModelTier.accurate] == null
      ? 1 << 30
      : scoreOf(picks[ModelTier.accurate]!.entry);
  int scoreAt(ModelTier t) => picks[t] == null ? -1 : scoreOf(picks[t]!.entry);
  fill(
    ModelTier.accurate,
    (e) => scoreOf(e) <= bestScore && scoreOf(e) > scoreAt(ModelTier.moderate),
  );
  fill(
    ModelTier.moderate,
    (e) => scoreOf(e) <= accurateTop && scoreOf(e) > scoreAt(ModelTier.fastest),
  );
  fill(ModelTier.fastest, (e) => e.sizeBytes <= fastestMaxBytes);
  topUp(ModelTier.accurate, strongestFirst);
  topUp(ModelTier.moderate, (a, b) => tpsOf(b).compareTo(tpsOf(a)));
  lists.removeWhere((_, v) => v.isEmpty);
  return TierPlan(picks, cls, lists);
}
